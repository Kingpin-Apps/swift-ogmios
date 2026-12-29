import Foundation

/// Reads and edits JSON as text, for the two things a JSON decoder cannot do here:
/// change one member of a message without touching the numbers in the rest of it, and
/// carry a value that is nested deeper than a decoder accepts.
enum JSONText {
    private static let quote = UInt8(ascii: "\"")
    private static let escape = UInt8(ascii: "\\")

    // MARK: - Scanning

    /// The index after the string that starts at `start`, or `nil` when it does not end.
    private static func endOfString(_ bytes: [UInt8], from start: Int) -> Int? {
        var index = start + 1
        while index < bytes.count {
            if bytes[index] == escape { index += 2; continue }
            if bytes[index] == quote { return index + 1 }
            index += 1
        }
        return nil
    }

    private static func skipSpace(_ bytes: [UInt8], from start: Int) -> Int {
        var index = start
        while index < bytes.count, bytes[index] <= 0x20 { index += 1 }
        return index
    }

    /// The index after the value that starts at `start`, or `nil` when it does not end.
    /// Uses no recursion, so the nesting of the value does not matter.
    private static func endOfValue(_ bytes: [UInt8], from start: Int) -> Int? {
        guard start < bytes.count else { return nil }
        switch bytes[start] {
        case quote:
            return endOfString(bytes, from: start)
        case UInt8(ascii: "{"), UInt8(ascii: "["):
            var depth = 0
            var index = start
            while index < bytes.count {
                switch bytes[index] {
                case quote:
                    guard let end = endOfString(bytes, from: index) else { return nil }
                    index = end
                    continue
                case UInt8(ascii: "{"), UInt8(ascii: "["):
                    depth += 1
                case UInt8(ascii: "}"), UInt8(ascii: "]"):
                    depth -= 1
                    if depth == 0 { return index + 1 }
                default:
                    break
                }
                index += 1
            }
            return nil
        default:
            var index = start
            while index < bytes.count, bytes[index] > 0x20,
                  ![UInt8(ascii: ","), UInt8(ascii: "}"), UInt8(ascii: "]")].contains(bytes[index]) {
                index += 1
            }
            return index > start ? index : nil
        }
    }

    /// The deepest nesting of objects and arrays in `text`.
    static func depth(of text: String) -> Int {
        var depth = 0, deepest = 0, inString = false, escaped = false
        for byte in text.utf8 {
            if inString {
                if escaped { escaped = false } else if byte == escape { escaped = true } else if byte == quote { inString = false }
                continue
            }
            switch byte {
            case quote: inString = true
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                depth += 1
                deepest = max(deepest, depth)
            case UInt8(ascii: "}"), UInt8(ascii: "]"): depth -= 1
            default: break
            }
        }
        return deepest
    }

    // MARK: - Members of the outermost object

    /// The outermost object of a JSON-RPC message, and where the values of its members are.
    struct Message {
        let bytes: [UInt8]
        /// The index after the opening brace.
        private let bodyStart: Int
        private let values: [String: Range<Int>]

        /// `nil` when `bytes` do not start with a complete object.
        init?(_ bytes: [UInt8]) {
            var index = skipSpace(bytes, from: 0)
            guard index < bytes.count, bytes[index] == UInt8(ascii: "{") else { return nil }
            index += 1
            bodyStart = index
            var values: [String: Range<Int>] = [:]
            while true {
                index = skipSpace(bytes, from: index)
                guard index < bytes.count else { return nil }
                if bytes[index] == UInt8(ascii: "}") { break }
                if bytes[index] == UInt8(ascii: ",") { index += 1; continue }
                guard bytes[index] == quote, let keyEnd = endOfString(bytes, from: index) else { return nil }
                let key = String(decoding: bytes[(index + 1)..<(keyEnd - 1)], as: UTF8.self)
                index = skipSpace(bytes, from: keyEnd)
                guard index < bytes.count, bytes[index] == UInt8(ascii: ":") else { return nil }
                index = skipSpace(bytes, from: index + 1)
                guard let end = endOfValue(bytes, from: index) else { return nil }
                values[key] = index..<end
                index = end
            }
            self.bytes = bytes
            self.values = values
        }

