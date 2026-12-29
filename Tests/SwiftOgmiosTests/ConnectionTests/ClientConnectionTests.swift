import Foundation
import Synchronization
import Testing
@testable import SwiftOgmios

private func responseMessage(_ body: () async throws -> Void) async -> String? {
    do { try await body(); return nil } catch OgmiosError.responseError(let message) { return message } catch { return nil }
}

/// A WebSocket stand-in that answers with what `reply` returns.
private final class ScriptedConnection: WebSocketConnectable {
    let methods = Mutex<[String]>([])
    let reply: @Sendable (String) async throws -> String

    init(_ reply: @escaping @Sendable (String) async throws -> String) { self.reply = reply }

    func close() {}

    func sendRequest(json: String) async throws -> Data {
        let object = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        let method = object?["method"] as? String ?? ""
        methods.withLock { $0.append(method) }
        return Data(#"{"jsonrpc":"2.0","method":"\#(method)",\#(try await reply(method))}"#.utf8)
    }

    func count(_ method: String) -> Int { methods.withLock { $0.filter { $0 == method }.count } }
}

private let acquired = #""result":{"acquired":"mempool","slot":1}"#
private let released = #""result":{"released":"mempool"}"#
private func size(_ count: Int) -> String {
    #""result":{"maxCapacity":{"bytes":1},"currentSize":{"bytes":1},"transactions":{"count":\#(count)}}"#
}
private func transaction(_ index: Int) -> String {
    #""result":{"transaction":{"id":"\#(String(format: "%064x", index))"}}"#
}

@Suite("Server addresses")
struct EndpointTests {
    @Test(arguments: [
        ("localhost", 1337, "", "ws://localhost:1337/"),
        ("localhost", 1337, "/api/v1", "ws://localhost:1337/api/v1"),
        ("::1", 1337, "", "ws://[::1]:1337/"),
        ("[::1]", 1337, "", "ws://[::1]:1337/"),
        ("wss.example.com", 443, "ws", "ws://wss.example.com:443/ws"),
    ])
    func accepted(host: String, port: Int, path: String, url: String) throws {
        #expect(try Endpoint.url(scheme: "ws", host: host, port: port, path: path).absoluteString == url)
    }

    @Test(arguments: [
        ("", 1337, ""), ("a b", 1337, ""), ("good.example@evil.example", 1337, ""), ("evil.example/x", 1337, ""),
        ("evil.example?", 1337, ""), ("evil.example#", 1337, ""), ("host:80", 1337, ""), ("a\nb", 1337, ""),
        ("localhost", 0, ""), ("localhost", 65536, ""), ("localhost", -1, ""), ("localhost", 1337, "a b"),
    ])
    func refused(host: String, port: Int, path: String) async {
        await #expect(throws: OgmiosError.self) {
            _ = try await OgmiosClient(host: host, port: port, path: path)
        }
    }

    @Test func healthChangesOnlyTheScheme() async throws {
        for (secure, scheme) in [(false, "http"), (true, "https")] {
            let connection = RecordingHTTPConnection()
            let client = try await OgmiosClient(host: "wss.news.example", path: "ws", secure: secure)
            _ = try await client.getServerHealth(httpConnection: connection)
            #expect(connection.requestedURLs.map(\.absoluteString) == ["\(scheme)://wss.news.example:1337/ws/health"])
        }
    }
}

@Suite("HTTP connection", .timeLimit(.minutes(1)))
struct HTTPConnectionTests {
    private func client(_ server: LoopbackServer) async throws -> OgmiosClient {
        try await OgmiosClient(host: "127.0.0.1", port: server.port, httpOnly: true, configuration: .ephemeral)
    }

