import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
import Synchronization
#endif

public protocol HTTPConnectable: Connectable, Sendable {
    func get(url: URL) async throws -> Data
}

/// HTTP requests to one Ogmios server.
///
/// Redirects are followed only on the server the request was made to. A redirect to another
/// scheme, host or port is reported as `OgmiosError.connectionError`: its answer would not be
/// that of the configured server.
public final class HTTPConnection: HTTPConnectable {
    private let url: URL
    #if canImport(FoundationNetworking)
    private let requests: DelegatedRequests
    #else
    private let session: URLSession
    #endif
    
    /// - Parameter session: Makes the requests. On Linux only its configuration is used,
    ///   because a session there reports redirects to nobody but its own delegate.
    public init(url: URL, session: URLSession) {
        self.url = url
        #if canImport(FoundationNetworking)
        self.requests = DelegatedRequests(configuration: session.configuration)
        #else
        self.session = session
        #endif
    }
    
    /// Ogmios sends its health with status 202 or 500 when it is not in sync or has lost its
    /// node, so a JSON object is returned whatever the status is.
    public func get(url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        return try await send(request) { (try? JSONSerialization.jsonObject(with: $0)) is [String: Any] }
    }
    
    /// Ogmios answers with status 400 when the JSON-RPC reply is an error. That is an answer
    /// to the request and not a failure of the connection, so it is returned like any other.
    public func sendRequest(json: String) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = json.data(using: .utf8)
        return try await send(request) { body in
            guard let reply = JSONText.Message([UInt8](body)) else { return false }
            return reply.has("jsonrpc") && reply.has("error")
        }
    }

    /// - Parameter isAnswer: Whether the body of a reply with a failure status is an answer.
    private func send(_ request: URLRequest, isAnswer: (Data) -> Bool) async throws -> Data {
        #if canImport(FoundationNetworking)
        let (data, response) = try await requests.data(for: request)
        #else
        let (data, response) = try await session.data(for: request, delegate: SameServerRedirects())
        #endif
        guard let httpResponse = response as? HTTPURLResponse else {
            throw OgmiosError.invalidResponse("Invalid HTTP response: \(String(describing: response))")
        }
        let status = httpResponse.statusCode
        guard (200...299).contains(status) || (status >= 400 && isAnswer(data)) else {
            let responseBody = String(data: data, encoding: .utf8) ?? "No response body"
            throw OgmiosError.connectionError("HTTP Error: \(status), Response Body: \(responseBody)")
        }
        return data
    }
}

/// `request` when it goes to the server that `task` was made to.
private func sameServer(_ request: URLRequest, as task: URLSessionTask) -> URLRequest? {
    func server(_ url: URL?) -> [String]? {
        guard let url, let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else { return nil }
        return [scheme, host, "\(url.port ?? (scheme == "https" ? 443 : 80))"]
    }
    return server(request.url) == server(task.originalRequest?.url) ? request : nil
}

#if !canImport(FoundationNetworking)
/// Refuses redirects that leave the server a request was made to.
private final class SameServerRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(sameServer(request, as: task))
    }
}
#else
/// Makes requests through a session whose delegate refuses redirects to other servers.
private final class DelegatedRequests: Sendable {
    private let session: URLSession
    private let collector = ReplyCollector()

    init(configuration: URLSessionConfiguration) {
        session = URLSession(configuration: configuration, delegate: collector, delegateQueue: nil)
    }

    deinit {
        // A session holds on to its delegate until it is invalidated.
        session.finishTasksAndInvalidate()
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let task = session.dataTask(with: request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                collector.expect(task, continuation)
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }
}

/// Collects the reply to each request of a session, and refuses redirects to other servers.
private final class ReplyCollector: NSObject, URLSessionDataDelegate, Sendable {
    private struct Reply {
        let continuation: CheckedContinuation<(Data, URLResponse), any Error>
        var data = Data()
    }

    private let replies = Mutex<[Int: Reply]>([:])

    func expect(_ task: URLSessionTask, _ continuation: CheckedContinuation<(Data, URLResponse), any Error>) {
        replies.withLock { $0[task.taskIdentifier] = Reply(continuation: continuation) }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(sameServer(request, as: task))
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        replies.withLock { $0[dataTask.taskIdentifier]?.data.append(data) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let reply = replies.withLock({ $0.removeValue(forKey: task.taskIdentifier) }) else { return }
        if let error {
            reply.continuation.resume(throwing: error)
        } else if let response = task.response {
            reply.continuation.resume(returning: (reply.data, response))
        } else {
            reply.continuation.resume(throwing: URLError(.badServerResponse))
        }
    }
}
#endif