        /// The text of a member's value.
        func value(_ name: String) -> [UInt8]? {
            values[name].map { Array(bytes[$0]) }
        }

        /// Whether a member is there and is not `null`.
        func has(_ name: String) -> Bool {
            guard let value = value(name) else { return false }
            return !value.elementsEqual("null".utf8)
        }

        /// The message with `id` set to the JSON text `id`. Every other byte is unchanged.
        func replacingID(with id: [UInt8]) -> [UInt8] {
            var result: [UInt8] = []
            result.reserveCapacity(bytes.count + id.count + 8)
            if let range = values["id"] {
                result.append(contentsOf: bytes[..<range.lowerBound])
                result.append(contentsOf: id)
                result.append(contentsOf: bytes[range.upperBound...])
            } else {
                result.append(contentsOf: bytes[..<bodyStart])
                result.append(contentsOf: "\"id\":".utf8)
                result.append(contentsOf: id)
                if !values.isEmpty { result.append(UInt8(ascii: ",")) }
                result.append(contentsOf: bytes[bodyStart...])
            }
            return result
        }
    }

    // MARK: - Free-form values

    /// The key of the object that stands in for a free-form value.
    static let markerKey = "swift-ogmios.json-text"

    /// `data` with the value of every `"json"` member replaced by an object that holds the
    /// value's own text.
    ///
    /// Ogmios uses `json` for transaction metadata and native scripts. Anybody can put
    /// either on chain, nested as deeply as they like, and a JSON decoder refuses a whole
    /// block or UTxO answer that is nested deeper than it allows. As text, the value cannot
    /// stop the rest of the answer from being read, and its integers stay exact.
    static func markingFreeFormValues(in data: Data) -> Data {
        guard data.range(of: Data("\"json\"".utf8)) != nil else { return data }
        let bytes = [UInt8](data)
        let key = Array("\"json\"".utf8)
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count + 256)
        var index = 0
        while index < bytes.count {
            guard bytes[index] == quote, let end = endOfString(bytes, from: index) else {
                output.append(bytes[index])
                index += 1
                continue
            }
            output.append(contentsOf: bytes[index..<end])
            let isKey = bytes[index..<end].elementsEqual(key)
            index = end
            guard isKey else { continue }
            let colon = skipSpace(bytes, from: end)
            guard colon < bytes.count, bytes[colon] == UInt8(ascii: ":") else { continue }
            let start = skipSpace(bytes, from: colon + 1)
            guard let close = endOfValue(bytes, from: start) else { continue }
            output.append(contentsOf: ":{\"\(markerKey)\":\"".utf8)
            for byte in bytes[start..<close] {
                switch byte {
                case quote, escape:
                    output.append(escape)
                    output.append(byte)
                case 0..<0x20:
                    // White space between tokens. JSON does not allow it inside a string.
                    output.append(0x20)
                default:
                    output.append(byte)
                }
            }
            output.append(contentsOf: "\"}".utf8)
            index = close
        }
        return Data(output)
    }

    /// Decodes a free-form value as its JSON text.
    static func decode(from decoder: any Decoder) throws -> String {
        if let container = try? decoder.container(keyedBy: Marker.self),
           let text = try? container.decode(String.self, forKey: .text) {
            return text
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(JSONValue(from: decoder)), as: UTF8.self)
    }

    /// The deepest text that is written back as JSON.
    private static let maximumEncodedDepth = 128

    /// Encodes the JSON text `text` as the value it describes.
    /// Text that is not JSON, or that is nested too deeply, is written as a string.
    static func encode(_ text: String, to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        if depth(of: text) <= maximumEncodedDepth,
           let value = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) {
            try container.encode(value)
        } else {
            try container.encode(text)
        }
    }

    private enum Marker: String, CodingKey {
        case text = "swift-ogmios.json-text"
    }
}

/// Any JSON value. Integers are kept exactly up to 38 digits.
private enum JSONValue: Codable {
    case null
    case bool(Bool)
    case integer(Int64)
    case number(Decimal)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int64.self) {
            self = .integer(value)
        } else if let value = try? container.decode(Decimal.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .integer(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}
