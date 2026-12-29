# Transport Types

Understand HTTP vs WebSocket transports, optimize for security and performance, and implement best practices for mobile applications.

## Overview

SwiftOgmios supports both HTTP/HTTPS and WebSocket/WSS transport protocols, each with distinct advantages and use cases. This tutorial covers when to use each transport type, security considerations, performance optimization, and mobile-specific best practices.

Understanding transport types is crucial for building efficient, secure, and battery-friendly Cardano applications.

## Transport Comparison

| Feature | HTTP/HTTPS | WebSocket/WSS |
|---------|------------|---------------|
| **Connection Model** | Request-Response | Persistent Bidirectional |
| **Best For** | Simple queries, occasional use | Real-time monitoring, continuous data |
| **Battery Impact** | Lower (intermittent connections) | Higher (persistent connections) |
| **Latency** | Higher (connection overhead) | Lower (connection reuse) |
| **Throughput** | Lower | Higher for multiple requests |
| **Complexity** | Simple | More complex |
| **Error Handling** | Simpler | More sophisticated required |
| **Mobile Networks** | More resilient to network changes | Sensitive to network interruptions |

## HTTP/HTTPS Transport

### When to Use HTTP Transport

HTTP transport is ideal for:
- **Simple Queries**: One-off ledger state queries
- **Occasional Updates**: Periodic data fetching
- **Mobile Applications**: Battery-sensitive applications
- **Unreliable Networks**: Applications that frequently switch networks
- **Simple Architecture**: When you don't need real-time updates

### Basic HTTP Usage

```swift path=null start=null
import SwiftOgmios

// Create HTTP client
let httpClient = try await OgmiosClient(
    host: "localhost",
    port: 1337,
    secure: false,      // Use HTTP
    httpOnly: true      // Force HTTP transport
)

// Perform simple queries
let epochResponse = try await httpClient.ledgerStateQuery.epoch.execute()
print("Current epoch: \(epochResponse.result)")

// HTTP is automatically closed after each request
// No need to manage persistent connections
```

### HTTPS for Production

```swift path=null start=null
// Production HTTPS client
let httpsClient = try await OgmiosClient(
    host: "your-ogmios-server.com",
    port: 443,
    secure: true,       // Use HTTPS
    httpOnly: true      // Force HTTPS transport
)

// All communication is encrypted via TLS
let tipResponse = try await httpsClient.ledgerStateQuery.tip.execute()
print("Secure tip query: \(tipResponse.result)")
```

### HTTP Performance Optimization

```swift path=null start=null
class OptimizedHTTPClient {
    private let client: OgmiosClient
    
    init(host: String, port: Int, secure: Bool = true) async throws {
        // Configure optimized URLSession
        let config = URLSessionConfiguration.default
        config.httpMaximumConnectionsPerHost = 6
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300
        
        self.client = try await OgmiosClient(
            host: host,
            port: port,
            secure: secure,
            httpOnly: true,
            configuration: config
        )
    }
    
    func batchQueries() async throws {
        // Execute multiple queries concurrently
        async let epochTask = client.ledgerStateQuery.epoch.execute()
        async let tipTask = client.ledgerStateQuery.tip.execute()
        async let poolsTask = client.ledgerStateQuery.stakePools.execute()
        
        let (epochResponse, tipResponse, poolsResponse) = try await (epochTask, tipTask, poolsTask)
        
        print("Batch results:")
        print("  Epoch: \(epochResponse.result)")
        print("  Tip: \(tipResponse.result.slot)")
        print("  Pools: \(poolsResponse.result.count)")
    }
}
```

## WebSocket Transport

### When to Use WebSocket Transport

WebSocket transport excels for:
- **Real-Time Applications**: Chain sync, mempool monitoring
- **High-Frequency Queries**: Many requests over time
- **Bidirectional Communication**: When server needs to push data
- **Low Latency Requirements**: Gaming, trading applications
- **Persistent Connections**: Long-running applications

### Basic WebSocket Usage

