import Foundation
import Logging
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOSSL
import NIOWebSocket
import Synchronization
import WebSocketKit
#if canImport(Network)
import NIOTransportServices
#endif

/// One WebSocket and the requests waiting on it.
///
/// Events arrive on the socket's event loop and are handled there, in order, under a lock.
/// A reply that comes just before the server closes is therefore not lost.
final class WebSocketSession: Sendable {
    /// One try at opening the socket. Events of an earlier try are recognised by it.
    private final class Attempt: Sendable, Equatable {
        static func == (one: Attempt, other: Attempt) -> Bool { one === other }
    }

    private enum Phase {
        /// Not open yet. Also after a failed try, so that the next request tries again.
        case idle
        case connecting(Attempt, (any Channel)?)
        case open(Attempt, WebSocket, any Channel)
        case closed
    }

    private struct Pending {
        let continuation: CheckedContinuation<Data, any Error>
        /// The JSON text of the caller's id.
        let originalID: [UInt8]?
        var timeout: Scheduled<Void>?
    }

    private struct State {
        var phase = Phase.idle
        var lastNumber: UInt64 = 0
        var connectWaiters: [UInt64: CheckedContinuation<WebSocket, any Error>] = [:]
        var pending: [UInt64: Pending] = [:]
        /// Requests given up on, whose reply can still come.
        var abandoned: Set<UInt64> = []

        mutating func nextNumber() -> UInt64 {
            lastNumber += 1
            return lastNumber
        }

        mutating func takeAll() -> ([CheckedContinuation<WebSocket, any Error>], [Pending]) {
            defer {
                connectWaiters = [:]
                pending = [:]
                abandoned = []
            }
            return (Array(connectWaiters.values), Array(pending.values))
        }
    }

    private let url: URL
    private let options: WebSocketOptions
    private let group: any EventLoopGroup
    private let state = Mutex(State())
    private let logger = Logger(label: "com.swift-ogmios")

    init(url: URL, options: WebSocketOptions, group: any EventLoopGroup) {
        self.url = url
        self.options = options
        self.group = group
    }

    // MARK: - Requests

    /// These wait on the server until something new happens, so they get no time limit.
    private static let blockingMethods = ["nextBlock", "acquireMempool"].map { Array("\"\($0)\"".utf8) }

    private static let idPrefix = "swift-ogmios-"

