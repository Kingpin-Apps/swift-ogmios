import Foundation
import Logging
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif


// MARK: - Transport Protocol

/// Represents the different transport methods supported by SwiftOgmios for JSON-RPC communication.
///
/// SwiftOgmios supports both HTTP-based and WebSocket-based transports, with optional TLS encryption.
/// Choose the appropriate transport based on your use case:
/// - HTTP/HTTPS: Best for simple queries and serverless environments
/// - WebSocket/WSS: Required for streaming protocols like chain sync and mempool monitoring
///
/// ## Topics
///
/// ### Transport Types
/// - ``http(_:)``
/// - ``https(_:)``
/// - ``ws(_:)``
/// - ``wss(_:)``
///
/// ## See Also
/// - <doc:TransportTypes>
public enum JSONRPCTransport: Sendable {
    /// HTTP transport for unencrypted communication
    /// - Parameter URL: The HTTP endpoint URL
    case http(URL)
    
    /// HTTPS transport for encrypted communication
    /// - Parameter URL: The HTTPS endpoint URL
    case https(URL)
    
    /// WebSocket transport for unencrypted bidirectional communication
    /// - Parameter URL: The WebSocket endpoint URL
    case ws(URL)
    
    /// WebSocket Secure transport for encrypted bidirectional communication
    /// - Parameter URL: The WebSocket Secure endpoint URL
    case wss(URL)
    
    /// The underlying URL for the transport endpoint
    public var url: URL {
        switch self {
            case .http(let url), .https(let url), .ws(let url), .wss(let url):
                return url
        }
    }
}

/// Protocol for receiving transport-related events from the JSON-RPC connection.
/// 
/// Implement this protocol to receive notifications about connection state changes,
/// incoming responses, and transport errors. This is particularly useful for monitoring
/// connection health and implementing custom logging or metrics collection.
/// 
/// ## Topics
/// 
/// ### Connection Events
/// - ``transportDidConnect()``
/// - ``transportDidDisconnect()``
/// 
/// ### Data Events  
/// - ``transportDidReceiveResponse(_:)``
/// - ``transportDidEncounterError(_:)``
/// 
/// ## See Also
/// - <doc:ErrorHandling>
public protocol JSONRPCTransportDelegate: AnyObject, Sendable {
    /// Called when the transport successfully establishes a connection
    func transportDidConnect()
    
    /// Called when the transport connection is closed
    func transportDidDisconnect()
    
    /// Called when a response is received from the server
    /// - Parameter data: The raw response data received
    func transportDidReceiveResponse(_ data: Data)
    
    /// Called when the transport encounters an error
    /// - Parameter error: The error that occurred
    func transportDidEncounterError(_ error: Error)
}

// MARK: - OgmiosClient