```swift path=null start=null
// Create WebSocket client
let wsClient = try await OgmiosClient(
    host: "localhost",
    port: 1337,
    secure: false,      // Use WS
    httpOnly: false     // Use WebSocket transport
)

// Connection remains open for multiple requests
let epochResponse = try await wsClient.ledgerStateQuery.epoch.execute()
let tipResponse = try await wsClient.ledgerStateQuery.tip.execute()

// WebSocket connection is reused automatically
print("Epoch: \(epochResponse.result)")
print("Tip: \(tipResponse.result.slot)")

// Close the connection when done; it is not closed when the client goes out of scope
await wsClient.disconnect()
```

### WSS for Production

```swift path=null start=null
// Production WSS client with enhanced security
let wssClient = try await OgmiosClient(
    host: "secure-ogmios-server.com",
    port: 443,
    secure: true,       // Use WSS (WebSocket Secure)
    httpOnly: false
)

// All WebSocket communication is encrypted via TLS
```

### WebSocket Connection Management

The connection opens with the first request. Several requests can wait for their replies at the
same time, and each gets the reply that carries its id.

- A reply must come within 60 seconds, or the configuration's `timeoutIntervalForRequest`.
  `nextBlock` and `acquireMempool` have no limit, because the server answers them only when
  something new happens.
- The client asks a quiet server for a sign of life every 60 seconds, and closes the connection
  when none comes. You need no heartbeat of your own for that.
- A message over 64 MiB closes the connection.
- **A lost connection is not opened again by itself.** Every later request fails until you call
  ``OgmiosClient/connect(httpConnection:webSocketConnection:)``. The server forgets the
  chain-sync position and the acquired mempool with the connection, so call `findIntersection`
  again before the next `nextBlock`.

An example of a manager that reconnects:

```swift path=null start=null
actor WebSocketManager {
    private var client: OgmiosClient?
    private let config: ConnectionConfig
    private var reconnectAttempts = 0
    private let maxReconnectAttempts = 5
    private var heartbeatTask: Task<Void, Never>?
    
    struct ConnectionConfig {
        let host: String
        let port: Int
        let secure: Bool
        let heartbeatInterval: TimeInterval = 30.0
        let reconnectDelay: TimeInterval = 5.0
    }
    
    init(config: ConnectionConfig) {
        self.config = config
    }
    
    func connect() async throws {
        guard client == nil else { return }
        
        do {
            client = try await OgmiosClient(
                host: config.host,
                port: config.port,
                secure: config.secure,
                httpOnly: false
            )
            
            reconnectAttempts = 0
            startHeartbeat()
            print("WebSocket connected successfully")
            
        } catch {
            print("Connection failed: \(error)")
            await scheduleReconnect()
            throw error
        }
    }
    
    func disconnect() {
        heartbeatTask?.cancel()
        if let client { Task { await client.disconnect() } }
        client = nil
        print("WebSocket disconnected")
    }
    
    func execute<T>(_ operation: (OgmiosClient) async throws -> T) async throws -> T {
        guard let client = client else {
            throw TransportError.notConnected
        }
        
        do {
            return try await operation(client)
        } catch {
            print("Operation failed: \(error)")
            
            // Check if we need to reconnect
            if shouldReconnectOnError(error) {
                await scheduleReconnect()
            }
            
            throw error
        }
    }
    
    private func startHeartbeat() {
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: UInt64(config.heartbeatInterval * 1_000_000_000))
                    await self?.performHeartbeat()
                } catch {
                    break
                }
            }
        }
    }
    
    private func performHeartbeat() async {
        do {
            _ = try await client?.ledgerStateQuery.tip.execute()
        } catch {
            print("Heartbeat failed: \(error)")
            await scheduleReconnect()
        }
    }
    
    private func scheduleReconnect() async {
        guard reconnectAttempts < maxReconnectAttempts else {
            print("Max reconnect attempts exceeded")
            return
        }
        
        reconnectAttempts += 1
        disconnect()
        
        print("Reconnecting in \(config.reconnectDelay) seconds (attempt \(reconnectAttempts))")
        
        try? await Task.sleep(nanoseconds: UInt64(config.reconnectDelay * 1_000_000_000))
        
        do {
            try await connect()
        } catch {
            print("Reconnect failed: \(error)")
        }
    }
    
    private func shouldReconnectOnError(_ error: Error) -> Bool {
        switch error {
        case is WebSocketConnectionError,
             OgmiosError.websocketError(_),
             OgmiosError.httpError(_):
            return true
        default:
            return false
        }
    }
}

enum TransportError: Error {
    case notConnected
    case connectionLost
    case reconnectFailed
}

// Usage
let manager = WebSocketManager(config: WebSocketManager.ConnectionConfig(
    host: "localhost",
    port: 1337,
    secure: false
))

try await manager.connect()

let epoch = try await manager.execute { client in
    return try await client.ledgerStateQuery.epoch.execute()
}

print("Current epoch: \(epoch.result)")
```