    func request(_ json: String) async throws -> Data {
        guard let message = JSONText.Message(Array(json.utf8)) else {
            throw OgmiosError.encodingError("The request is not a JSON object")
        }
        try Task.checkCancellation()
        let socket = try await openSocket()

        let number = state.withLock { $0.nextNumber() }
        let text = String(
            decoding: message.replacingID(with: Array("\"\(Self.idPrefix)\(number)\"".utf8)), as: UTF8.self)
        let blocks = message.value("method").map(Self.blockingMethods.contains) ?? false
        let limit = blocks ? nil : options.requestTimeout

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let isOpen = state.withLock { state in
                    guard case .open(_, let current, _) = state.phase, current === socket else { return false }
                    state.pending[number] = Pending(continuation: continuation, originalID: message.value("id"))
                    return true
                }
                guard isOpen else {
                    continuation.resume(throwing: WebSocketConnectionError.closed)
                    return
                }
                // The cancellation handler may have run before the request was registered.
                if Task.isCancelled {
                    fail(number, with: CancellationError(), wasSent: false)
                    return
                }
                if let limit {
                    startTimeout(number, limit, on: socket.eventLoop)
                }
                let sent = socket.eventLoop.makePromise(of: Void.self)
                sent.futureResult.whenFailure { _ in
                    self.fail(number, with: WebSocketConnectionError.transportError, wasSent: true)
                }
                socket.send(text, promise: sent)
            }
        } onCancel: {
            fail(number, with: CancellationError(), wasSent: true)
        }
    }

    private func startTimeout(_ number: UInt64, _ limit: Duration, on eventLoop: any EventLoop) {
        let timeout = eventLoop.scheduleTask(in: TimeAmount(limit)) {
            self.fail(
                number,
                with: OgmiosError.timeoutError(
                    "No reply within \(limit). The server may still have acted on the request"),
                wasSent: true)
        }
        let isWaiting = state.withLock { state in
            guard state.pending[number] != nil else { return false }
            state.pending[number]?.timeout = timeout
            return true
        }
        if !isWaiting { timeout.cancel() }
    }

    /// Ends the wait of one request. Does nothing when it has ended already.
    private func fail(_ number: UInt64, with error: any Error, wasSent: Bool) {
        let pending = state.withLock { state in
            let pending = state.pending.removeValue(forKey: number)
            if pending != nil, wasSent { state.abandoned.insert(number) }
            return pending
        }
        pending?.timeout?.cancel()
        pending?.continuation.resume(throwing: error)
    }

    // MARK: - Replies

    private func received(_ bytes: [UInt8], in attempt: Attempt) {
        guard let message = JSONText.Message(bytes) else {
            // No request can be told from it, so nobody could be given their answer.
            end(attempt, with: OgmiosError.invalidResponse("The server sent a message that is not a JSON object"))
            return
        }
        guard message.has("id") else {
            receivedWithoutID(message, in: attempt)
            return
        }
        guard let number = Self.number(inID: message.value("id")) else { return }
        let pending = state.withLock { state in
            state.abandoned.remove(number)
            return state.pending.removeValue(forKey: number)
        }
        // A message that answers no waiting request is dropped.
        guard let pending else { return }
        deliver(message, to: pending)
    }

    /// A server that cannot read a request may answer with an error that has no id.
    private func receivedWithoutID(_ message: JSONText.Message, in attempt: Attempt) {
        guard message.has("error") else { return }
        enum Outcome { case drop, deliver(Pending), end }
        let outcome = state.withLock { state -> Outcome in
            if state.pending.isEmpty { return .drop }
            guard state.pending.count == 1, state.abandoned.isEmpty,
                  let (number, pending) = state.pending.first else { return .end }
            state.pending.removeValue(forKey: number)
            return .deliver(pending)
        }
        switch outcome {
        case .drop:
            break
        case .deliver(let pending):
            deliver(message, to: pending)
        case .end:
            let error = String(decoding: message.value("error") ?? [], as: UTF8.self)
            end(attempt, with: OgmiosError.responseError(
                "Ogmios returned an error that does not name its request: \(error)"))
        }
    }

    private func deliver(_ message: JSONText.Message, to pending: Pending) {
        pending.timeout?.cancel()
        let reply = message.replacingID(with: pending.originalID ?? Array("null".utf8))
        pending.continuation.resume(returning: Data(reply))
    }

    private static func number(inID id: [UInt8]?) -> UInt64? {
        guard let id else { return nil }
        let text = String(decoding: id, as: UTF8.self)
        guard text.hasPrefix("\"\(idPrefix)"), text.hasSuffix("\"") else { return nil }
        return UInt64(text.dropFirst(idPrefix.count + 1).dropLast())
    }

    // MARK: - Opening

    /// The open socket. Callers that come while it is being opened wait for the same one.
    private func openSocket() async throws -> WebSocket {
        let number = state.withLock { $0.nextNumber() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                enum Action { case resume(WebSocket), refuse, dial(Attempt), wait }
                let action = state.withLock { state -> Action in
                    switch state.phase {
                    case .open(_, let socket, let channel):
                        // A closed socket is not replaced: the server's session went with it.
                        return channel.isActive ? .resume(socket) : .refuse
                    case .closed:
                        return .refuse
                    case .connecting:
                        state.connectWaiters[number] = continuation
                        return .wait
                    case .idle:
                        let attempt = Attempt()
                        state.phase = .connecting(attempt, nil)
                        state.connectWaiters[number] = continuation
                        return .dial(attempt)
                    }
                }
                switch action {
                case .resume(let socket):
                    continuation.resume(returning: socket)
                case .refuse:
                    continuation.resume(throwing: WebSocketConnectionError.closed)
                case .dial(let attempt):
                    dial(attempt)
                case .wait:
                    break
                }
                if Task.isCancelled { cancelConnectWaiter(number) }
            }
        } onCancel: {
            cancelConnectWaiter(number)
        }
    }

    private func cancelConnectWaiter(_ number: UInt64) {
        let waiter = state.withLock { $0.connectWaiters.removeValue(forKey: number) }
        waiter?.resume(throwing: CancellationError())
    }

    private func dial(_ attempt: Attempt) {
        guard let target = Target(url, headers: options.headers) else {
            attemptFailed(attempt, with: OgmiosError.invalidFormat("Not a WebSocket URL: \(url)"))
            return
        }
        let eventLoop = group.any()
        let opened = eventLoop.makePromise(of: Void.self)
        opened.futureResult.whenFailure { self.attemptFailed(attempt, with: $0) }
        if let limit = options.connectTimeout {
            let timeout = eventLoop.scheduleTask(in: TimeAmount(limit)) {
                opened.fail(OgmiosError.timeoutError("The WebSocket did not open within \(limit)"))
            }
            opened.futureResult.whenComplete { _ in timeout.cancel() }
        }

        Self.bootstrap(on: group)
            .channelOption(ChannelOptions.socket(SocketOptionLevel(IPPROTO_TCP), TCP_NODELAY), value: 1)
            .connectTimeout(options.connectTimeout.map { TimeAmount($0) } ?? .hours(24))
            .connect(host: target.host, port: target.port)
            // Set up only once connected: a name can have several addresses, each of which
            // gets a channel, and one that fails says nothing about the others.
            .flatMapThrowing { channel in
                guard self.adopt(channel, for: attempt) else {
                    channel.close(mode: .all, promise: nil)
                    throw WebSocketConnectionError.closed
                }
                // Covers a server that closes at any point before the WebSocket is open.
                channel.closeFuture.whenComplete { _ in
                    opened.fail(WebSocketConnectionError.connectionError)
                    self.end(attempt, with: WebSocketConnectionError.disconnected)
                }
                try self.configure(channel, target: target, attempt: attempt, opened: opened)
            }
            .whenFailure { error in
                self.logger.debug("Connecting to \(target.host):\(target.port) failed: \(error)")
                opened.fail(WebSocketConnectionError.connectionError)
            }
    }

    private static func bootstrap(on group: any EventLoopGroup) -> any NIOClientTCPBootstrapProtocol {
        #if canImport(Network)
        if let bootstrap = NIOTSConnectionBootstrap(validatingGroup: group) { return bootstrap }
        #endif
        return ClientBootstrap(group: group)
    }

    /// Notes the channel so that ``close()`` can end it while it is being opened.
    /// - Returns: `false` when the try was given up.
    private func adopt(_ channel: any Channel, for attempt: Attempt) -> Bool {
        state.withLock { state in
            guard case .connecting(attempt, _) = state.phase else { return false }
            state.phase = .connecting(attempt, channel)
            return true
        }
    }

    private func configure(
        _ channel: any Channel, target: Target, attempt: Attempt, opened: EventLoopPromise<Void>
    ) throws {
        let pipeline = channel.pipeline.syncOperations
        let liveness = LivenessHandler(interval: options.pingInterval.map { TimeAmount($0) }) {
            self.end(attempt, with: WebSocketConnectionError.disconnected)
        }
        try pipeline.addHandler(liveness, name: LivenessHandler.name)
        if target.isSecure {
            let context = try NIOSSLContext(configuration: options.tls)
            do {
                try pipeline.addHandler(NIOSSLClientHandler(context: context, serverHostname: target.host))
            } catch let error as NIOSSLExtraError where error == .cannotUseIPAddressInSNI {
                try pipeline.addHandler(NIOSSLClientHandler(context: context, serverHostname: nil))
            }
        }

        let sizeLimit = min(max(options.maximumMessageSize, 1), Int(UInt32.max))
        var webSocket = WebSocket.Configuration()
        webSocket.maxAccumulatedFrameSize = sizeLimit
        webSocket.maxAccumulatedFrameCount = 1 << 16
        // The default key comes from a generator that all connections share without a lock.
        var generator = SystemRandomNumberGenerator()
        let upgrader = NIOWebSocketClientUpgrader(
            requestKey: NIOWebSocketClientUpgrader.randomRequestKey(using: &generator),
            maxFrameSize: sizeLimit,
            automaticErrorHandling: true
        ) { [webSocket] channel, _ in
            WebSocket.client(on: channel, config: webSocket) { socket in
                self.opened(socket, on: channel, attempt: attempt, promise: opened)
            }
        }
        try pipeline.addHTTPClientHandlers(
            leftOverBytesStrategy: .forwardBytes,
            withClientUpgrade: (
                upgraders: [upgrader],
                completionHandler: { context in
                    context.pipeline.syncOperations.removeHandler(name: UpgradeRequestHandler.name, promise: nil)
                }
            ))
        try pipeline.addHandler(
            UpgradeRequestHandler(head: target.upgradeRequest) { reason in
                self.logger.debug("Opening the WebSocket failed: \(reason)")
                opened.fail(WebSocketConnectionError.connectionError)
            }, name: UpgradeRequestHandler.name)
    }

    /// Runs on the event loop, before any frame is read.
    private func opened(
        _ socket: WebSocket, on channel: any Channel, attempt: Attempt, promise: EventLoopPromise<Void>
    ) {
        socket.onText { _, text in self.received(Array(text.utf8), in: attempt) }
        socket.onBinary { _, buffer in self.received(Array(buffer.readableBytesView), in: attempt) }
        do {
            try channel.pipeline.syncOperations.addHandler(FrameErrorHandler { error in
                self.end(attempt, with: error)
            })
            try channel.pipeline.syncOperations.handler(type: LivenessHandler.self).start { socket.sendPing() }
        } catch {
            promise.fail(WebSocketConnectionError.connectionError)
            return
        }
        let waiters = state.withLock { state -> [CheckedContinuation<WebSocket, any Error>]? in
            guard case .connecting(attempt, _) = state.phase else { return nil }
            state.phase = .open(attempt, socket, channel)
            defer { state.connectWaiters = [:] }
            return Array(state.connectWaiters.values)
        }
        guard let waiters else {
            // Given up while the server was answering.
            channel.close(mode: .all, promise: nil)
            return
        }
        promise.succeed(())
        for waiter in waiters { waiter.resume(returning: socket) }
    }

    private func attemptFailed(_ attempt: Attempt, with error: any Error) {
        let (channel, waiters) = state.withLock { state -> ((any Channel)?, [CheckedContinuation<WebSocket, any Error>]) in
            guard case .connecting(attempt, let channel) = state.phase else { return (nil, []) }
            state.phase = .idle
            return (channel, state.takeAll().0)
        }
        channel?.close(mode: .all, promise: nil)
        for waiter in waiters { waiter.resume(throwing: error) }
    }

    // MARK: - Closing

    /// Closes the connection for good and ends every waiting request.
    func close() {
        let (phase, waiters, pending) = state.withLock { state in
            let phase = state.phase
            state.phase = .closed
            let (waiters, pending) = state.takeAll()
            return (phase, waiters, pending)
        }
        switch phase {
        case .idle, .closed:
            break
        case .connecting(_, let channel):
            channel?.close(mode: .all, promise: nil)
        case .open(_, let socket, let channel):
            // The socket closes when the server answers, or when the time is up.
            let deadline = channel.eventLoop.scheduleTask(in: TimeAmount(options.closeTimeout)) {
                channel.close(mode: .all, promise: nil)
            }
            channel.closeFuture.whenComplete { _ in deadline.cancel() }
            socket.close(code: .goingAway, promise: nil)
        }
        for waiter in waiters { waiter.resume(throwing: WebSocketConnectionError.closed) }
        Self.fail(pending, with: WebSocketConnectionError.closed)
    }

    /// The open socket of `attempt` has ended, or must end because of `error`.
    private func end(_ attempt: Attempt, with error: any Error) {
        let ended = state.withLock { state -> ((any Channel), [Pending])? in
            guard case .open(attempt, _, let channel) = state.phase else { return nil }
            state.phase = .closed
            return (channel, state.takeAll().1)
        }
        guard let (channel, pending) = ended else { return }
        channel.close(mode: .all, promise: nil)
        Self.fail(pending, with: error)
    }

    private static func fail(_ pending: [Pending], with error: any Error) {
        for request in pending {
            request.timeout?.cancel()
            request.continuation.resume(throwing: error)
        }
    }
}