/// A Swift `actor` for communicating with Ogmios servers via JSON-RPC.
///
/// `OgmiosClient` provides a comprehensive, data-race-safe interface to all Ogmios
/// protocols including ledger state queries, chain synchronization, transaction
/// submission, and mempool monitoring. It supports both HTTP and WebSocket transports.
///
/// ## Overview
///
/// The client is organized into protocol-specific namespaces that group related
/// operations:
/// - ``ledgerStateQuery``: Query the current ledger state
/// - ``networkQuery``: Query network-level information
/// - ``chainSync``: Stream blockchain data in real-time
/// - ``transactionSubmission``: Submit and evaluate transactions
/// - ``mempoolMonitor``: Monitor mempool contents and changes
///
/// All five namespaces are `nonisolated` getters returning `Sendable` value types,
/// so chained access (`client.ledgerStateQuery.tip.result()`) does not pay an
/// actor hop until the actual JSON-RPC call.
///
/// ## Creating a Client
///
/// The recommended entry point is the scoped
/// ``withClient(host:port:path:secure:httpOnly:rpcVersion:configuration:httpConnection:webSocketConnection:body:)``
/// helper, which guarantees ``disconnect()`` runs on every exit path — including
/// thrown errors. This mirrors the `CardanoNode.withClient(config:body:)` pattern
/// in `swift-cardano-network`:
///
/// ```swift
/// let tip = try await OgmiosClient.withClient(host: "localhost", port: 1337) { client in
///     try await client.ledgerStateQuery.tip.result()
/// }
/// ```
///
/// For long-lived clients whose lifetime spans many calls, use the initializer
/// directly and call ``disconnect()`` explicitly when finished:
///
/// ```swift
/// let client = try await OgmiosClient(host: "localhost", port: 1337, httpOnly: true)
/// defer { Task { await client.disconnect() } }
/// // ... use client ...
/// ```
///
/// > Important: `OgmiosClient` does **not** auto-`disconnect()` on deallocation —
/// > `isolated deinit` requires macOS 15.4+ and the package targets 15.0. Use
/// > ``withClient(host:port:path:secure:httpOnly:rpcVersion:configuration:httpConnection:webSocketConnection:body:)``
/// > whenever the client's lifetime is scoped, or call ``disconnect()`` yourself.
///
/// ## Topics
///
/// ### Creating Clients
/// - ``withClient(host:port:path:secure:httpOnly:rpcVersion:configuration:httpConnection:webSocketConnection:body:)``
/// - ``init(host:port:path:secure:httpOnly:rpcVersion:configuration:httpConnection:webSocketConnection:)``
///
/// ### Protocol Groups
/// - ``ledgerStateQuery``
/// - ``networkQuery``
/// - ``chainSync``
/// - ``transactionSubmission``
/// - ``mempoolMonitor``
///
/// ### Connection Management
/// - ``connect(httpConnection:webSocketConnection:)``
/// - ``disconnect()``
/// - ``delegate``
///
/// ### Health Monitoring
/// - ``getServerHealth(httpConnection:)``
///
/// ## See Also
/// - <doc:GettingStarted>
/// - <doc:TransportTypes>
/// - <doc:ErrorHandling>
public actor OgmiosClient: Loggable {

    // MARK: - Properties

    nonisolated private let transport: JSONRPCTransport
    nonisolated private let session: URLSession

    private var httpConnection: (any HTTPConnectable)?
    private var webSocketConnection: (any WebSocketConnectable)?

    /// Optional delegate to receive transport events
    ///
    /// Set this delegate to receive notifications about connection state changes,
    /// incoming responses, and transport errors. Reading and writing this property
    /// is actor-isolated, so external callers must `await`.
    ///
    /// ## See Also
    /// - <doc:ErrorHandling>
    public weak var delegate: JSONRPCTransportDelegate?

    nonisolated private let host: String
    nonisolated private let port: Int
    nonisolated private let path: String
    nonisolated private let secure: Bool
    nonisolated private let httpOnly: Bool
    nonisolated private let rpcVersion: String
    nonisolated private let configuration: URLSessionConfiguration

    nonisolated internal let logger: Logger

    /// Held by the mempool helpers. The server has one mempool snapshot per connection, so
    /// two helpers running at once would read and release each other's.
    nonisolated fileprivate let mempoolLock = AsyncLock()
    
    /// Access to chain synchronization protocols
    /// 
    /// Use this namespace to access real-time blockchain streaming functionality:
    /// - Stream new blocks as they arrive
    /// - Handle blockchain rollbacks
    /// - Find intersection points with the chain
    /// 
    /// Chain sync requires a WebSocket connection and is essential for applications
    /// that need real-time blockchain data.
    /// 
    /// ## Example
    /// ```swift
    /// let client = try await OgmiosClient(httpOnly: false)
    /// 
    /// // Find intersection with chain tip
    /// let intersection = try await client.chainSync.findIntersection.execute(
    ///     points: ["origin"]
    /// )
    /// 
    /// // Stream blocks
    /// let block = try await client.chainSync.nextBlock.execute()
    /// ```
    /// 
    /// ## See Also
    /// - <doc:ChainSynchronization>
    nonisolated public var chainSync: ChainSync {
        return ChainSync(client: self)
    }
    
    /// Access to ledger state query protocols
    /// 
    /// Use this namespace to query the current state of the Cardano ledger:
    /// - Protocol parameters and network configuration
    /// - UTxO sets and account balances
    /// - Stake pool information and delegation status
    /// - Governance proposals and voting information
    /// 
    /// Ledger state queries work with both HTTP and WebSocket transports.
    /// 
    /// ## Example
    /// ```swift
    /// let client = try await OgmiosClient()
    /// 
    /// // Get current network tip
    /// let tip = try await client.ledgerStateQuery.tip.execute()
    /// print("Current slot: \(tip.result.slot)")
    /// 
    /// // Query protocol parameters
    /// let params = try await client.ledgerStateQuery.protocolParameters.execute()
    /// print("Min fee: \(params.result.minFeeConstant)")
    /// ```
    /// 
    /// ## See Also
    /// - <doc:LedgerStateQueries>
    nonisolated public var ledgerStateQuery: LedgerStateQuery {
        return LedgerStateQuery(client: self)
    }
    
    /// Access to network-level query protocols
    /// 
    /// Use this namespace to query network-wide information:
    /// - Current blockchain height and tip
    /// - Network genesis configuration
    /// - Network start time and epoch information
    /// 
    /// Network queries work with both HTTP and WebSocket transports.
    /// 
    /// ## Example
    /// ```swift
    /// let client = try await OgmiosClient()
    /// 
    /// // Get network tip
    /// let networkTip = try await client.networkQuery.tip.execute()
    /// 
    /// // Get genesis configuration
    /// let genesis = try await client.networkQuery.genesisConfiguration.execute()
    /// ```
    /// 
    /// ## See Also
    /// - <doc:LedgerStateQueries>
    nonisolated public var networkQuery: NetworkQuery {
        return NetworkQuery(client: self)
    }
    
    /// Access to transaction submission protocols
    /// 
    /// Use this namespace to submit and evaluate transactions:
    /// - Submit signed transactions to the network
    /// - Evaluate transaction execution and resource usage
    /// - Handle detailed transaction validation errors
    /// 
    /// Transaction submission works with both HTTP and WebSocket transports.
    /// 
    /// ## Example
    /// ```swift
    /// let client = try await OgmiosClient()
    /// 
    /// // Submit a transaction
    /// let result = try await client.transactionSubmission.submitTransaction.execute(
    ///     params: SubmitTransaction.Params(
    ///         transaction: SubmitTransaction.Params.Transaction(
    ///             cbor: "your-transaction-cbor-hex"
    ///         )
    ///     )
    /// )
    /// 
    /// print("Transaction ID: \(result.result.transaction.id)")
    /// ```
    /// 
    /// ## See Also
    /// - <doc:TransactionSubmission>
    nonisolated public var transactionSubmission: TransactionSubmission {
        return TransactionSubmission(client: self)
    }
    
    /// Access to mempool monitoring protocols
    /// 
    /// Use this namespace to monitor the transaction mempool:
    /// - Acquire and release mempool snapshots
    /// - Check if specific transactions are in mempool
    /// - Stream mempool contents and changes
    /// - Monitor mempool size and statistics
    /// 
    /// Mempool monitoring requires a WebSocket connection for streaming operations.
    /// 
    /// ## Example
    /// ```swift
    /// let client = try await OgmiosClient(httpOnly: false)
    /// 
    /// // Acquire mempool
    /// try await client.mempoolMonitor.acquireMempool.execute()
    /// 
    /// // Check mempool size
    /// let size = try await client.mempoolMonitor.sizeOfMempool.execute()
    /// print("Mempool has \(size.result.currentSize) transactions")
    /// 
    /// // Get all mempool transactions
    /// let transactions = try await client.mempoolMonitor.getMempoolTransactions()
    /// ```
    /// 
    /// ## See Also
    /// - <doc:MempoolMonitoring>
    nonisolated public var mempoolMonitor: MempoolMonitor {
        return MempoolMonitor(client: self)
    }
    
    // MARK: - Initialization
    
    /// Creates a new OgmiosClient instance and establishes connection to the server.
    /// 
    /// This initializer automatically establishes a connection to the Ogmios server using the specified parameters.
    /// The connection type (HTTP or WebSocket) is determined by the `httpOnly` parameter.
    /// 
    /// - Parameters:
    ///   - host: The hostname or IP address of the Ogmios server. Defaults to "localhost".
    ///   - port: The port number of the Ogmios server. Defaults to 1337.
    ///   - path: Additional path component for the server URL. Defaults to empty string.
    ///   - secure: Whether to use TLS encryption (HTTPS/WSS). Defaults to false.
    ///   - httpOnly: Whether to use HTTP transport only. Set to false for WebSocket support. Defaults to false.
    ///   - rpcVersion: JSON-RPC version to use. Defaults to "2.0".
    ///   - configuration: URLSession configuration for network requests. Defaults to `.default`.
    ///   - httpConnection: Custom HTTP connection implementation for dependency injection. Optional.
    ///   - webSocketConnection: Custom WebSocket connection implementation for dependency injection. Optional.
    ///   
    /// - Throws: 
    ///   - `OgmiosError.connectionError`: If the connection to the server fails
    ///   - `OgmiosError.invalidFormat`: If the server URL cannot be constructed, or the
    ///     configuration allows no TLS version from 1.2 up for a WebSocket
    ///   
    /// ## Examples
    /// 
    /// ### HTTP Client for Simple Queries
    /// ```swift
    /// let httpClient = try await OgmiosClient(
    ///     host: "localhost",
    ///     port: 1337,
    ///     secure: false,
    ///     httpOnly: true
    /// )
    /// ```
    /// 
    /// ### WebSocket Client for Streaming
    /// ```swift
    /// let wsClient = try await OgmiosClient(
    ///     host: "mainnet.ogmios.example.com",
    ///     port: 443,
    ///     secure: true,  // Use WSS
    ///     httpOnly: false
    /// )
    /// ```
    /// 
    /// ### Custom Network Configuration
    /// ```swift
    /// var config = URLSessionConfiguration.default
    /// config.timeoutIntervalForRequest = 60
    /// config.timeoutIntervalForResource = 300
    /// 
    /// let client = try await OgmiosClient(
    ///     host: "your-server.com",
    ///     port: 1337,
    ///     secure: true,
    ///     configuration: config
    /// )
    /// ```
    /// 
    /// ## See Also
    /// - <doc:GettingStarted>
    /// - <doc:TransportTypes>
    public init(
        host: String = "localhost",
        port: Int = 1337,
        path: String = "",
        secure: Bool = false,
        httpOnly: Bool = false,
        rpcVersion: String = "2.0",
        configuration: URLSessionConfiguration = .default,
        httpConnection: (any HTTPConnectable)? = nil,
        webSocketConnection: (any WebSocketConnectable)? = nil
    ) async throws{
        self.host = host
        self.port = port
        self.path = path
        self.secure = secure
        self.httpOnly = httpOnly
        self.rpcVersion = rpcVersion
        
        let scheme = (httpOnly ? "http" : "ws") + (secure ? "s" : "")
        let url = try Endpoint.url(scheme: scheme, host: host, port: port, path: path)
        self.transport = switch (httpOnly, secure) {
        case (true, true): .https(url)
        case (true, false): .http(url)
        case (false, true): .wss(url)
        case (false, false): .ws(url)
        }
        
        self.configuration = configuration
        self.session = URLSession(configuration: configuration)
        
        // Where the log goes is for the application to choose, with `LoggingSystem.bootstrap`.
        self.logger = Logger(label: "com.swift-ogmios")
        
        try await connect(
            httpConnection: httpConnection,
            webSocketConnection: webSocketConnection
        )
    }
    
    // Note: no `deinit` — `httpConnection` / `webSocketConnection` are
    // actor-isolated state and a non-isolated `deinit` cannot touch them.
    // `isolated deinit` would require macOS 15.4+, beyond this package's
    // current minimum. Underlying transports clean themselves up via their
    // own deinit; for timely WebSocket close + `transportDidDisconnect()`
    // delivery, prefer the scoped ``withClient(host:port:path:secure:httpOnly:rpcVersion:configuration:httpConnection:webSocketConnection:body:)``
    // helper, which guarantees `disconnect()` runs on every exit path.
    // Callers managing lifecycle directly must call `disconnect()` explicitly
    // before letting the client deallocate.

    // MARK: - Scoped client (with-style)

    /// Open an Ogmios connection, run `body`, then close the connection — even if
    /// `body` throws.
    ///
    /// This is the preferred entry point when the client's lifetime maps cleanly
    /// to a single piece of work. Modelled on `CardanoNode.withClient(config:body:)`
    /// from `swift-cardano-network`, the helper guarantees ``disconnect()`` runs on
    /// every exit path, including thrown errors and task cancellation.
    ///
    /// ```swift
    /// let tip = try await OgmiosClient.withClient(host: "localhost", port: 1337) { client in
    ///     try await client.ledgerStateQuery.tip.result()
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - host: The hostname or IP address of the Ogmios server. Defaults to `"localhost"`.
    ///   - port: The port number of the Ogmios server. Defaults to `1337`.
    ///   - path: Additional path component for the server URL. Defaults to empty string.
    ///   - secure: Whether to use TLS encryption (HTTPS/WSS). Defaults to `false`.
    ///   - httpOnly: Whether to use HTTP transport only. Defaults to `false`.
    ///   - rpcVersion: JSON-RPC version to use. Defaults to `"2.0"`.
    ///   - configuration: URLSession configuration for network requests. Defaults to `.default`.
    ///   - httpConnection: Custom HTTP connection implementation for dependency injection. Optional.
    ///   - webSocketConnection: Custom WebSocket connection implementation for dependency injection. Optional.
    ///   - body: A closure receiving the ready-to-use client.
    /// - Returns: The value returned by `body`.
    /// - Throws: Anything thrown by ``init(host:port:path:secure:httpOnly:rpcVersion:configuration:httpConnection:webSocketConnection:)`` or `body`.
    ///
    /// ## See Also
    /// - ``init(host:port:path:secure:httpOnly:rpcVersion:configuration:httpConnection:webSocketConnection:)``
    /// - ``disconnect()``
    @discardableResult
    public static func withClient<Result: Sendable>(
        host: String = "localhost",
        port: Int = 1337,
        path: String = "",
        secure: Bool = false,
        httpOnly: Bool = false,
        rpcVersion: String = "2.0",
        configuration: URLSessionConfiguration = .default,
        httpConnection: (any HTTPConnectable)? = nil,
        webSocketConnection: (any WebSocketConnectable)? = nil,
        body: @Sendable (OgmiosClient) async throws -> Result
    ) async throws -> Result {
        let client = try await OgmiosClient(
            host: host,
            port: port,
            path: path,
            secure: secure,
            httpOnly: httpOnly,
            rpcVersion: rpcVersion,
            configuration: configuration,
            httpConnection: httpConnection,
            webSocketConnection: webSocketConnection
        )
        do {
            let result = try await body(client)
            await client.disconnect()
            return result
        } catch {
            await client.disconnect()
            throw error
        }
    }

    // MARK: - Connection Management
    
    /// Establishes a connection to the Ogmios server.
    /// 
    /// This method is called automatically during initialization but can be used to reconnect
    /// if the connection is lost. The connection type is determined by the transport configuration
    /// set during initialization.
    ///
    /// A lost WebSocket is not opened again by itself. The server forgets the chain-sync position
    /// and the acquired mempool with the connection, so call
    /// `chainSync.findIntersection` again after reconnecting, before the next `nextBlock`.
    /// 
    /// - Parameters:
    ///   - httpConnection: Custom HTTP connection implementation for dependency injection. Optional.
    ///   - webSocketConnection: Custom WebSocket connection implementation for dependency injection. Optional.
    ///   
    /// - Throws:
    ///   - `OgmiosError.connectionError`: If the connection attempt fails
    ///   
    /// ## See Also
    /// - ``disconnect()``
    /// - <doc:ErrorHandling>
    public func connect(
        httpConnection: (any HTTPConnectable)? = nil,
        webSocketConnection: (any WebSocketConnectable)? = nil
    ) async throws {
        // Close any previously-established connection so a reconnect doesn't leak the
        // old transport. WebSocketConnection's `close()` triggers a graceful socket
        // shutdown; HTTPConnection's reference release is sufficient for cleanup.
        self.webSocketConnection?.close()
        self.webSocketConnection = nil
        self.httpConnection = nil

        switch transport {
            case .ws(let url), .wss(let url):
                self.webSocketConnection = try webSocketConnection
                    ?? WebSocketConnection(url: url, options: WebSocketOptions(configuration))
            case .http(let url), .https(let url):
                self.httpConnection = httpConnection ?? HTTPConnection(url: url, session: session)
        }
        delegate?.transportDidConnect()
    }
    
    /// Closes the connection to the Ogmios server.
    ///
    /// Closes the WebSocket transport (if any), drops the cached HTTP connection,
    /// and notifies the delegate via ``JSONRPCTransportDelegate/transportDidDisconnect()``.
    /// The connection can be re-established by calling
    /// ``connect(httpConnection:webSocketConnection:)``.
    ///
    /// > Important: Because `OgmiosClient` is an `actor` and its `deinit` cannot
    /// > touch isolated state without `isolated deinit` (macOS 15.4+), the client
    /// > does **not** automatically `disconnect()` on deallocation. Call this
    /// > explicitly before letting the client go out of scope, or use the scoped
    /// > ``withClient(host:port:path:secure:httpOnly:rpcVersion:configuration:httpConnection:webSocketConnection:body:)``
    /// > helper, which guarantees `disconnect()` runs on every exit path.
    ///
    /// ## Example
    /// ```swift
    /// let client = try await OgmiosClient()
    /// // ... use client
    /// await client.disconnect()
    /// ```
    ///
    /// ## See Also
    /// - ``connect(httpConnection:webSocketConnection:)``
    /// - ``withClient(host:port:path:secure:httpOnly:rpcVersion:configuration:httpConnection:webSocketConnection:body:)``
    public func disconnect() {
        webSocketConnection?.close()
        webSocketConnection = nil
        httpConnection = nil
        delegate?.transportDidDisconnect()
    }
        
    /// Sends a JSON-RPC request to the Ogmios server and returns the raw response data.
    /// 
    /// This is a low-level method used internally by the protocol implementations.
    /// Most users should use the higher-level protocol methods instead.
    /// 
    /// - Parameter request: The JSON-RPC request to send
    /// 
    /// - Returns: Raw response data from the server
    /// 
    /// - Throws:
    ///   - `OgmiosError.httpError` or `OgmiosError.websocketError`: If the client is disconnected
    ///   - `OgmiosError.connectionError`: If the HTTP server fails the request without an answer to it
    ///   - `OgmiosError.timeoutError`: If no reply comes in time over a WebSocket. The server may
    ///     still have acted on the request.
    ///   - ``WebSocketConnectionError``: If the WebSocket fails
    ///   - `OgmiosError.encodingError`: If the request cannot be serialized
    ///   
    /// ## Example
    /// ```swift
    /// // This is typically used internally
    /// let request = SomeJSONRPCRequest(params: params)
    /// let responseData = try await client.sendRequestJSON(request)
    /// ```
    /// 
    /// ## See Also
    /// - <doc:ErrorHandling>
    public func sendRequestJSON(_ request: any JSONRPCRequest) async throws -> Data {
        let requestJSON = try request.toJSONString()
        
        switch transport {
            case .http(_), .https(_):
                guard let httpConnection = httpConnection else {
                    throw OgmiosError.httpError("HTTPConnection not initiated")
                }
                return try await httpConnection.sendRequest(json: requestJSON)
            case .ws(_), .wss(_):
                guard let webSocketConnection = webSocketConnection else {
                    throw OgmiosError.websocketError("WebSocket not connected")
                }
                return try await webSocketConnection.sendRequest(json: requestJSON)
        }
    }
    
    /// Retrieves the health status of the Ogmios server.
    /// 
    /// This method queries the server's `/health` endpoint to check if the server is running
    /// and responsive. It works regardless of the client's transport configuration by using
    /// an HTTP GET request to the health endpoint.
    /// 
    /// - Parameter httpConnection: Custom HTTP connection for the health check. If not provided,
    ///   the connection this client is already using is reused; a temporary HTTP connection is
    ///   created only when the client has none (i.e. a WebSocket transport).
    ///   
    /// - Returns: A `Health` object containing server status information
    /// 
    /// - Throws:
    ///   - `OgmiosError.httpError`: If the health endpoint is unreachable
    ///   - `OgmiosError.decodingError`: If the health response cannot be parsed
    ///   - `OgmiosError.connectionError`: If unable to connect to the server
    ///   
    /// ## Example
    /// ```swift
    /// let client = try await OgmiosClient()
    /// 
    /// do {
    ///     let health = try await client.getServerHealth()
    ///     print("Connection to the node: \(health.connectionStatus)")
    /// } catch {
    ///     print("Health check failed: \(error)")
    /// }
    /// ```
    /// 
    /// ## Use Cases
    /// - Application startup health checks
    /// - Periodic server monitoring
    /// - Load balancer health probes
    /// - Debugging connection issues
    /// 
    /// ## See Also
    /// - <doc:ErrorHandling>
    /// - <doc:AdvancedUsage>
    public func getServerHealth(httpConnection: (any HTTPConnectable)? = nil) async throws -> Health {
        let healthCheckURL = try Endpoint.health(of: transport.url)
        
        // Prefer an explicitly supplied connection, then the one this client is already
        // using, and only fall back to a throwaway connection when neither exists — which
        // is the case for a WebSocket transport, since `/health` is plain HTTP. Reusing
        // `self.httpConnection` keeps an injected connection (a test double, a proxy, a
        // custom `URLSession`) in play instead of silently reaching the network behind it.
        // `HTTPConnection.get(url:)` honours the URL it is passed, so the connection's own
        // base URL does not interfere here.
        let connection =
            httpConnection
            ?? self.httpConnection
            ?? HTTPConnection(url: healthCheckURL, session: session)
        let responseData = try await connection.get(url: healthCheckURL)
        
        do {
            return try JSONDecoder().decode(Health.self, from: responseData)
        } catch {
            throw OgmiosError.decodingError("The server's health cannot be read: \(error)")
        }
    }
}