    @Test("A rejection sent with status 400 keeps its code and message")
    func rejection() async throws {
        let server = try await LoopbackServer.http { _ in
            .init(status: .badRequest, body: #"{"jsonrpc":"2.0","method":"submitTransaction","error":{"code":3117,"message":"Unknown inputs.","data":{"unknownOutputReferences":[]}},"id":null}"#)
        }
        defer { server.stop() }
        let client = try await client(server)
        let message = await responseMessage {
            _ = try await client.transactionSubmission.submitTransaction.execute(
                params: .init(transaction: .init(cbor: "80")))
        }
        #expect(message == "Ogmios returned an error: 3117 Unknown inputs.")
    }

    @Test("A failure without an answer is a connection error")
    func failure() async throws {
        let server = try await LoopbackServer.http { _ in .init(status: .badGateway, body: "<html>") }
        defer { server.stop() }
        let client = try await client(server)
        do {
            _ = try await client.ledgerStateQuery.tip.execute()
            Issue.record("no error")
        } catch OgmiosError.connectionError(let message) {
            #expect(message?.hasPrefix("HTTP Error: 502,") == true)
        }
    }

    @Test("A redirect to another server is refused, for requests and for the health")
    func redirectAway() async throws {
        let other = try await LoopbackServer.http { _ in .init(body: #"{"forged":true}"#) }
        defer { other.stop() }
        let server = try await LoopbackServer.http { _ in
            .init(status: .temporaryRedirect, headers: [("Location", "http://127.0.0.1:\(other.port)/")])
        }
        defer { server.stop() }
        let client = try await client(server)
        await #expect(throws: OgmiosError.self) { _ = try await client.ledgerStateQuery.tip.execute() }
        await #expect(throws: OgmiosError.self) { _ = try await client.getServerHealth() }
        #expect(server.requests.count == 2)
        #expect(other.connections == 0)
    }

    @Test("A redirect on the same server is followed")
    func redirectWithin() async throws {
        let server = try await LoopbackServer.http { head in
            head.uri == "/health"
                ? .init(status: .temporaryRedirect, headers: [("Location", "/other")])
                : .init(body: healthAtStart)
        }
        defer { server.stop() }
        #expect(try await client(server).getServerHealth().connectionStatus == "disconnected")
    }

    @Test("The health is read whatever its status is", arguments: [200, 202, 500])
    func health(status: Int) async throws {
        let server = try await LoopbackServer.http { _ in .init(status: .init(statusCode: status), body: healthAtStart) }
        defer { server.stop() }
        let health = try await client(server).getServerHealth()
        #expect(health.connectionStatus == "disconnected")
        #expect(health.lastKnownTip == nil)
        #expect(health.networkSynchronization == nil)
        #expect(health.currentEra == nil)
        #expect(health.network == nil)
    }

    @Test("A health that cannot be read is a decoding error")
    func unreadableHealth() async throws {
        let server = try await LoopbackServer.http { _ in .init(body: "{}") }
        defer { server.stop() }
        let client = try await client(server)
        do {
            _ = try await client.getServerHealth()
            Issue.record("no error")
        } catch OgmiosError.decodingError {}
    }
}

private let healthAtStart = """
{"startTime":"2025-09-10T12:57:15.352626Z","lastKnownTip":"origin","lastTipUpdate":null,
 "networkSynchronization":null,"currentEra":null,"connectionStatus":"disconnected","currentEpoch":null,
 "slotInEpoch":null,"version":"v6.13.0","network":null,
 "metrics":{"totalConnections":0,"totalUnrouted":0,"totalMessages":0,"activeConnections":0,
 "runtimeStats":{"cpuTime":0,"maxHeapSize":0,"currentHeapSize":0,"gcCpuTime":0},
 "sessionDurations":{"max":0,"min":0,"mean":0}}}
"""

@Suite("Error replies")
struct ErrorReplyTests {
    private func submit(_ reply: String) async throws -> (any Error)? {
        let client = try await OgmiosClient(webSocketConnection: ScriptedConnection { _ in reply })
        do {
            _ = try await client.transactionSubmission.submitTransaction.execute(
                params: .init(transaction: .init(cbor: "80")))
            return nil
        } catch { return error }
    }

    @Test("A rejection is reported whether or not its details can be read", arguments: [
        #""error":{"code":3117,"message":"No."},"id":null"#,
        #""error":{"code":3117,"message":"No.","data":{"unknownOutputReferences":7}},"id":null"#,
        #""error":{"code":3117,"message":"No.","data":{"unknownOutputReferences":[]}},"id":null"#,
    ])
    func rejection(reply: String) async throws {
        #expect(try await submit(reply) as? OgmiosError == .responseError("Ogmios returned an error: 3117 No."))
    }

    @Test("Any error is a failure, also one of an unexpected form", arguments: [
        #""error":"text","id":null"#, #""error":{"message":"No."},"id":null"#, #""error":{"code":9999,"message":"New."},"id":null"#,
    ])
    func unexpected(reply: String) async throws {
        guard case OgmiosError.responseError? = try await submit(reply) else {
            Issue.record("not reported as a response error")
            return
        }
    }

    @Test("Every submission code has the type of its schema", arguments: [
        (3150, #"{"marginalizedCredentials":["\#(hash28)"]}"#),
        (3152, #"{"knownDelegateRepresentative":{"type":"registered","id":"\#(hash28)","from":"script"}}"#),
        (3153, #"{"unknownDelegateRepresentative":{"type":"registered","id":"\#(hash28)","from":"script"}}"#),
        (3155, #"{"providedDeposit":{"ada":{"lovelace":1}},"expectedDeposit":{"ada":{"lovelace":2}}}"#),
        (3156, #"{"conflictingMembers":[{"id":"\#(hash28)","from":"script"}]}"#),
        (3157, #"{"alreadyRetiredMembers":[{"id":"\#(hash28)","from":"script"}]}"#),
        (3158, #"{"providedWithdrawal":{"ada":{"lovelace":1}},"computedWithdrawal":{"ada":{"lovelace":2}}}"#),
        (3159, #"{"invalidOrMissingPreviousProposals":[{"metadata":{"url":"https://a.example","hash":"\#(hash32)"},"type":"noConfidence"}]}"#),
        (3160, #"{"invalidVotes":[{"proposal":\#(proposal),"voter":\#(voter)}]}"#),
        (3162, #"{"proposedVersion":{"major":12,"minor":0},"currentVersion":{"major":10,"minor":0}}"#),
        (3163, #"{"providedHash":null,"expectedHash":"\#(hash28)"}"#),
        (3137, #"{"unauthorizedVotes":[{"proposal":\#(proposal),"voter":\#(voter)}]}"#),
        (3138, #"{"unknownProposals":[\#(proposal)]}"#),
        (3167, #"{"unknownVoters":[\#(voter)]}"#),
    ])
    func submissionCodes(code: Int, data: String) throws {
        let type = try #require(SubmitTransaction.failureType(code))
        let failure = try type.fromJSONData(Data(#"{"code":\#(code),"message":"No.","data":\#(data)}"#.utf8))
        #expect(failure.code == code)
    }

    @Test(arguments: [3148, 3149])
    func submissionCodesWithoutData(code: Int) throws {
        let type = try #require(SubmitTransaction.failureType(code))
        #expect(try type.fromJSONData(Data(#"{"code":\#(code),"message":"No."}"#.utf8)).code == code)
    }
}

private let hash28 = String(repeating: "ab", count: 28)
private let hash32 = String(repeating: "cd", count: 32)
private let proposal = #"{"transaction":{"id":"\#(hash32)"},"index":0}"#
private let voter = #"{"role":"delegateRepresentative","id":"\#(hash28)","from":"verificationKey"}"#

@Suite("Mempool helpers", .timeLimit(.minutes(1)))
struct MempoolHelperTests {
    /// A mempool of `count` transactions. Answers are given one after another.
    private func mempool(_ count: Int, says: Int? = nil) -> ScriptedConnection {
        let next = Mutex(0)
        return ScriptedConnection { method in
            switch method {
            case "acquireMempool":
                next.withLock { $0 = 0 }
                return acquired
            case "sizeOfMempool": return size(says ?? count)
            case "releaseMempool": return released
            default:
                await Task.yield()
                let index = next.withLock { $0 += 1; return $0 }
                return index > count ? #""result":{"transaction":null}"# : transaction(index)
            }
        }
    }

    @Test("Two lists asked for at once are both complete")
    func exclusive() async throws {
        let connection = mempool(20)
        let client = try await OgmiosClient(webSocketConnection: connection)
        try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0..<5 {
                group.addTask { try await client.mempoolMonitor.getMempoolTransactions().count }
            }
            for try await count in group { #expect(count == 20) }
        }
        #expect(connection.count("acquireMempool") == 5)
        #expect(connection.count("releaseMempool") == 5)
    }

    @Test("A server that lists more than it has is stopped, and the mempool released")
    func endless() async throws {
        let connection = mempool(.max, says: 3)
        let client = try await OgmiosClient(webSocketConnection: connection)
        await #expect(throws: OgmiosError.self) { _ = try await client.mempoolMonitor.getMempoolTransactions() }
        #expect(connection.count("nextTransaction") == 4)
        #expect(await eventually { connection.count("releaseMempool") == 1 })
    }

    @Test("A transaction listed twice is an error")
    func repeated() async throws {
        let client = try await OgmiosClient(webSocketConnection: ScriptedConnection { method in
            switch method {
            case "acquireMempool": acquired
            case "sizeOfMempool": size(10)
            case "releaseMempool": released
            default: transaction(1)
            }
        })
        await #expect(throws: OgmiosError.self) { _ = try await client.mempoolMonitor.getMempoolTransactions() }
    }

    @Test("Waiting for an empty mempool releases it")
    func empty() async throws {
        let connection = mempool(0)
        let client = try await OgmiosClient(webSocketConnection: connection)
        try await client.mempoolMonitor.waitForEmptyMempool(timeoutSeconds: 10)
        #expect(connection.count("releaseMempool") == 1)
    }

    @Test("The time limit covers a request the server never answers", arguments: ["acquireMempool", "nextTransaction"])
    func deadline(silent: String) async throws {
        let client = try await OgmiosClient(webSocketConnection: ScriptedConnection { method in
            if method == silent { try await Task.sleep(for: .seconds(3600)) }
            return method == "releaseMempool" ? released : acquired
        })
        let start = ContinuousClock.now
        do {
            try await client.mempoolMonitor.waitForEmptyMempool(timeoutSeconds: 0.2)
            Issue.record("no error")
        } catch OgmiosError.timeoutError {}
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test("A limit that is no ordinary number does not crash", arguments: [Double.infinity, 1e300, .nan, -1])
    func oddLimits(limit: Double) async throws {
        let client = try await OgmiosClient(webSocketConnection: mempool(0))
        try? await client.mempoolMonitor.waitForEmptyMempool(timeoutSeconds: limit)
    }
}