// MARK: - Where to connect

extension WebSocketSession {
    /// The parts of a `ws` or `wss` URL that opening a connection needs.
    private struct Target {
        let isSecure: Bool
        let host: String
        let port: Int
        let upgradeRequest: HTTPRequestHead

        /// Set by the WebSocket handshake itself.
        private static let reservedHeaders: Set<String> = [
            "host", "connection", "upgrade", "content-length", "transfer-encoding",
            "sec-websocket-key", "sec-websocket-version", "sec-websocket-accept",
            "sec-websocket-extensions",
        ]

        init?(_ url: URL, headers: [String: String]) {
            guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
                  let scheme = parts.scheme?.lowercased(), ["ws", "wss"].contains(scheme),
                  let host = url.host, !host.isEmpty else { return nil }
            isSecure = scheme == "wss"
            self.host = host.hasPrefix("[") ? String(host.dropFirst().dropLast()) : host
            let defaultPort = isSecure ? 443 : 80
            port = parts.port ?? defaultPort

            var uri = parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath
            if let query = parts.percentEncodedQuery { uri += "?\(query)" }
            var fields = HTTPHeaders()
            let name = self.host.contains(":") ? "[\(self.host)]" : self.host
            fields.add(name: "Host", value: port == defaultPort ? name : "\(name):\(port)")
            for (name, value) in headers where !Self.reservedHeaders.contains(name.lowercased()) {
                fields.add(name: name, value: value)
            }
            upgradeRequest = HTTPRequestHead(version: .http1_1, method: .GET, uri: uri, headers: fields)
        }
    }
}

