import Foundation

/// A JSON value as the push protocol writes and reads it. Integers and reals stay apart (SQLite's storage class
/// decides which one a column value is), and objects keep their member order: a natural key is fingerprinted in
/// registry order, while every wire line is written with sorted members (`PushJSON.canonical`).
public enum PushValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([PushValue])
    case object(PushFields)

    public var stringValue: String? { if case .string(let s) = self { return s }; return nil }

    /// An integer, also from a real with no fraction (`2.0`), as protocol 1.0's Android reader accepted it.
    public var integerValue: Int64? {
        switch self {
        case .int(let i): return i
        case .double(let d):
            guard d.isFinite, d.rounded() == d, abs(d) < 9.2e18 else { return nil }
            return Int64(d)
        default: return nil
        }
    }

    public var objectValue: PushFields? { if case .object(let o) = self { return o }; return nil }
    public var arrayValue: [PushValue]? { if case .array(let a) = self { return a }; return nil }
    public var isNull: Bool { self == .null }
}

extension PushValue: ExpressibleByNilLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral,
                     ExpressibleByFloatLiteral, ExpressibleByStringLiteral {
    public init(nilLiteral: ()) { self = .null }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int64) { self = .int(value) }
    public init(floatLiteral value: Double) { self = .double(value) }
    public init(stringLiteral value: String) { self = .string(value) }
}

/// JSON object members in a fixed order. Duplicate names are refused when parsing and never built here.
public struct PushFields: Equatable, Sendable, ExpressibleByDictionaryLiteral {
    public private(set) var entries: [(name: String, value: PushValue)]

    public init(_ entries: [(name: String, value: PushValue)] = []) { self.entries = entries }
    public init(dictionaryLiteral elements: (String, PushValue)...) {
        entries = elements.map { (name: $0.0, value: $0.1) }
    }

    public var names: [String] { entries.map(\.name) }
    public var isEmpty: Bool { entries.isEmpty }
    public var count: Int { entries.count }

    public subscript(name: String) -> PushValue? {
        entries.first { $0.name == name }?.value
    }

    public mutating func append(_ name: String, _ value: PushValue) { entries.append((name, value)) }

    public static func == (lhs: PushFields, rhs: PushFields) -> Bool {
        lhs.entries.count == rhs.entries.count
            && zip(lhs.entries, rhs.entries).allSatisfy { $0.name == $1.name && $0.value == $1.value }
    }
}

/// Why local data could not be encoded, or why a document from the receiver was refused. Never carries
/// receiver text or health data: only a fixed description.
public struct PushProtocolError: Error, Equatable, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

public enum PushJSON {
    /// Every object's members sorted by name (UTF-16 code-unit order, as protocol 1.0's Kotlin encoder sorted
    /// them), no whitespace. Throws on a non-finite number, which JSON cannot carry.
    public static func canonical(_ value: PushValue) throws -> String {
        var out = ""
        try write(value, sorted: true, into: &out)
        return out
    }

    /// Members in the order given, at every level: the natural-key text the cursor fingerprint hashes.
    public static func ordered(_ fields: PushFields) throws -> String {
        var out = ""
        try write(.object(fields), sorted: false, into: &out)
        return out
    }

    private static func write(_ value: PushValue, sorted: Bool, into out: inout String) throws {
        switch value {
        case .null: out += "null"
        case .bool(let b): out += b ? "true" : "false"
        case .int(let i): out += String(i)
        case .double(let d): out += try formatDouble(d)
        case .string(let s): quote(s, into: &out)
        case .array(let items):
            out += "["
            for (i, item) in items.enumerated() {
                if i > 0 { out += "," }
                try write(item, sorted: sorted, into: &out)
            }
            out += "]"
        case .object(let fields):
            var entries = fields.entries
            if sorted { entries.sort { $0.name.utf16.lexicographicallyPrecedes($1.name.utf16) } }
            out += "{"
            for (i, entry) in entries.enumerated() {
                if i > 0 { out += "," }
                quote(entry.name, into: &out)
                out += ":"
                try write(entry.value, sorted: sorted, into: &out)
            }
            out += "}"
        }
    }

    private static func quote(_ s: String, into out: inout String) {
        out += "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    let hex = String(scalar.value, radix: 16)
                    out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
    }