## Security Considerations

### TLS Configuration

Pass `secure: true` for every server that is not on your own machine or network. The server's
certificate is checked against the system's trusted authorities, for HTTPS and for WSS.

```swift path=null start=null
let config = URLSessionConfiguration.default
config.tlsMinimumSupportedProtocolVersion = .TLSv13   // WSS needs at least 1.2

let client = try await OgmiosClient(
    host: "production-ogmios.example.com",
    port: 443,
    secure: true,
    configuration: config
)
```

A configuration whose highest TLS version is below 1.2 is refused for WSS with
`OgmiosError.invalidFormat`. Certificate pinning is not supported. An application that needs it
can pass its own ``HTTPConnectable`` or ``WebSocketConnectable``.

### What a WebSocket Takes From the Configuration

A WebSocket does not run on `URLSession`. Of the `URLSessionConfiguration` it uses only:

| Setting | Effect on a WebSocket |
|---------|-----------------------|
| `httpAdditionalHeaders` | Sent with the request that opens the WebSocket |
| `timeoutIntervalForRequest` | Limit for opening the connection, and for each reply |
| `tlsMinimumSupportedProtocolVersion`, `tlsMaximumSupportedProtocolVersion` | As for HTTPS, from TLS 1.2 up (Apple platforms) |

Everything else is ignored, **including proxy settings**: a WebSocket connects to the server
directly. ``WebSocketOptions`` has the settings that `URLSessionConfiguration` lacks:

```swift path=null start=null
var options = WebSocketOptions()
options.headers = ["Authorization": "Bearer \(apiKey)"]
options.pingInterval = .seconds(20)
options.maximumMessageSize = 256 << 20   // for very large answers; 64 MiB by default

let url = URL(string: "wss://production-ogmios.example.com")!
let client = try await OgmiosClient(
    host: "production-ogmios.example.com",
    port: 443,
    secure: true,
    webSocketConnection: WebSocketConnection(url: url, options: options)
)
```

### Authentication and Authorization

```swift path=null start=null
class AuthenticatedOgmiosClient {
    private let baseClient: OgmiosClient
    private let apiKey: String
    
    init(host: String, port: Int, apiKey: String) async throws {
        self.apiKey = apiKey
        
        let config = URLSessionConfiguration.default
        config.httpAdditionalHeaders = [
            "Authorization": "Bearer \(apiKey)",
            "User-Agent": "SwiftOgmios/1.0.0",
            "Accept": "application/json"
        ]
        
        self.baseClient = try await OgmiosClient(
            host: host,
            port: port,
            secure: true,
            httpOnly: true,
            configuration: config
        )
    }
    
    func authenticatedQuery<T: JSONRPCResponse>(
        _ operation: (OgmiosClient) async throws -> T
    ) async throws -> T {
        do {
            return try await operation(baseClient)
        } catch OgmiosError.httpError(let message) where message.contains("401") {
            throw AuthenticationError.invalidCredentials
        } catch OgmiosError.httpError(let message) where message.contains("403") {
            throw AuthenticationError.accessDenied
        } catch {
            throw error
        }
    }
}

enum AuthenticationError: Error, LocalizedError {
    case invalidCredentials
    case accessDenied
    
    var errorDescription: String? {
        switch self {
        case .invalidCredentials:
            return "Invalid API credentials"
        case .accessDenied:
            return "Access denied - insufficient permissions"
        }
    }
}
```

