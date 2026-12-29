import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import NIOCore
import Synchronization
import Testing
@testable import SwiftOgmios

/// The id the client put on the wire, as JSON text.
private func wireID(_ request: String) -> String {
    let object = try? JSONSerialization.jsonObject(with: Data(request.utf8)) as? [String: Any]
    return "\"\(object?["id"] as? String ?? "")\""
}

private func name(_ request: String) -> String {
    let object = try? JSONSerialization.jsonObject(with: Data(request.utf8)) as? [String: Any]
    return object?["method"] as? String ?? ""
}

private func echo(_ request: String) -> String {
    #"{"jsonrpc":"2.0","method":"\#(name(request))","result":"\#(name(request))","id":\#(wireID(request))}"#
}

private func result(_ data: Data) -> String? {
    (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["result"] as? String
}

private func request(_ method: String, id: String? = nil) -> String {
    #"{"jsonrpc":"2.0","method":"\#(method)"\#(id.map { ",\"id\":\($0)" } ?? "")}"#
}

private func connect(
    _ server: LoopbackServer, _ change: (inout WebSocketOptions) -> Void = { _ in }
) -> WebSocketConnection {
    var options = WebSocketOptions()
    options.connectTimeout = .seconds(10)
    options.requestTimeout = .seconds(10)
    change(&options)
    return WebSocketConnection(url: URL(string: "ws://127.0.0.1:\(server.port)")!, options: options)
}

private func error(of body: () async throws -> Void) async -> (any Error)? {
    do { try await body(); return nil } catch { return error }
}

private func isError(_ error: (any Error)?, _ expected: WebSocketConnectionError) -> Bool {
    (error as? WebSocketConnectionError).map { "\($0)" == "\(expected)" } ?? false
}

@Suite("WebSocket connection", .timeLimit(.minutes(1)))
struct WebSocketConnectionTests {
    // MARK: Matching replies

    @Test("Replies in another order reach their own requests")
    func outOfOrder() async throws {
        let held = Mutex<[String]>([])
        let server = try await LoopbackServer.webSocket { socket, text in
            let all = held.withLock { $0.append(text); return $0 }
            if all.count == 5 { for text in all.reversed() { socket.send(echo(text)) } }
        }
        defer { server.stop() }
        let connection = connect(server)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<5 {
                group.addTask {
                    // All five callers use the same id, which must not matter.
                    let reply = try await connection.sendRequest(json: request("m\(index)", id: "7"))
                    #expect(result(reply) == "m\(index)")
                }
            }
            try await group.waitForAll()
        }
        #expect(server.connections == 1)
        #expect(Set(server.texts.map(wireID)).count == 5)
    }

    @Test("The caller's id is put back", arguments: [#""abc""#, "42", "null", nil])
    func callersID(id: String?) async throws {
        let server = try await LoopbackServer.webSocket { $0.send(echo($1)) }
        defer { server.stop() }
        let reply = try await connect(server).sendRequest(json: request("m", id: id))
        #expect(String(decoding: reply, as: UTF8.self).hasSuffix("\"id\":\(id ?? "null")}"))
    }

    @Test("Messages nobody asked for are dropped")
    func unrequested() async throws {
        let server = try await LoopbackServer.webSocket(onOpen: { socket in
            for _ in 0..<1000 { socket.send(#"{"jsonrpc":"2.0","method":"m","result":"forged","id":"x"}"#) }
            socket.send(#"{"jsonrpc":"2.0","method":"m","result":"forged"}"#)
        }) { $0.send(echo($1)) }
        defer { server.stop() }
        #expect(result(try await connect(server).sendRequest(json: request("m"))) == "m")
    }

    @Test("A reply sent just before the server closes is delivered")
    func replyThenClose() async throws {
        let server = try await LoopbackServer.webSocket { socket, text in
            socket.send(echo(text))
            socket.close()
        }
        defer { server.stop() }
        for _ in 0..<20 {
            #expect(result(try await connect(server).sendRequest(json: request("m"))) == "m")
        }
    }

    @Test("An error without an id goes to the only waiting request")
    func errorWithoutID() async throws {
        let server = try await LoopbackServer.webSocket { socket, _ in
            socket.send(#"{"jsonrpc":"2.0","error":{"code":-32600,"message":"bad"}}"#)
        }
        defer { server.stop() }
        let reply = try await connect(server).sendRequest(json: request("m", id: "1"))
        #expect(String(decoding: reply, as: UTF8.self).contains("-32600"))
    }

    @Test("An error without an id ends every waiting request when there are several")
    func errorWithoutIDForSeveral() async throws {
        let count = Mutex(0)
        let server = try await LoopbackServer.webSocket { socket, _ in
            if count.withLock({ $0 += 1; return $0 }) == 3 {
                socket.send(#"{"jsonrpc":"2.0","error":{"code":-32600,"message":"bad"}}"#)
            }
        }
        defer { server.stop() }
        let connection = connect(server)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<3 {
                group.addTask {
                    let error = await error { _ = try await connection.sendRequest(json: request("m")) }
                    guard case OgmiosError.responseError(let message?)? = error else {
                        Issue.record("\(String(describing: error))")
                        return
                    }
                    #expect(message.contains("-32600"))
                }
            }
        }
    }

    // MARK: Opening

    @Test("Overlapping first requests share one connection")
    func singleConnection() async throws {
        let server = try await LoopbackServer.webSocket { $0.send(echo($1)) }
        defer { server.stop() }
        let connection = connect(server)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<50 {
                group.addTask { _ = try await connection.sendRequest(json: request("m")) }
            }
            try await group.waitForAll()
        }
        #expect(server.connections == 1)
    }

    @Test("A host name works when the server listens on only one of its addresses")
    func severalAddresses() async throws {
        // localhost is also ::1, where nothing listens.
        let server = try await LoopbackServer.webSocket { $0.send(echo($1)) }
        defer { server.stop() }
        for _ in 0..<20 {
            let connection = WebSocketConnection(url: URL(string: "ws://localhost:\(server.port)")!)
            #expect(result(try await connection.sendRequest(json: request("m"))) == "m")
        }
    }

    @Test("A port where nothing listens fails the request")
    func nothingListens() async throws {
        let server = try await LoopbackServer.raw { _ in }
        server.stop()
        #expect(await eventually {
            (try? Data(contentsOf: URL(string: "http://127.0.0.1:\(server.port)/")!)) == nil
        })
        let error = await error { _ = try await connect(server).sendRequest(json: request("m")) }
        #expect(isError(error, .connectionError))
    }

    @Test("A server that closes during the handshake fails the request")
    func closedInHandshake() async throws {
        let server = try await LoopbackServer.raw { channel in
            channel.eventLoop.scheduleTask(in: .milliseconds(50)) { channel.close(promise: nil) }
        }
        defer { server.stop() }
        let error = await error { _ = try await connect(server).sendRequest(json: request("m")) }
        #expect(isError(error, .connectionError))
    }

    @Test("A server that refuses the WebSocket fails the request")
    func refused() async throws {
        let server = try await LoopbackServer.http { _ in .init(status: .forbidden, body: "no") }
        defer { server.stop() }
        let error = await error { _ = try await connect(server).sendRequest(json: request("m")) }
        #expect(isError(error, .connectionError))
        #expect(await eventually { server.closedConnections == 1 })
    }

    @Test("A server that never answers the handshake runs into the time limit")
    func silentHandshake() async throws {
        let server = try await LoopbackServer.raw { _ in }
        defer { server.stop() }
        let connection = connect(server) { $0.connectTimeout = .milliseconds(200) }
        let error = await error { _ = try await connection.sendRequest(json: request("m")) }
        guard case OgmiosError.timeoutError? = error else {
            Issue.record("\(String(describing: error))")
            return
        }
        #expect(await eventually { server.closedConnections == 1 })
    }

    @Test("A request after a failed try opens the connection again")
    func retry() async throws {
        let tries = Mutex(0)
        let server = try await LoopbackServer.raw { channel in
            tries.withLock { $0 += 1 }
            channel.close(promise: nil)
        }
        defer { server.stop() }
        let connection = connect(server)
        for _ in 0..<2 {
            let error = await error { _ = try await connection.sendRequest(json: request("m")) }
            #expect(isError(error, .connectionError))
        }
        #expect(tries.withLock { $0 } == 2)
    }

    @Test("Closing during the handshake ends the request and the socket")
    func closeWhileConnecting() async throws {
        let server = try await LoopbackServer.raw { _ in }
        defer { server.stop() }
        let connection = connect(server)
        let sending = Task { try await connection.sendRequest(json: request("submitTransaction")) }
        #expect(await eventually { server.connections == 1 })
        connection.close()
        let error = await error { _ = try await sending.value }
        #expect(isError(error, .closed))
        #expect(await eventually { server.closedConnections == 1 })
    }

    @Test("The configured headers are sent, except those of the handshake")
    func headers() async throws {
        let server = try await LoopbackServer.webSocket { $0.send(echo($1)) }
        defer { server.stop() }
        let connection = connect(server) { $0.headers = ["Authorization": "Bearer t", "Upgrade": "other"] }
        _ = try await connection.sendRequest(json: request("m"))
        let head = try #require(server.requests.first)
        #expect(head.headers["authorization"] == ["Bearer t"])
        #expect(head.headers["upgrade"] == ["websocket"])
        #expect(head.headers["host"] == ["127.0.0.1:\(server.port)"])
    }

    // MARK: Message sizes

    @Test("A large reply is read, in one frame and in many")
    func largeReply() async throws {
        let body = String(repeating: "a", count: 3 << 20)
        let server = try await LoopbackServer.webSocket { socket, text in
            let reply = #"{"method":"m","result":"\#(body)","id":\#(wireID(text))}"#
            if name(text) == "whole" { socket.send(reply) } else { socket.sendFragments(reply, size: 4096) }
        }
        defer { server.stop() }
        let connection = connect(server)
        #expect(result(try await connection.sendRequest(json: request("whole")))?.count == body.count)
        #expect(result(try await connection.sendRequest(json: request("pieces")))?.count == body.count)
    }

    @Test("A message over the limit ends the connection", arguments: [true, false])
    func tooLarge(whole: Bool) async throws {
        let server = try await LoopbackServer.webSocket(answersControlFrames: false) { socket, text in
            let reply = #"{"method":"m","result":"\#(String(repeating: "a", count: 200_000))","id":\#(wireID(text))}"#
            if whole { socket.send(reply) } else { socket.sendFragments(reply, size: 4096) }
        }
        defer { server.stop() }
        let connection = connect(server) { $0.maximumMessageSize = 100_000 }
        let error = await error { _ = try await connection.sendRequest(json: request("m")) }
        #expect(isError(error, .messageTooLarge), "\(String(describing: error))")
        #expect(await eventually { server.closedConnections == 1 })
    }

    // MARK: Waiting

    @Test("A request without a reply runs into the time limit, and its late reply is dropped")
    func timeout() async throws {
        let first = Mutex<String?>(nil)
        let server = try await LoopbackServer.webSocket { socket, text in
            if name(text) == "slow" {
                first.withLock { $0 = text }
            } else {
                if let slow = first.withLock({ $0 }) { socket.send(echo(slow)) }
                socket.send(echo(text))
            }
        }
        defer { server.stop() }
        let connection = connect(server) { $0.requestTimeout = .milliseconds(300) }
        let error = await error { _ = try await connection.sendRequest(json: request("slow")) }
        guard case OgmiosError.timeoutError? = error else {
            Issue.record("\(String(describing: error))")
            return
        }
        #expect(result(try await connection.sendRequest(json: request("next"))) == "next")
    }

    @Test("Requests that wait for something new have no time limit", arguments: ["nextBlock", "acquireMempool"])
    func noTimeout(method: String) async throws {
        let server = try await LoopbackServer.webSocket { socket, text in
            socket.channel.eventLoop.scheduleTask(in: .milliseconds(500)) { socket.send(echo(text)) }
        }
        defer { server.stop() }
        let connection = connect(server) { $0.requestTimeout = .milliseconds(100) }
        #expect(result(try await connection.sendRequest(json: request(method))) == method)
    }

    @Test("A server that has gone silent is noticed while waiting for a block")
    func silence() async throws {
        let server = try await LoopbackServer.webSocket(answersControlFrames: false) { _, _ in }
        defer { server.stop() }
        let connection = connect(server) { $0.pingInterval = .milliseconds(100) }
        let error = await error { _ = try await connection.sendRequest(json: request("nextBlock")) }
        #expect(isError(error, .disconnected))
    }

    @Test("A server that answers pings is not taken for silent")
    func pings() async throws {
        let server = try await LoopbackServer.webSocket { socket, text in
            socket.channel.eventLoop.scheduleTask(in: .seconds(1)) { socket.send(echo(text)) }
        }
        defer { server.stop() }
        let connection = connect(server) { $0.pingInterval = .milliseconds(300) }
        #expect(result(try await connection.sendRequest(json: request("nextBlock"))) == "nextBlock")
    }

    @Test("Cancelling the task ends the wait and leaves the connection usable")
    func cancellation() async throws {
        let server = try await LoopbackServer.webSocket { socket, text in
            if name(text) != "nextBlock" { socket.send(echo(text)) }
        }
        defer { server.stop() }
        let connection = connect(server)
        let waiting = Task { try await connection.sendRequest(json: request("nextBlock")) }
        #expect(await eventually { server.texts.count == 1 })
        waiting.cancel()
        let error = await error { _ = try await waiting.value }
        #expect(error is CancellationError)
        #expect(result(try await connection.sendRequest(json: request("m"))) == "m")
    }

    @Test("Cancelling at any moment never hangs or crashes")
    func cancellationRace() async throws {
        let server = try await LoopbackServer.webSocket { $0.send(echo($1)) }
        defer { server.stop() }
        let connection = connect(server)
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<500 {
                group.addTask {
                    let sending = Task { try await connection.sendRequest(json: request("m\(index)")) }
                    if index.isMultiple(of: 3) { await Task.yield() }
                    if index.isMultiple(of: 2) { sending.cancel() }
                    switch await sending.result {
                    case .success(let reply): #expect(result(reply) == "m\(index)")
                    case .failure(let error): #expect(error is CancellationError)
                    }
                }
            }
        }
    }

    // MARK: Closing

    @Test("A lost connection fails the waiting request and is not opened again by itself")
    func noSilentRedial() async throws {
        let server = try await LoopbackServer.webSocket { socket, _ in socket.close() }
        defer { server.stop() }
        let connection = connect(server)
        let first = await error { _ = try await connection.sendRequest(json: request("m")) }
        #expect(isError(first, .disconnected))
        let second = await error { _ = try await connection.sendRequest(json: request("nextBlock")) }
        #expect(isError(second, .closed))
        #expect(server.connections == 1)
    }

    @Test("Closing ends the socket when the server ignores the close frame")
    func forcedClose() async throws {
        let server = try await LoopbackServer.webSocket(answersControlFrames: false) { socket, text in
            if name(text) == "m" { socket.send(echo(text)) }
        }
        defer { server.stop() }
        let connection = connect(server) { $0.closeTimeout = .milliseconds(200) }
        _ = try await connection.sendRequest(json: request("m"))
        let waiting = Task { try await connection.sendRequest(json: request("nextBlock")) }
        #expect(await eventually { server.texts.count == 2 })
        connection.close()
        let error = await error { _ = try await waiting.value }
        #expect(isError(error, .closed))
        #expect(await eventually { server.closedConnections == 1 })
    }

    @Test("Letting go of the connection closes the socket")
    func deallocation() async throws {
        let server = try await LoopbackServer.webSocket { $0.send(echo($1)) }
        defer { server.stop() }
        do {
            let connection = connect(server)
            _ = try await connection.sendRequest(json: request("m"))
        }
        #expect(await eventually { server.closedConnections == 1 })
    }
}

@Suite("Settings taken from a URLSessionConfiguration")
struct WebSocketOptionsTests {
    @Test func headersAndTimeout() throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["Authorization": "Bearer t"]
        configuration.timeoutIntervalForRequest = 1.5
        let options = try WebSocketOptions(configuration)
        #expect(options.headers == ["Authorization": "Bearer t"])
        #expect(options.requestTimeout == .milliseconds(1500))
        #expect(options.connectTimeout == .milliseconds(1500))
        #expect(options.tls.minimumTLSVersion == .tlsv12)
        #expect(options.tls.certificateVerification == .fullVerification)
    }

    #if canImport(Darwin)
    @Test func tlsVersions() throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv13
        #expect(try WebSocketOptions(configuration).tls.minimumTLSVersion == .tlsv13)
        configuration.tlsMaximumSupportedProtocolVersion = .TLSv12
        #expect(throws: OgmiosError.self) { try WebSocketOptions(configuration) }
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        #expect(try WebSocketOptions(configuration).tls.maximumTLSVersion == .tlsv12)
    }
    #endif
}