    /// A real number as Java's `Double.toString` writes it, which protocol 1.0's Android sender used: the
    /// shortest digits that round-trip, plain between 10^-3 and 10^7 (always with a fractional digit, `80.0`),
    /// otherwise `d.dddE±n` (`1.0E10`, `1.0E-5`).
    public static func formatDouble(_ d: Double) throws -> String {
        guard d.isFinite else { throw PushProtocolError("non-finite number is not valid JSON") }
        if d == 0 { return d.sign == .minus ? "-0.0" : "0.0" }
        let negative = d < 0
        // Swift's description is the shortest round-trip form; read its digits and decimal exponent.
        let text = "\(abs(d))"
        var mantissa = Substring(text)
        var exponent = 0
        if let e = text.firstIndex(where: { $0 == "e" || $0 == "E" }) {
            mantissa = text[..<e]
            exponent = Int(text[text.index(after: e)...]) ?? 0
        }
        var digits = ""
        var pointPosition = 0
        if let dot = mantissa.firstIndex(of: ".") {
            digits = String(mantissa[..<dot]) + String(mantissa[mantissa.index(after: dot)...])
            pointPosition = mantissa.distance(from: mantissa.startIndex, to: dot)
        } else {
            digits = String(mantissa)
            pointPosition = digits.count
        }
        // Strip leading zeros (moving the point), then trailing zeros.
        while digits.count > 1, digits.first == "0" { digits.removeFirst(); pointPosition -= 1 }
        while digits.count > 1, digits.last == "0" { digits.removeLast() }
        // Value = 0.digits × 10^(pointPosition + exponent); scientific exponent = that − 1.
        let decimalExponent = pointPosition + exponent   // position of the point after the first digit run
        let sci = decimalExponent - 1
        var result: String
        if abs(d) >= 1e-3 && abs(d) < 1e7 {
            if decimalExponent <= 0 {
                result = "0." + String(repeating: "0", count: -decimalExponent) + digits
            } else if decimalExponent >= digits.count {
                result = digits + String(repeating: "0", count: decimalExponent - digits.count) + ".0"
            } else {
                let i = digits.index(digits.startIndex, offsetBy: decimalExponent)
                result = String(digits[..<i]) + "." + String(digits[i...])
            }
        } else {
            let first = digits.prefix(1)
            let rest = digits.dropFirst()
            result = first + "." + (rest.isEmpty ? "0" : rest) + "E" + String(sci)
        }
        return negative ? "-" + result : result
    }

    // MARK: - Reading

    /// Parses one JSON document strictly: no trailing material, no duplicate member names, UTF-8 only.
    public static func parse(_ data: Data) throws -> PushValue {
        var parser = Parser(bytes: Array(data))
        parser.skipWhitespace()
        let value = try parser.value(depth: 0)
        parser.skipWhitespace()
        guard parser.atEnd else { throw PushProtocolError("trailing material after JSON document") }
        return value
    }

    private struct Parser {
        let bytes: [UInt8]
        var i = 0
        var atEnd: Bool { i >= bytes.count }

        init(bytes: [UInt8]) { self.bytes = bytes }

        mutating func skipWhitespace() {
            while i < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[i]) { i += 1 }
        }

        mutating func value(depth: Int) throws -> PushValue {
            guard depth < 32 else { throw PushProtocolError("JSON nested too deeply") }
            guard i < bytes.count else { throw PushProtocolError("unexpected end of JSON") }
            switch bytes[i] {
            case UInt8(ascii: "{"): return try object(depth: depth)
            case UInt8(ascii: "["): return try array(depth: depth)
            case UInt8(ascii: "\""): return .string(try string())
            case UInt8(ascii: "t"): try literal("true"); return .bool(true)
            case UInt8(ascii: "f"): try literal("false"); return .bool(false)
            case UInt8(ascii: "n"): try literal("null"); return .null
            default: return try number()
            }
        }

        mutating func literal(_ word: String) throws {
            let w = Array(word.utf8)
            guard i + w.count <= bytes.count, Array(bytes[i..<(i + w.count)]) == w else {
                throw PushProtocolError("invalid JSON literal")
            }
            i += w.count
        }

        mutating func object(depth: Int) throws -> PushValue {
            i += 1
            var fields = PushFields()
            var seen = Set<String>()
            skipWhitespace()
            if i < bytes.count, bytes[i] == UInt8(ascii: "}") { i += 1; return .object(fields) }
            while true {
                skipWhitespace()
                guard i < bytes.count, bytes[i] == UInt8(ascii: "\"") else { throw PushProtocolError("expected member name") }
                let name = try string()
                guard seen.insert(name).inserted else { throw PushProtocolError("duplicate JSON member") }
                skipWhitespace()
                guard i < bytes.count, bytes[i] == UInt8(ascii: ":") else { throw PushProtocolError("expected ':'") }
                i += 1
                skipWhitespace()
                fields.append(name, try value(depth: depth + 1))
                skipWhitespace()
                guard i < bytes.count else { throw PushProtocolError("unexpected end of JSON") }
                if bytes[i] == UInt8(ascii: ",") { i += 1; continue }
                if bytes[i] == UInt8(ascii: "}") { i += 1; return .object(fields) }
                throw PushProtocolError("expected ',' or '}'")
            }
        }

