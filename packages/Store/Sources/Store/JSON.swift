import Foundation

/// A JSON value. Numbers are doubles, as in JavaScript, so the server reads the same value.
public enum JSON: Hashable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([String: JSON])

    /// Reads JSON text. `JSONSerialization` won't do: it changes the last digit of some numbers and
    /// drops a key that is there twice.
    public init(parsing data: Data) throws {
        var parser = JSONParser(bytes: Array(data))
        self = try parser.parse()
    }

    init(parsing text: String) throws {
        try self.init(parsing: Data(text.utf8))
    }

    /// The one way to write this value, the same as `JSON.stringify` in JavaScript with its keys
    /// sorted (RFC 8785). Equal text means equal content.
    public var text: String {
        var out = ""
        write(to: &out)
        return out
    }

    private func write(to out: inout String) {
        switch self {
        case .null: out += "null"
        case .bool(let value): out += value ? "true" : "false"
        case .number(let value): out += Self.text(of: value)
        case .string(let value): Self.write(value, to: &out)
        case .array(let values):
            out += "["
            for (index, value) in values.enumerated() {
                if index > 0 { out += "," }
                value.write(to: &out)
            }
            out += "]"
        case .object(let values):
            out += "{"
            let sorted = values.sorted { $0.key.utf16.lexicographicallyPrecedes($1.key.utf16) }
            for (index, (key, value)) in sorted.enumerated() {
                if index > 0 { out += "," }
                Self.write(key, to: &out)
                out += ":"
                value.write(to: &out)
            }
            out += "}"
        }
    }

    private static func write(_ string: String, to out: inout String) {
        out += "\""
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{8}": out += "\\b"
            case "\u{C}": out += "\\f"
            case ..<" ":
                let hex = String(scalar.value, radix: 16)
                out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
            default: out.unicodeScalars.append(scalar)
            }
        }
        out += "\""
    }

    /// Swift and JavaScript pick the same shortest digits but place the point differently.
    private static func text(of value: Double) -> String {
        precondition(value.isFinite, "JSON has no infinity and no NaN")
        if value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
        let parts = abs(value).description.split(separator: "e")
        let mantissa = parts[0].split(separator: ".")
        var digits = mantissa.joined()
        var point = mantissa[0].count + (parts.count > 1 ? Int(parts[1])! : 0)
        while digits.hasPrefix("0") {
            digits.removeFirst()
            point -= 1
        }
        while digits.hasSuffix("0") { digits.removeLast() }
        let sign = value < 0 ? "-" : ""
        let count = digits.count
        switch point {
        case count...21 where count <= 21:
            return sign + digits + String(repeating: "0", count: point - count)
        case 1...21:
            return sign + digits.prefix(point) + "." + digits.dropFirst(point)
        case -5...0:
            return sign + "0." + String(repeating: "0", count: -point) + digits
        default:
            let exponent = point - 1
            let rest = count > 1 ? "." + digits.dropFirst() : ""
            return sign + digits.prefix(1) + rest + "e" + (exponent < 0 ? "-" : "+") + String(abs(exponent))
        }
    }
}

private struct JSONParser {
    let bytes: [UInt8]
    private var at = 0

    init(bytes: [UInt8]) { self.bytes = bytes }

    private let failure = StoreError.damaged("not valid JSON")
    private var next: UInt8? { at < bytes.count ? bytes[at] : nil }

    mutating func parse() throws -> JSON {
        let value = try value(depth: 0)
        skipSpace()
        guard next == nil else { throw failure }
        return value
    }

    private mutating func skipSpace() {
        while let byte = next, byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 { at += 1 }
    }

    /// Skips space, and then `character` if it is there.
    private mutating func take(_ character: Unicode.Scalar) -> Bool {
        skipSpace()
        guard next == UInt8(ascii: character) else { return false }
        at += 1
        return true
    }

    private mutating func value(depth: Int) throws -> JSON {
        guard depth < 200 else { throw failure }
        if take("{") {
            var object: [String: JSON] = [:]
            if take("}") { return .object(object) }
            repeat {
                guard take("\"") else { throw failure }
                let key = try string()
                guard take(":"), object.updateValue(try value(depth: depth + 1), forKey: key) == nil else {
                    throw failure
                }
            } while take(",")
            guard take("}") else { throw failure }
            return .object(object)
        }
        if take("[") {
            var array: [JSON] = []
            if take("]") { return .array(array) }
            repeat { array.append(try value(depth: depth + 1)) } while take(",")
            guard take("]") else { throw failure }
            return .array(array)
        }
        if take("\"") { return .string(try string()) }
        for (word, value) in [("null", JSON.null), ("true", .bool(true)), ("false", .bool(false))]
        where bytes[at...].starts(with: word.utf8) {
            at += word.utf8.count
            return value
        }
        return .number(try number())
    }

    private mutating func number() throws -> Double {
        let start = at
        while let byte = next, "+-.0123456789eE".utf8.contains(byte) { at += 1 }
        let text = String(decoding: bytes[start..<at], as: UTF8.self)
        guard text.wholeMatch(of: /-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/) != nil,
            let number = Double(text), number.isFinite
        else { throw failure }
        // Past this a double can't hold every whole number, so it could change silently.
        let isWhole = !text.contains { ".eE".contains($0) }
        guard !isWhole || abs(number) <= 9_007_199_254_740_991 else { throw failure }
        return number
    }

    /// The rest of a string whose opening quote has been read.
    private mutating func string() throws -> String {
        var text: [UInt8] = []
        while true {
            guard let byte = next, byte >= 0x20 else { throw failure }
            at += 1
            if byte == UInt8(ascii: "\"") { break }
            guard byte == UInt8(ascii: "\\") else {
                text.append(byte)
                continue
            }
            guard let escape = next else { throw failure }
            at += 1
            switch Unicode.Scalar(escape) {
            case "\"", "\\", "/": text.append(escape)
            case "b": text.append(0x08)
            case "f": text.append(0x0C)
            case "n": text.append(0x0A)
            case "r": text.append(0x0D)
            case "t": text.append(0x09)
            case "u":
                var units = [try codeUnit()]
                if UTF16.isLeadSurrogate(units[0]) {
                    guard bytes[at...].starts(with: "\\u".utf8) else { throw failure }
                    at += 2
                    units.append(try codeUnit())
                }
                guard let character = String(validating: units, as: UTF16.self) else { throw failure }
                text += character.utf8
            default: throw failure
            }
        }
        guard let string = String(validating: text, as: UTF8.self) else { throw failure }
        return string
    }

    private mutating func codeUnit() throws -> UInt16 {
        guard at + 4 <= bytes.count,
            bytes[at..<at + 4].allSatisfy({ Unicode.Scalar($0).properties.isASCIIHexDigit }),
            let unit = UInt16(String(decoding: bytes[at..<at + 4], as: UTF8.self), radix: 16)
        else { throw failure }
        at += 4
        return unit
    }
}
