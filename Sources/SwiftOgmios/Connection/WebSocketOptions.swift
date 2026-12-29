import Foundation
import NIOSSL
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Settings of a ``WebSocketConnection``.
///
/// ``OgmiosClient`` fills them from its `URLSessionConfiguration`; see <doc:TransportTypes>
/// for what is taken over.
public struct WebSocketOptions: Sendable {
    /// Headers sent with the request that opens the WebSocket.
    public var headers: [String: String] = [:]

    /// How long opening the connection may take, from the DNS lookup to the server's answer
    /// to the WebSocket upgrade. `nil` means no limit.
    public var connectTimeout: Duration? = .seconds(60)

    /// How long to wait for the reply to a request. `nil` means no limit.
    ///
    /// Not applied to `nextBlock` and `acquireMempool`, which wait on the server until
    /// something new happens. ``pingInterval`` finds a dead server during those.
    public var requestTimeout: Duration? = .seconds(60)

    /// How often to ask the server for a sign of life. When it sends nothing at all for this
    /// long after being asked, the connection is closed. `nil` turns this off.
    public var pingInterval: Duration? = .seconds(60)

    /// The largest message accepted from the server, in bytes. A larger one closes the
    /// connection with ``WebSocketConnectionError/messageTooLarge``.
    public var maximumMessageSize: Int = 64 << 20

    /// How long the server may take to answer the closing of the connection before the
    /// socket is closed anyway.
    public var closeTimeout: Duration = .seconds(3)

    /// The TLS settings of a `wss` connection.
    var tls: TLSConfiguration = {
        var tls = TLSConfiguration.makeClientConfiguration()
        tls.minimumTLSVersion = .tlsv12
        return tls
    }()

    public init() {}

    /// The settings of `configuration` that have a meaning for a WebSocket.
    /// - Throws: `OgmiosError.invalidFormat` when it allows no TLS version from 1.2 up.
    init(_ configuration: URLSessionConfiguration) throws {
        for (name, value) in configuration.httpAdditionalHeaders ?? [:] {
            guard let name = name as? String else { continue }
            headers[name] = "\(value)"
        }
        requestTimeout = Self.limit(configuration.timeoutIntervalForRequest)
        connectTimeout = requestTimeout
        #if canImport(Darwin)
        if configuration.tlsMinimumSupportedProtocolVersion == .TLSv13 {
            tls.minimumTLSVersion = .tlsv13
        }
        switch configuration.tlsMaximumSupportedProtocolVersion {
        case .TLSv13:
            break
        case .TLSv12 where tls.minimumTLSVersion == .tlsv12:
            tls.maximumTLSVersion = .tlsv12
        case .TLSv10, .TLSv11, .TLSv12, .DTLSv10, .DTLSv12:
            throw OgmiosError.invalidFormat(
                "The configuration's highest TLS version is below the lowest one allowed for a WebSocket (1.2, or the configured minimum)")
        @unknown default:
            break
        }
        #endif
    }

    /// `nil` for an interval that sets no limit.
    private static func limit(_ interval: TimeInterval) -> Duration? {
        guard interval > 0, interval < 86_400 * 365 else { return nil }
        return .milliseconds(Int64((interval * 1000).rounded(.up)))
    }
}
