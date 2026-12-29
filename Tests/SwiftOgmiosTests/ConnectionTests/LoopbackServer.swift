import Foundation
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOWebSocket
import Synchronization

/// A server on 127.0.0.1 whose behaviour a test decides.
final class LoopbackServer: Sendable {
    struct Record {
        var connections = 0
        var closedConnections = 0
        var texts: [String] = []
        var requests: [HTTPRequestHead] = []
    }

    struct Reply {
        var status: HTTPResponseStatus = .ok
        var headers: [(String, String)] = []
        var body = ""
    }

    /// One WebSocket, seen from the server.
    struct Socket: Sendable {
        let channel: any Channel

        func send(_ text: String) {
            send(Array(text.utf8)[...], opcode: .text, fin: true)
        }

        func send(_ bytes: ArraySlice<UInt8>, opcode: WebSocketOpcode, fin: Bool) {
            channel.writeAndFlush(
                WebSocketFrame(fin: fin, opcode: opcode, data: channel.allocator.buffer(bytes: bytes)), promise: nil)
        }

        /// Sends `text` in pieces of `size` bytes.
        func sendFragments(_ text: String, size: Int) {
            var rest = Array(text.utf8)[...]
            var opcode = WebSocketOpcode.text
            while !rest.isEmpty {
                let piece = rest.prefix(size)
                rest = rest.dropFirst(size)
                send(piece, opcode: opcode, fin: rest.isEmpty)
                opcode = .continuation
            }
        }

        func close() { channel.close(promise: nil) }
    }

    let port: Int
    private let channel: any Channel
    private let record: Box

    final class Box: Sendable {
        let value = Mutex(Record())
    }

    var connections: Int { record.value.withLock { $0.connections } }
    var closedConnections: Int { record.value.withLock { $0.closedConnections } }
    var texts: [String] { record.value.withLock { $0.texts } }
    var requests: [HTTPRequestHead] { record.value.withLock { $0.requests } }

    private init(
        setUp: @escaping @Sendable (any Channel, Box) throws -> Void
    ) async throws {
        let record = Box()
        self.record = record
        channel = try await ServerBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .childChannelInitializer { channel in
                record.value.withLock { $0.connections += 1 }
                channel.closeFuture.whenComplete { _ in record.value.withLock { $0.closedConnections += 1 } }
                return channel.eventLoop.makeCompletedFuture { try setUp(channel, record) }
            }
            .bind(host: "127.0.0.1", port: 0).get()
        port = channel.localAddress!.port!
    }

    func stop() { channel.close(promise: nil) }

    /// Accepts connections and does only what `onAccept` does.
    static func raw(onAccept: @escaping @Sendable (any Channel) -> Void) async throws -> LoopbackServer {
        try await LoopbackServer { channel, _ in onAccept(channel) }
    }

    static func http(
        reply: @escaping @Sendable (HTTPRequestHead) -> Reply
    ) async throws -> LoopbackServer {
        try await LoopbackServer { channel, record in
            try channel.pipeline.syncOperations.configureHTTPServerPipeline()
            try channel.pipeline.syncOperations.addHandler(HTTPHandler(record: record, reply: reply))
        }
    }

    /// - Parameter answersControlFrames: Whether pings and close frames get their answer.
    static func webSocket(
        answersControlFrames: Bool = true,
        onOpen: @escaping @Sendable (Socket) -> Void = { _ in },
        onText: @escaping @Sendable (Socket, String) -> Void
    ) async throws -> LoopbackServer {
        try await LoopbackServer { channel, record in
            let upgrader = NIOWebSocketServerUpgrader(
                maxFrameSize: 1 << 24,
                shouldUpgrade: { channel, head in
                    record.value.withLock { $0.requests.append(head) }
                    return channel.eventLoop.makeSucceededFuture([:])
                },
                upgradePipelineHandler: { channel, _ in
                    channel.eventLoop.makeCompletedFuture {
                        try channel.pipeline.syncOperations.addHandler(
                            FrameHandler(record: record, answers: answersControlFrames, onText: onText))
                        onOpen(Socket(channel: channel))
                    }
                })
            try channel.pipeline.syncOperations.configureHTTPServerPipeline(
                withServerUpgrade: (upgraders: [upgrader], completionHandler: { _ in }))
        }
    }

    private final class HTTPHandler: ChannelInboundHandler {
        typealias InboundIn = HTTPServerRequestPart
        typealias OutboundOut = HTTPServerResponsePart

        private let record: Box
        private let reply: @Sendable (HTTPRequestHead) -> Reply
        private var head: HTTPRequestHead?

        init(record: Box, reply: @escaping @Sendable (HTTPRequestHead) -> Reply) {
            self.record = record
            self.reply = reply
        }

        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            switch unwrapInboundIn(data) {
            case .head(let head):
                self.head = head
                record.value.withLock { $0.requests.append(head) }
            case .body:
                break
            case .end:
                guard let head else { return }
                let reply = reply(head)
                var headers = HTTPHeaders(reply.headers)
                headers.add(name: "Content-Length", value: "\(reply.body.utf8.count)")
                context.write(wrapOutboundOut(.head(.init(version: .http1_1, status: reply.status, headers: headers))), promise: nil)
                context.write(wrapOutboundOut(.body(.byteBuffer(ByteBuffer(string: reply.body)))), promise: nil)
                context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
            }
        }
    }

    private final class FrameHandler: ChannelInboundHandler {
        typealias InboundIn = WebSocketFrame
        typealias OutboundOut = WebSocketFrame

        private let record: Box
        private let answers: Bool
        private let onText: @Sendable (Socket, String) -> Void

        init(record: Box, answers: Bool, onText: @escaping @Sendable (Socket, String) -> Void) {
            self.record = record
            self.answers = answers
            self.onText = onText
        }

        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            let frame = unwrapInboundIn(data)
            switch frame.opcode {
            case .text:
                let text = String(buffer: frame.unmaskedData)
                record.value.withLock { $0.texts.append(text) }
                onText(Socket(channel: context.channel), text)
            case .ping where answers:
                context.writeAndFlush(
                    wrapOutboundOut(WebSocketFrame(fin: true, opcode: .pong, data: frame.unmaskedData)), promise: nil)
            case .connectionClose where answers:
                let channel = context.channel
                context.writeAndFlush(
                    wrapOutboundOut(WebSocketFrame(fin: true, opcode: .connectionClose, data: frame.unmaskedData))
                ).whenComplete { _ in channel.close(promise: nil) }
            default:
                break
            }
        }
    }
}

/// Waits until `condition` holds, for at most `limit`.
func eventually(within limit: Duration = .seconds(5), _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + limit
    while !condition() {
        if ContinuousClock.now > deadline { return false }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}