// MARK: - Channel handlers

/// Sends the request that opens the WebSocket. Removed once the server has agreed to it.
private final class UpgradeRequestHandler: ChannelInboundHandler, RemovableChannelHandler {
    typealias InboundIn = HTTPClientResponsePart
    typealias OutboundOut = HTTPClientRequestPart

    static let name = "swift-ogmios.upgrade-request"

    private let head: HTTPRequestHead
    private let onRefusal: @Sendable (String) -> Void
    private var isSent = false

    init(head: HTTPRequestHead, onRefusal: @escaping @Sendable (String) -> Void) {
        self.head = head
        self.onRefusal = onRefusal
    }

    func handlerAdded(context: ChannelHandlerContext) {
        if context.channel.isActive { send(context) }
    }

    func channelActive(context: ChannelHandlerContext) {
        send(context)
        context.fireChannelActive()
    }

    private func send(_ context: ChannelHandlerContext) {
        guard !isSent else { return }
        isSent = true
        context.write(wrapOutboundOut(.head(head)), promise: nil)
        context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
    }

    /// The upgrade handler keeps an agreeing answer to itself, so any answer here is a refusal.
    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        guard case .head(let head) = unwrapInboundIn(data) else { return }
        refuse(context, "the server answered \(head.status)")
    }

    func errorCaught(context: ChannelHandlerContext, error: any Error) {
        refuse(context, "\(error)")
    }

    private func refuse(_ context: ChannelHandlerContext, _ reason: String) {
        onRefusal(reason)
        context.close(promise: nil)
    }
}

