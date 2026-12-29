import Foundation
import Logging

extension OgmiosClient {
    /// Reads the reply to a `method` request.
    ///
    /// An error reply always throws `OgmiosError.responseError` with the server's code and
    /// message. What the error says beyond that is logged when `failure` names a type for
    /// its code and the type fits; when it does not fit, the rejection is still reported.
    ///
    /// - Parameter failure: The type of the reply's `error` member for an error code.
    nonisolated func decodeReply<Response: JSONRPCResponse>(
        _: Response.Type,
        to method: String,
        from data: Data,
        failure: (Int) -> (any JSONRPCError.Type)? = { _ in nil }
    ) throws -> Response {
        guard let reply = try JSONSerialization.jsonObject(
            with: JSONText.markingFreeFormValues(in: data)) as? [String: Any]
        else {
            throw OgmiosError.invalidResponse("Response is not a valid JSON object")
        }

        let replyMethod = reply["method"] as? String
        let hasError = reply["error"].map { !($0 is NSNull) } ?? false
        // Ogmios leaves the method out of the error for a request it does not understand.
        guard replyMethod == method || (hasError && reply["method"] == nil) else {
            throw OgmiosError.invalidMethodError(
                "Incorrect method for \(method) response: \(replyMethod ?? "nil")")
        }

        if hasError {
            let error = reply["error"] as? [String: Any]
            let code = error?["code"].map { "\($0)" } ?? "without a code"
            let message = error?["message"] as? String ?? "no message"
            if let type = (error?["code"] as? Int).flatMap(failure),
               let error, let errorData = try? JSONSerialization.data(withJSONObject: error),
               let detail = try? type.fromJSONData(errorData) {
                logger.error("\(method) failed: \(detail)")
            } else {
                logger.error("\(method) failed: \(code) \(message)")
            }
            throw OgmiosError.responseError("Ogmios returned an error: \(code) \(message)")
        }

        let response = try Response.fromJSONData(data)
        logResponse(response: response)
        return response
    }
}