// MARK: - Extensions for Mini-Protocols

/// Ogmios Client Extensions for mini-protocols
extension OgmiosClient {
    
    /// Namespace for all ledger state query operations.
    /// 
    /// This struct provides access to all available ledger state queries including:
    /// - Network and protocol information
    /// - UTxO queries and account balances  
    /// - Stake pool information and delegation
    /// - Governance and voting data
    /// 
    /// All ledger queries are point-in-time snapshots of the current ledger state.
    /// 
    /// ## Topics
    /// 
    /// ### Network Information
    /// - ``tip``
    /// - ``epoch``
    /// - ``eraStart``
    /// - ``eraSummaries``
    /// 
    /// ### Protocol Parameters
    /// - ``protocolParameters``
    /// - ``proposedProtocolParameters``
    /// 
    /// ### UTxO and Balances
    /// - ``utxo``
    /// - ``rewardAccountSummaries``
    /// 
    /// ### Stake Pools
    /// - ``stakePools``
    /// - ``stakePoolsPerformances``
    /// - ``liveStakeDistribution``
    /// - ``projectedRewards``
    /// 
    /// ### Governance
    /// - ``constitution``
    /// - ``constitutionalCommittee``
    /// - ``delegateRepresentatives``
    /// - ``governanceProposals``
    /// 
    /// ### Advanced Queries
    /// - ``dump``
    /// - ``nonces``
    /// - ``operationalCertificates``
    /// - ``treasuryAndReserves``
    /// 
    /// ## See Also
    /// - <doc:LedgerStateQueries>
    public struct LedgerStateQuery: Sendable {
        private let client: OgmiosClient
        