## Mobile Optimization

### Battery-Efficient Patterns

```swift path=null start=null
@MainActor
class MobileOptimizedClient: ObservableObject {
    @Published var connectionState: ConnectionState = .disconnected
    @Published var isBackgroundMode = false
    
    private var client: OgmiosClient?
    private let config: MobileConfig
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    
    enum ConnectionState {
        case disconnected
        case connecting
        case connected
        case backgrounded
    }
    
    struct MobileConfig {
        let useHTTPInBackground: Bool = true
        let backgroundSyncInterval: TimeInterval = 300 // 5 minutes
        let foregroundSyncInterval: TimeInterval = 30  // 30 seconds
        let batteryOptimizationEnabled: Bool = true
    }
    
    init(config: MobileConfig = MobileConfig()) {
        self.config = config
        setupAppLifecycleObservers()
    }
    
    private func setupAppLifecycleObservers() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appWillEnterForeground),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )
    }
    
    @objc private func appDidEnterBackground() {
        isBackgroundMode = true
        
        if config.useHTTPInBackground {
            // Switch to HTTP for background mode
            Task {
                await switchToBackgroundMode()
            }
        }
    }
    
    @objc private func appWillEnterForeground() {
        isBackgroundMode = false
        endBackgroundTask()
        
        Task {
            await switchToForegroundMode()
        }
    }
    
    private func switchToBackgroundMode() async {
        beginBackgroundTask()
        
        // Close WebSocket connections to save battery
        client = nil
        connectionState = .backgrounded
        
        // Create HTTP client for occasional background updates
        do {
            client = try await OgmiosClient(
                host: "your-server.com",
                port: 443,
                secure: true,
                httpOnly: true
            )
        } catch {
            print("Failed to create background HTTP client: \(error)")
        }
    }
    
    private func switchToForegroundMode() async {
        connectionState = .connecting
        
        do {
            // Recreate WebSocket client for real-time updates
            client = try await OgmiosClient(
                host: "your-server.com",
                port: 443,
                secure: true,
                httpOnly: false
            )
            
            connectionState = .connected
        } catch {
            print("Failed to create foreground WebSocket client: \(error)")
            connectionState = .disconnected
        }
    }
    
    private func beginBackgroundTask() {
        backgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in
            self?.endBackgroundTask()
        }
    }
    
    private func endBackgroundTask() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }
    
    func performOptimizedQuery<T>(
        _ operation: (OgmiosClient) async throws -> T
    ) async throws -> T {
        guard let client = client else {
            throw TransportError.notConnected
        }
        
        return try await operation(client)
    }
}
```

### Network Change Handling