/// Ends the connection on a frame that cannot be read, whether or not the server answers the
/// close frame that WebSocketKit sends for it.
private final class FrameErrorHandler: ChannelInboundHandler {
    typealias InboundIn = NIOAny

    private let onError: @Sendable (any Error) -> Void

    init(onError: @escaping @Sendable (any Error) -> Void) {
        self.onError = onError
    }

    func errorCaught(context: ChannelHandlerContext, error: any Error) {
        switch error {
        case NIOWebSocketError.invalidFrameLength,
             NIOWebSocketFrameAggregator.Error.accumulatedFrameSizeIsTooLarge,
             NIOWebSocketFrameAggregator.Error.tooManyFragments:
            onError(WebSocketConnectionError.messageTooLarge)
        default:
            onError(WebSocketConnectionError.transportError)
        }
    }
}

/// Pings the server, and reports when nothing at all has come from it for a whole interval
/// after a ping. Sits next to the socket, so a long message still arriving counts as life.
private final class LivenessHandler: ChannelInboundHandler {
    typealias InboundIn = NIOAny
    typealias InboundOut = NIOAny

    static let name = "swift-ogmios.liveness"

    private let interval: TimeAmount?
    private let onSilence: @Sendable () -> Void
    private var heardSincePing = true
    private var task: RepeatedTask?

    init(interval: TimeAmount?, onSilence: @escaping @Sendable () -> Void) {
        self.interval = interval
        self.onSilence = onSilence
    }

    func start(ping: @escaping @Sendable () -> Void) {
        guard let interval, let eventLoop else { return }
        let handler = NIOLoopBound(self, eventLoop: eventLoop)
        task = eventLoop.scheduleRepeatedTask(initialDelay: interval, delay: interval) { task in
            guard handler.value.heardSincePing else {
                task.cancel()
                handler.value.onSilence()
                return
            }
            handler.value.heardSincePing = false
            ping()
        }
    }

    private var eventLoop: (any EventLoop)?

    func handlerAdded(context: ChannelHandlerContext) {
        eventLoop = context.eventLoop
    }

    func handlerRemoved(context: ChannelHandlerContext) {
        task?.cancel()
        task = nil
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        heardSincePing = true
        context.fireChannelRead(data)
    }
}