        /// Creates a ledger state query namespace for the given client
        /// - Parameter client: The OgmiosClient instance to use for queries
        public init(client: OgmiosClient) {
            self.client = client
        }
        
        public var constitution: QueryLedgerStateConstitution {
            return QueryLedgerStateConstitution(client: self.client)
        }
        
        public var constitutionalCommittee: QueryLedgerStateConstitutionalCommittee {
            return QueryLedgerStateConstitutionalCommittee(client: self.client)
        }
        
        public var delegateRepresentatives: QueryLedgerStateDelegateRepresentatives {
            return QueryLedgerStateDelegateRepresentatives(client: self.client)
        }
        
        public var dump: QueryLedgerStateDump {
            return QueryLedgerStateDump(client: self.client)
        }
        
        public var epoch: QueryLedgerStateEpoch {
            return QueryLedgerStateEpoch(client: self.client)
        }
        
        public var eraStart: QueryLedgerStateEraStart {
            return QueryLedgerStateEraStart(client: self.client)
        }
        
        public var eraSummaries: QueryLedgerStateEraSummaries {
            return QueryLedgerStateEraSummaries(client: self.client)
        }
        
        public var governanceProposals: QueryLedgerStateGovernanceProposals {
            return QueryLedgerStateGovernanceProposals(client: self.client)
        }
        