```swift path=null start=null
import Network

class NetworkAwareClient: ObservableObject {
    @Published var networkStatus: NetworkStatus = .unknown
    @Published var connectionQuality: ConnectionQuality = .unknown
    
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "NetworkMonitor")
    private var client: OgmiosClient?
    
    enum NetworkStatus {
        case unknown
        case unavailable
        case wifi
        case cellular
        case ethernet
    }
    
    enum ConnectionQuality {
        case unknown
        case poor
        case moderate
        case good
        case excellent
    }
    
    init() {
        startNetworkMonitoring()
    }
    
    private func startNetworkMonitoring() {
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                self?.handleNetworkChange(path)
            }
        }
        monitor.start(queue: queue)
    }
    
    @MainActor
    private func handleNetworkChange(_ path: NWPath) {
        // Update network status
        if path.status == .satisfied {
            if path.usesInterfaceType(.wifi) {
                networkStatus = .wifi
                connectionQuality = .excellent
            } else if path.usesInterfaceType(.cellular) {
                networkStatus = .cellular
                connectionQuality = assessCellularQuality(path)
            } else if path.usesInterfaceType(.wiredEthernet) {
                networkStatus = .ethernet
                connectionQuality = .excellent
            }
        } else {
            networkStatus = .unavailable
            connectionQuality = .unknown
        }
        
        // Adapt transport based on network quality
        Task {
            await adaptTransportToNetwork()
        }
    }
    
    private func assessCellularQuality(_ path: NWPath) -> ConnectionQuality {
        // Simplified cellular quality assessment
        if path.isExpensive {
            return .moderate // Cellular data
        }
        return .good
    }
    
    private func adaptTransportToNetwork() async {
        let shouldUseHTTP = networkStatus == .cellular || connectionQuality == .poor
        
        do {
            client = try await OgmiosClient(
                host: "your-server.com",
                port: 443,
                secure: true,
                httpOnly: shouldUseHTTP
            )
            
            print("Adapted transport: \(shouldUseHTTP ? "HTTP" : "WebSocket") for \(networkStatus)")
            
        } catch {
            print("Failed to adapt transport: \(error)")
        }
    }
    
    deinit {
        monitor.cancel()
    }
}
```

## Performance Benchmarking

### Transport Performance Comparison

```swift path=null start=null
class TransportBenchmark {
    struct BenchmarkResult {
        let transportType: String
        let operationsPerSecond: Double
        let averageLatency: TimeInterval
        let totalTime: TimeInterval
        let successRate: Double
    }
    
    static func benchmarkTransports(
        host: String,
        port: Int,
        operations: Int = 100
    ) async throws -> [BenchmarkResult] {
        
        var results: [BenchmarkResult] = []
        
        // Benchmark HTTP
        let httpResult = try await benchmarkHTTP(
            host: host,
            port: port,
            operations: operations
        )
        results.append(httpResult)
        
        // Benchmark WebSocket
        let wsResult = try await benchmarkWebSocket(
            host: host,
            port: port,
            operations: operations
        )
        results.append(wsResult)
        
        return results
    }
    
    private static func benchmarkHTTP(
        host: String,
        port: Int,
        operations: Int
    ) async throws -> BenchmarkResult {
        
        let client = try await OgmiosClient(
            host: host,
            port: port,
            secure: false,
            httpOnly: true
        )
        
        let startTime = Date()
        var latencies: [TimeInterval] = []
        var successes = 0
        
        for _ in 0..<operations {
            let operationStart = Date()
            
            do {
                _ = try await client.ledgerStateQuery.tip.execute()
                let latency = Date().timeIntervalSince(operationStart)
                latencies.append(latency)
                successes += 1
            } catch {
                print("HTTP operation failed: \(error)")
            }
        }
        
        let totalTime = Date().timeIntervalSince(startTime)
        let averageLatency = latencies.reduce(0, +) / Double(latencies.count)
        let opsPerSecond = Double(successes) / totalTime
        let successRate = Double(successes) / Double(operations)
        
        return BenchmarkResult(
            transportType: "HTTP",
            operationsPerSecond: opsPerSecond,
            averageLatency: averageLatency,
            totalTime: totalTime,
            successRate: successRate
        )
    }
    
    private static func benchmarkWebSocket(
        host: String,
        port: Int,
        operations: Int
    ) async throws -> BenchmarkResult {
        
        let client = try await OgmiosClient(
            host: host,
            port: port,
            secure: false,
            httpOnly: false
        )
        
        let startTime = Date()
        var latencies: [TimeInterval] = []
        var successes = 0
        
        for _ in 0..<operations {
            let operationStart = Date()
            
            do {
                _ = try await client.ledgerStateQuery.tip.execute()
                let latency = Date().timeIntervalSince(operationStart)
                latencies.append(latency)
                successes += 1
            } catch {
                print("WebSocket operation failed: \(error)")
            }
        }
        
        let totalTime = Date().timeIntervalSince(startTime)
        let averageLatency = latencies.reduce(0, +) / Double(latencies.count)
        let opsPerSecond = Double(successes) / totalTime
        let successRate = Double(successes) / Double(operations)
        
        return BenchmarkResult(
            transportType: "WebSocket",
            operationsPerSecond: opsPerSecond,
            averageLatency: averageLatency,
            totalTime: totalTime,
            successRate: successRate
        )
    }
    
    static func printBenchmarkResults(_ results: [BenchmarkResult]) {
        print("\n📊 Transport Benchmark Results:")
        print("=" * 50)
        
        for result in results {
            print("\n\(result.transportType):")
            print("  Operations/sec: \(String(format: "%.2f", result.operationsPerSecond))")
            print("  Avg latency: \(String(format: "%.3f", result.averageLatency))s")
            print("  Total time: \(String(format: "%.2f", result.totalTime))s")
            print("  Success rate: \(String(format: "%.1f", result.successRate * 100))%")
        }
        
        if results.count >= 2 {
            let httpResult = results.first { $0.transportType == "HTTP" }!
            let wsResult = results.first { $0.transportType == "WebSocket" }!
            
            let speedupFactor = wsResult.operationsPerSecond / httpResult.operationsPerSecond
            let latencyImprovement = (httpResult.averageLatency - wsResult.averageLatency) / httpResult.averageLatency * 100
            
            print("\n🚀 Performance Comparison:")
            print("  WebSocket is \(String(format: "%.2f", speedupFactor))x faster")
            print("  WebSocket has \(String(format: "%.1f", latencyImprovement))% lower latency")
        }
    }
}

// Usage
let results = try await TransportBenchmark.benchmarkTransports(
    host: "localhost",
    port: 1337,
    operations: 50
)
TransportBenchmark.printBenchmarkResults(results)
```

