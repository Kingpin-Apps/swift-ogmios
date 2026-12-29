import Foundation

/// Builds the URL of an Ogmios server from its parts.
enum Endpoint {
    /// - Throws: `OgmiosError.invalidFormat` when a part would change the meaning of the
    ///   others, or cannot be part of a URL.
    static func url(scheme: String, host: String, port: Int, path: String) throws -> URL {
        guard (1...65535).contains(port) else {
            throw OgmiosError.invalidFormat("The port is not between 1 and 65535: \(port)")
        }
        let path = path.drop { $0 == "/" }
        guard !path.contains("#"),
              let url = URL(
                string: "\(scheme)://\(try authority(host)):\(port)/\(path)", encodingInvalidCharacters: false),
              url.scheme == scheme, url.port == port, url.user == nil, url.host?.isEmpty == false
        else {
            throw OgmiosError.invalidFormat("Not a valid server address: host \"\(host)\", path \"\(path)\"")
        }
        return url
    }

    /// The URL of the server's health, which it serves over HTTP next to its WebSocket.
    static func health(of url: URL) throws -> URL {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: true)
        switch parts?.scheme {
        case "ws": parts?.scheme = "http"
        case "wss": parts?.scheme = "https"
        default: break
        }
        guard let url = parts?.url else {
            throw OgmiosError.invalidFormat("Not a valid server address: \(url)")
        }
        return url.appending(path: "health")
    }

    private static func authority(_ host: String) throws -> String {
        let invalid = OgmiosError.invalidFormat("Not a valid host: \"\(host)\"")
        if host.contains(":") {
            // An IPv6 address, with or without its brackets.
            var address = Substring(host)
            if host.hasPrefix("["), host.hasSuffix("]") { address = address.dropFirst().dropLast() }
            let parts = address.split(separator: "%", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts[0].allSatisfy({ $0.isASCII && ($0.isHexDigit || $0 == ":" || $0 == ".") }) else {
                throw invalid
            }
            guard parts.count == 2 else { return "[\(address)]" }
            let zone = parts[1]
            guard !zone.isEmpty,
                  zone.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-._~".contains($0)) })
            else { throw invalid }
            return "[\(parts[0])%25\(zone)]"
        }
        guard !host.isEmpty,
              !host.unicodeScalars.contains(where: {
                  $0.value <= 0x20 || $0.value == 0x7f || $0.properties.isWhitespace
                      || "/?#@\\%[]<>\"^`{|}".unicodeScalars.contains($0)
              })
        else { throw invalid }
        return host
    }
}