        public var liveStakeDistribution: QueryLedgerStateLiveStakeDistribution {
            return QueryLedgerStateLiveStakeDistribution(client: self.client)
        }
        
        public var nonces: QueryLedgerStateNonces {
            return QueryLedgerStateNonces(client: self.client)
        }
        
        public var operationalCertificates: QueryLedgerStateOperationalCertificates {
            return QueryLedgerStateOperationalCertificates(client: self.client)
        }
        
        public var projectedRewards: QueryLedgerStateProjectedRewards {
            return QueryLedgerStateProjectedRewards(client: self.client)
        }
        
        public var protocolParameters: QueryLedgerStateProtocolParameters {
            return QueryLedgerStateProtocolParameters(client: self.client)
        }
        
        public var proposedProtocolParameters: QueryLedgerStateProposedProtocolParameters {
            return QueryLedgerStateProposedProtocolParameters(client: self.client)
        }
        
        public var rewardAccountSummaries: QueryLedgerStateRewardAccountSummaries {
            return QueryLedgerStateRewardAccountSummaries(client: self.client)
        }
        
        @available(*, deprecated, renamed: "stakePoolsPerformances", message: "Renamed to stakePoolsPerformances in Ogmios v6.13.0")
        public var rewardsProvenance: QueryLedgerStateRewardsProvenance {
            return QueryLedgerStateRewardsProvenance(client: self.client)
        }
        