## Best Practices Summary

### HTTP/HTTPS Best Practices

1. **Use for Simple Queries**: One-off requests and periodic updates
2. **Enable Connection Reuse**: Configure URLSession for connection pooling
3. **Cache in Your App**: Every request is a POST, so `URLCache` never stores a response
4. **Handle Timeouts**: Set reasonable timeout values
5. **Batch Concurrent Requests**: Use async/await for parallel queries
6. **Mobile Optimization**: Prefer HTTP for background operations

### WebSocket Best Practices

1. **Use for Real-Time Data**: Chain sync, mempool monitoring, live updates
2. **Keep the Ping On**: `pingInterval` finds a server that went silent
3. **Handle Reconnection**: Automatic reconnection with exponential backoff
4. **Monitor Connection Health**: Track connection state and quality
5. **Graceful Degradation**: Fall back to HTTP when WebSocket fails
6. **Resource Management**: Properly close connections when not needed

### Security Best Practices

1. **Always Use TLS in Production**: HTTPS/WSS for encrypted communication
2. **Leave Certificate Validation On**: It is the default; never accept a server's certificate unchecked
3. **Mind Proxies**: A WebSocket does not use the configuration's proxy settings
4. **Use Authentication**: API keys or tokens when required
5. **Monitor for Security Issues**: Log and alert on authentication failures
6. **Regular Security Updates**: Keep dependencies and certificates updated

### Mobile Best Practices

1. **Adapt to Network Conditions**: Switch transports based on connectivity
2. **Optimize for Battery**: Use HTTP in background, WebSocket in foreground
3. **Handle Network Changes**: Monitor and adapt to network state changes
4. **Implement Background Tasks**: Proper background execution handling
5. **Respect Data Usage**: Be mindful of cellular data consumption
6. **Test on Real Devices**: Verify performance across different network conditions

## See Also

- <doc:GettingStarted> - Basic setup and transport selection
- <doc:ErrorHandling> - Transport-specific error handling strategies
- <doc:ChainSynchronization> - WebSocket usage for real-time block streaming
- <doc:MempoolMonitoring> - Transport considerations for mempool monitoring
- <doc:AdvancedUsage> - Advanced transport patterns and optimization techniques