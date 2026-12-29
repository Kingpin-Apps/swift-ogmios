import Logging
import Foundation

enum LogLevel {
    case debug
    case info
    case warning
    case error
}

protocol Loggable: Sendable {
    nonisolated var logger: Logger { get }
}

extension Loggable {

    nonisolated func logResponse(response: any JSONRPCResponse, logLevel: LogLevel = .debug) {
        // Writing a whole block or UTxO set as JSON costs too much to do for nobody.
        if case .debug = logLevel, logger.logLevel > .debug { return }
        let responseType = type(of: response)
        let responseString = (try? response.toJSONString()) ?? String(describing: response)

        switch logLevel {
            case .debug:
                logger.debug("Response Type: \(responseType), \nResponse: \(responseString)")
            case .info:
                logger.info("Response Type: \(responseType), \nResponse: \(responseString)")
            case .warning:
                logger.warning("Response Type: \(responseType), \nResponse: \(responseString)")
            case .error:
                logger.error("Response Type: \(responseType), \nResponse: \(responseString)")
        }
    }
}