        public var stakePools: QueryLedgerStateStakePools {
            return QueryLedgerStateStakePools(client: self.client)
        }
        
        public var stakePoolsPerformances: QueryLedgerStateStakePoolsPerformances {
            return QueryLedgerStateStakePoolsPerformances(client: self.client)
        }
        
        public var tip: QueryLedgerStateTip {
            return QueryLedgerStateTip(client: self.client)
        }
        
        public var treasuryAndReserves: QueryLedgerStateTreasuryAndReserves {
            return QueryLedgerStateTreasuryAndReserves(client: self.client)
        }
        
        public var utxo: QueryLedgerStateUtxo {
            return QueryLedgerStateUtxo(client: self.client)
        }
    }
    
    /// Namespace for network-level query operations.
    /// 
    /// This struct provides access to network-wide information queries including:
    /// - Current blockchain height and tip information
    /// - Network genesis configuration and parameters
    /// - Network start time and epoch details
    /// 
    /// Network queries provide information about the blockchain network as a whole,
    /// rather than the current ledger state.
    /// 
    /// ## Topics
    /// 
    /// ### Network Status
    /// - ``tip``
    /// - ``blockHeight``
    /// - ``startTime``
    /// 
    /// ### Network Configuration
    /// - ``genesisConfiguration``
    /// 
    /// ## See Also
    /// - <doc:LedgerStateQueries>
    public struct NetworkQuery: Sendable {
        private let client: OgmiosClient
        
