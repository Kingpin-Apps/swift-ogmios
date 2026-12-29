import Foundation
import NIOCore
import NIOPosix
import WebSocketKit

public protocol WebSocketConnectable: Connectable, Sendable {
    func close()
}

/// Enumeration of possible errors that might occur while using ``WebSocketConnection``.
public enum WebSocketConnectionError: Error {
    case connectionError
    case transportError
    case encodingError
    case decodingError
    /// The connection ended while a reply was awaited. The server may still have acted on
    /// the request: a transaction whose submission ends like this may have been accepted.
    case disconnected
    /// The connection was closed before the request was sent. It is not opened again by
    /// itself, because the server forgets the chain-sync position and the acquired mempool
    /// with it: call ``OgmiosClient/connect(httpConnection:webSocketConnection:)``.
    case closed
    /// The server sent a message over ``WebSocketOptions/maximumMessageSize``.
    case messageTooLarge
}

/// A WebSocket connection on swift-nio and Vapor's `WebSocketKit`.
///
/// Works on Apple platforms and Linux.
///
/// The connection is established lazily on the first `sendRequest` call, and overlapping
/// first calls share one connection. Requests may overlap: each is sent with an id of its
/// own and gets the reply that carries that id. The caller's id is put back into the reply.
///
/// Cancelling the task that waits for a reply ends the wait at once. The request may have
/// reached the server by then; its reply is dropped.
public final class WebSocketConnection: WebSocketConnectable {
    private let session: WebSocketSession

    public convenience init(
        url: URL,
        eventLoopGroup: any EventLoopGroup = MultiThreadedEventLoopGroup.singleton
    ) {
        self.init(url: url, options: WebSocketOptions(), eventLoopGroup: eventLoopGroup)
    }

    public init(
        url: URL,
        options: WebSocketOptions,
        eventLoopGroup: any EventLoopGroup = MultiThreadedEventLoopGroup.singleton
    ) {
        self.session = WebSocketSession(url: url, options: options, group: eventLoopGroup)
    }

    deinit {
        session.close()
    }

    public func sendRequest(json: String) async throws -> Data {
        try await session.request(json)
    }

    public func close() {
        session.close()
    }
}