        mutating func array(depth: Int) throws -> PushValue {
            i += 1
            var items: [PushValue] = []
            skipWhitespace()
            if i < bytes.count, bytes[i] == UInt8(ascii: "]") { i += 1; return .array(items) }
            while true {
                skipWhitespace()
                items.append(try value(depth: depth + 1))
                skipWhitespace()
                guard i < bytes.count else { throw PushProtocolError("unexpected end of JSON") }
                if bytes[i] == UInt8(ascii: ",") { i += 1; continue }
                if bytes[i] == UInt8(ascii: "]") { i += 1; return .array(items) }
                throw PushProtocolError("expected ',' or ']'")
            }
        }

        mutating func string() throws -> String {
            i += 1
            var out: [UInt8] = []
            while i < bytes.count {
                let b = bytes[i]
                if b == UInt8(ascii: "\"") {
                    i += 1
                    guard let s = String(bytes: out, encoding: .utf8) else { throw PushProtocolError("JSON string is not UTF-8") }
                    return s
                }
                if b < 0x20 { throw PushProtocolError("control character in JSON string") }
                if b == UInt8(ascii: "\\") {
                    i += 1
                    guard i < bytes.count else { break }
                    let e = bytes[i]
                    i += 1
                    switch e {
                    case UInt8(ascii: "\""): out.append(0x22)
                    case UInt8(ascii: "\\"): out.append(0x5C)
                    case UInt8(ascii: "/"): out.append(0x2F)
                    case UInt8(ascii: "b"): out.append(0x08)
                    case UInt8(ascii: "f"): out.append(0x0C)
                    case UInt8(ascii: "n"): out.append(0x0A)
                    case UInt8(ascii: "r"): out.append(0x0D)
                    case UInt8(ascii: "t"): out.append(0x09)
                    case UInt8(ascii: "u"):
                        var code = try hex4()
                        if (0xD800...0xDBFF).contains(code) {
                            guard i + 1 < bytes.count, bytes[i] == UInt8(ascii: "\\"), bytes[i + 1] == UInt8(ascii: "u") else {
                                throw PushProtocolError("unpaired surrogate in JSON string")
                            }
                            i += 2
                            let low = try hex4()
                            guard (0xDC00...0xDFFF).contains(low) else { throw PushProtocolError("unpaired surrogate in JSON string") }
                            code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
                        } else if (0xDC00...0xDFFF).contains(code) {
                            throw PushProtocolError("unpaired surrogate in JSON string")
                        }
                        guard let scalar = Unicode.Scalar(code) else { throw PushProtocolError("invalid JSON escape") }
                        out.append(contentsOf: Array(String(Character(scalar)).utf8))
                    default: throw PushProtocolError("invalid JSON escape")
                    }
                    continue
                }
                out.append(b)
                i += 1
            }
            throw PushProtocolError("unterminated JSON string")
        }

        mutating func hex4() throws -> UInt32 {
            guard i + 4 <= bytes.count, let s = String(bytes: bytes[i..<(i + 4)], encoding: .ascii),
                  let v = UInt32(s, radix: 16) else { throw PushProtocolError("invalid JSON escape") }
            i += 4
            return v
        }

        mutating func number() throws -> PushValue {
            let start = i
            if i < bytes.count, bytes[i] == UInt8(ascii: "-") { i += 1 }
            var integral = true
            func digits() -> Int {
                let s = i
                while i < bytes.count, (0x30...0x39).contains(bytes[i]) { i += 1 }
                return i - s
            }
            guard digits() > 0 else { throw PushProtocolError("invalid JSON value") }
            if i < bytes.count, bytes[i] == UInt8(ascii: ".") {
                integral = false; i += 1
                guard digits() > 0 else { throw PushProtocolError("invalid JSON number") }
            }
            if i < bytes.count, bytes[i] == UInt8(ascii: "e") || bytes[i] == UInt8(ascii: "E") {
                integral = false; i += 1
                if i < bytes.count, bytes[i] == UInt8(ascii: "+") || bytes[i] == UInt8(ascii: "-") { i += 1 }
                guard digits() > 0 else { throw PushProtocolError("invalid JSON number") }
            }
            let text = String(decoding: bytes[start..<i], as: UTF8.self)
            if integral, let v = Int64(text) { return .int(v) }
            guard let d = Double(text), d.isFinite else { throw PushProtocolError("invalid JSON number") }
            return .double(d)
        }
    }
}