        /// Creates a network query namespace for the given client
        /// - Parameter client: The OgmiosClient instance to use for queries
        public init(client: OgmiosClient) {
            self.client = client
        }
        
        public var blockHeight: QueryNetworkBlockHeight {
            return QueryNetworkBlockHeight(client: self.client)
        }
        
        public var genesisConfiguration: QueryNetworkGenesisConfiguration {
            return QueryNetworkGenesisConfiguration(client: self.client)
        }
        
        public var startTime: QueryNetworkStartTime {
            return QueryNetworkStartTime(client: self.client)
        }
        
        public var tip: QueryNetworkTip {
            return QueryNetworkTip(client: self.client)
        }
    }
    
    /// Namespace for chain synchronization protocol operations.
    /// 
    /// This struct provides access to real-time blockchain streaming functionality:
    /// - Find intersection points with the blockchain
    /// - Stream new blocks as they are produced
    /// - Handle blockchain rollbacks automatically
    /// 
    /// Chain sync requires a WebSocket connection and is essential for applications
    /// that need to stay synchronized with the blockchain in real-time.
    /// 
    /// ## Important
    /// Chain sync operations require a WebSocket connection. Ensure your client
    /// is created with `httpOnly: false`.
    /// 
    /// ## Topics
    /// 
    /// ### Chain Navigation
    /// - ``findIntersection``
    /// - ``nextBlock``
    /// 
    /// ## See Also
    /// - <doc:ChainSynchronization>
    /// - <doc:TransportTypes>
    public struct ChainSync: Sendable {
        private let client: OgmiosClient
        
        /// Creates a chain sync namespace for the given client
        /// - Parameter client: The OgmiosClient instance to use for chain sync operations
        public init(client: OgmiosClient) {
            self.client = client
        }
        
        public var findIntersection: FindIntersection {
            return FindIntersection(client: self.client)
        }
        
        public var nextBlock: NextBlock {
            return NextBlock(client: self.client)
        }
    }
    
    /// Namespace for transaction submission protocol operations.
    /// 
    /// This struct provides access to transaction submission and evaluation functionality:
    /// - Submit signed transactions to the network
    /// - Evaluate transaction execution and resource usage
    /// - Receive detailed validation error information
    /// 
    /// Transaction submission works with both HTTP and WebSocket transports,
    /// making it suitable for both one-off submissions and high-throughput applications.
    /// 
    /// ## Topics
    /// 
    /// ### Transaction Operations
    /// - ``submitTransaction``
    /// - ``evaluateTransaction``
    /// 
    /// ## See Also
    /// - <doc:TransactionSubmission>
    /// - <doc:ErrorHandling>
    public struct TransactionSubmission: Sendable {
        private let client: OgmiosClient
        
        /// Creates a transaction submission namespace for the given client
        /// - Parameter client: The OgmiosClient instance to use for transaction operations
        public init(client: OgmiosClient) {
            self.client = client
        }
        
        public var submitTransaction: SubmitTransaction {
            return SubmitTransaction(client: self.client)
        }
        
        public var evaluateTransaction: EvaluateTransaction {
            return EvaluateTransaction(client: self.client)
        }
    }
    
    /// Namespace for mempool monitoring protocol operations.
    /// 
    /// This struct provides access to mempool monitoring and transaction tracking functionality:
    /// - Acquire and release mempool snapshots
    /// - Check if specific transactions are in the mempool
    /// - Stream mempool contents and changes
    /// - Monitor mempool size and statistics
    /// 
    /// Most mempool operations require a WebSocket connection, especially streaming operations.
    /// The mempool represents the collection of unconfirmed transactions waiting to be included in blocks.
    /// 
    /// ## Important
    /// Streaming mempool operations require a WebSocket connection. Ensure your client
    /// is created with `httpOnly: false`.
    /// 
    /// ## Topics
    /// 
    /// ### Mempool Management
    /// - ``acquireMempool``
    /// - ``releaseMempool``
    /// 
    /// ### Transaction Queries
    /// - ``hasTransaction``
    /// - ``nextTransaction``
    /// - ``sizeOfMempool``
    /// 
    /// ### Convenience Methods
    /// - ``getMempoolTransactions()``
    /// - ``waitForEmptyMempool(timeoutSeconds:)``
    /// 
    /// ## See Also
    /// - <doc:MempoolMonitoring>
    /// - <doc:TransportTypes>
    public struct MempoolMonitor: Sendable {
        private let client: OgmiosClient
        
        /// Creates a mempool monitor namespace for the given client
        /// - Parameter client: The OgmiosClient instance to use for mempool operations
        public init(client: OgmiosClient) {
            self.client = client
        }
        
        public var acquireMempool: AcquireMempool {
            return AcquireMempool(client: self.client)
        }
        
        public var hasTransaction: HasTransaction {
            return HasTransaction(client: self.client)
        }
        
        public var nextTransaction: NextTransaction {
            return NextTransaction(client: self.client)
        }
        
        public var releaseMempool: ReleaseMempool {
            return ReleaseMempool(client: self.client)
        }
        
        public var sizeOfMempool: SizeOfMempool {
            return SizeOfMempool(client: self.client)
        }
        
        /// Retrieves all transactions currently in the mempool.
        /// 
        /// This convenience method automatically handles the mempool acquisition/release cycle
        /// and collects all transactions in a single operation. It's equivalent to manually
        /// acquiring the mempool, iterating through all transactions, and releasing it.
        /// 
        /// Helpers of one client run one after another, because the server has a single mempool
        /// snapshot per connection. Do not use ``acquireMempool``, ``nextTransaction`` or
        /// ``releaseMempool`` on the same client while a helper runs.
        /// 
        /// - Returns: An array of all transactions currently in the mempool
        /// 
        /// - Throws:
        ///   - `OgmiosError.websocketError`: If using HTTP-only client (WebSocket required)
        ///   - `OgmiosError.responseError`: If the server returns an error
        ///   - `OgmiosError.invalidResponse`: If the server lists more transactions than it says
        ///     it has, or lists one twice
        ///   - ``WebSocketConnectionError``: If the connection is lost during operation
        ///   
        /// ## Example
        /// ```swift
        /// let client = try await OgmiosClient(httpOnly: false)
        /// 
        /// let transactions = try await client.mempoolMonitor.getMempoolTransactions()
        /// print("Found \(transactions.count) transactions in mempool")
        /// 
        /// for transaction in transactions {
        ///     // Process each transaction
        ///     print("Transaction: \(transaction.id)")
        /// }
        /// ```
        /// 
        /// ## See Also
        /// - ``acquireMempool``
        /// - ``nextTransaction`` 
        /// - ``releaseMempool``
        /// - <doc:MempoolMonitoring>
        public func getMempoolTransactions() async throws -> [NextTransactionResult] {
            try await withMempool {
                let count = try await sizeOfMempool.execute().result.transactions.count
                guard count <= Self.maximumTransactions else {
                    throw OgmiosError.invalidResponse("The server says its mempool has \(count) transactions")
                }
                var transactions: [NextTransactionResult] = []
                var seen: Set<NextTransactionResult> = []
                while true {
                    try Task.checkCancellation()
                    let next = try await nextTransaction.execute(
                        id: JSONRPCId.generateNextNanoId()
                    ).result.transaction
                    if case .noMoreTransactions = next { return transactions }
                    guard transactions.count < count, seen.insert(next).inserted else {
                        throw OgmiosError.invalidResponse(
                            "The server listed more transactions than the \(count) in its mempool, or one twice")
                    }
                    transactions.append(next)
                }
            }
        }

        /// Far more than a node's mempool holds.
        private static let maximumTransactions = 100_000

        /// Runs `body` with the mempool acquired, and releases the mempool on every way out.
        private func withMempool<Result: Sendable>(
            _ body: () async throws -> Result
        ) async throws -> Result {
            try await client.mempoolLock.lock()
            do {
                _ = try await acquireMempool.execute()
                let result = try await body()
                await release().value
                return result
            } catch {
                // Not waited for, so that a deadline or a cancellation takes effect at once.
                _ = release()
                throw error
            }
        }

        /// Releases the mempool and then the lock, in a task of its own because the current
        /// one may be cancelled.
        private func release() -> Task<Void, Never> {
            Task {
                do {
                    _ = try await withDeadline(.now + .seconds(10), "The mempool was not released in time") {
                        try await releaseMempool.execute()
                    }
                } catch {
                    client.logger.debug("Releasing the mempool failed: \(error)")
                }
                client.mempoolLock.unlock()
            }
        }
        
        /// Waits for the mempool to become empty within the specified timeout.
        /// 
        /// This convenience method continuously monitors the mempool until it becomes empty
        /// or the timeout is reached. It's useful for testing scenarios or applications that
        /// need to wait for all pending transactions to be processed.
        /// 
        /// - Parameter timeoutSeconds: Maximum time to wait for empty mempool, with the time the
        ///   server takes to answer. Defaults to 60 seconds.
        /// 
        /// - Throws:
        ///   - `OgmiosError.timeoutError`: If the mempool doesn't empty within the timeout
        ///   - `OgmiosError.websocketError`: If using HTTP-only client (WebSocket required)
        ///   - `OgmiosError.responseError`: If the server returns an error
        ///   - ``WebSocketConnectionError``: If the connection is lost during operation
        ///   
        /// ## Example
        /// ```swift
        /// let client = try await OgmiosClient(httpOnly: false)
        /// 
        /// // Submit some transactions...
        /// 
        /// // Wait for mempool to clear
        /// do {
        ///     try await client.mempoolMonitor.waitForEmptyMempool(timeoutSeconds: 120)
        ///     print("Mempool is now empty")
        /// } catch OgmiosError.timeoutError {
        ///     print("Mempool didn't empty within timeout")
        /// }
        /// ```
        /// 
        /// ## Use Cases
        /// - Test suite cleanup
        /// - Batch processing completion
        /// - Network congestion monitoring
        /// 
        /// ## See Also
        /// - ``getMempoolTransactions()``
        /// - ``sizeOfMempool``
        /// - <doc:MempoolMonitoring>
        public func waitForEmptyMempool(timeoutSeconds: TimeInterval = 60.0) async throws {
            // A `Duration` cannot be made from an infinite or huge number.
            let limit = timeoutSeconds > 0 ? min(timeoutSeconds, 1e9) : 0
            try await withDeadline(
                .now + .seconds(limit), "Mempool did not empty within the timeout period"
            ) {
                while true {
                    let isEmpty = try await withMempool {
                        let next = try await nextTransaction.execute(id: JSONRPCId.generateNextNanoId())
                        if case .noMoreTransactions = next.result.transaction { return true }
                        return false
                    }
                    if isEmpty { return }
                    try await Task.sleep(for: .seconds(1))
                }
            }
        }
    }
}
