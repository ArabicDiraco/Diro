import Foundation

/// A JSON value as DWP/1 allows it: integers only (no fractions), strings, booleans, null, arrays, objects.
public indirect enum WaveJSON: Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case string(String)
    case array([WaveJSON])
    case object([String: WaveJSON])

    public var string: String? { if case .string(let s) = self { return s } else { return nil } }
    public var int: Int64? { if case .int(let n) = self { return n } else { return nil } }
    public var bool: Bool? { if case .bool(let b) = self { return b } else { return nil } }
    public var object: [String: WaveJSON]? { if case .object(let o) = self { return o } else { return nil } }
    public var array: [WaveJSON]? { if case .array(let a) = self { return a } else { return nil } }

    public subscript(key: String) -> WaveJSON? { object?[key] }
}

extension WaveJSON: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral,
    ExpressibleByDictionaryLiteral, ExpressibleByArrayLiteral, ExpressibleByNilLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int64) { self = .int(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(dictionaryLiteral elements: (String, WaveJSON)...) {
        var o: [String: WaveJSON] = [:]
        for (k, v) in elements { o[k] = v }
        self = .object(o)
    }
    public init(arrayLiteral elements: WaveJSON...) { self = .array(elements) }
    public init(nilLiteral: ()) { self = .null }
}

public struct CanonicalJSONError: Error, Equatable, CustomStringConvertible {
    public let code: String
    public var description: String { code }
    static let tooDeep = CanonicalJSONError(code: "too_deep")
    static let badNumber = CanonicalJSONError(code: "bad_number")
    static let badString = CanonicalJSONError(code: "bad_string")
    static let badKey = CanonicalJSONError(code: "bad_key")
    static let badJSON = CanonicalJSONError(code: "bad_json")
    static let notCanonical = CanonicalJSONError(code: "not_canonical")
}

/// Canonical JSON for DWP/1 (docs/wireless-gateway/NETWORK-PROTOCOL.md in Diraco Pay, "Canonical JSON"):
/// - object keys are sorted and limited to `[A-Za-z0-9_.-]` (1–64 characters);
/// - numbers are integers in ±(2^53 − 1);
/// - strings are escaped exactly like JavaScript's `JSON.stringify`: `\" \\ \b \f \n \r \t`, other control
///   characters as `\u00xx` (lower-case hex), everything else as UTF-8 (also `/`, U+007F, U+2028);
/// - no whitespace.
/// A receiver re-encodes what it parsed and refuses the message unless the bytes are identical.
public enum CanonicalJSON {
    public static let maxDepth = 16
    public static let maxSafeInteger: Int64 = 9_007_199_254_740_991

    public static func encode(_ value: WaveJSON) throws -> String {
        var out = [UInt8]()
        try write(value, depth: 0, into: &out)
        return String(decoding: out, as: UTF8.self)
    }

    /// Parses `text` and checks that it is exactly the canonical encoding of the result.
    public static func parseCanonical(_ text: String) throws -> WaveJSON {
        var parser = Parser(bytes: Array(text.utf8))
        let value = try parser.parseDocument()
        let again = try encode(value)
        guard again.utf8.elementsEqual(text.utf8) else { throw CanonicalJSONError.notCanonical }
        return value
    }

    static func isValidKey(_ key: String) -> Bool {
        let bytes = Array(key.utf8)
        guard (1...64).contains(bytes.count) else { return false }
        return bytes.allSatisfy { c in
            (65...90).contains(c) || (97...122).contains(c) || (48...57).contains(c) || c == 95 || c == 46 || c == 45
        }
    }

    private static func write(_ value: WaveJSON, depth: Int, into out: inout [UInt8]) throws {
        if depth > maxDepth { throw CanonicalJSONError.tooDeep }
        switch value {
        case .null:
            out += Array("null".utf8)
        case .bool(let b):
            out += Array((b ? "true" : "false").utf8)
        case .int(let n):
            guard n >= -maxSafeInteger && n <= maxSafeInteger else { throw CanonicalJSONError.badNumber }
            out += Array(String(n).utf8)
        case .string(let s):
            writeString(s, into: &out)
        case .array(let items):
            out.append(UInt8(ascii: "["))
            for (i, item) in items.enumerated() {
                if i > 0 { out.append(UInt8(ascii: ",")) }
                try write(item, depth: depth + 1, into: &out)
            }
            out.append(UInt8(ascii: "]"))
        case .object(let members):
            let keys = members.keys.sorted { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }
            out.append(UInt8(ascii: "{"))
            for (i, key) in keys.enumerated() {
                guard isValidKey(key) else { throw CanonicalJSONError.badKey }
                if i > 0 { out.append(UInt8(ascii: ",")) }
                writeString(key, into: &out)
                out.append(UInt8(ascii: ":"))
                try write(members[key]!, depth: depth + 1, into: &out)
            }
            out.append(UInt8(ascii: "}"))
        }
    }

    private static func writeString(_ s: String, into out: inout [UInt8]) {
        let hex = Array("0123456789abcdef".utf8)
        out.append(UInt8(ascii: "\""))
        for scalar in s.unicodeScalars {
            switch scalar.value {
            case 0x22: out += [0x5C, 0x22]
            case 0x5C: out += [0x5C, 0x5C]
            case 0x08: out += [0x5C, UInt8(ascii: "b")]
            case 0x0C: out += [0x5C, UInt8(ascii: "f")]
            case 0x0A: out += [0x5C, UInt8(ascii: "n")]
            case 0x0D: out += [0x5C, UInt8(ascii: "r")]
            case 0x09: out += [0x5C, UInt8(ascii: "t")]
            case 0..<0x20:
                let v = Int(scalar.value)
                out += [0x5C, UInt8(ascii: "u"), UInt8(ascii: "0"), UInt8(ascii: "0"), hex[v >> 4], hex[v & 15]]
            default:
                out += Array(String(scalar).utf8)
            }
        }
        out.append(UInt8(ascii: "\""))
    }

    /// A strict RFC 8259 parser over UTF-8 bytes. Fractions, exponents and integers beyond ±(2^53 − 1) are refused,
    /// as are duplicate keys and lone surrogates (they could never be canonical).
    private struct Parser {
        let bytes: [UInt8]
        var i = 0

        init(bytes: [UInt8]) { self.bytes = bytes }

        mutating func parseDocument() throws -> WaveJSON {
            skipSpace()
            let value = try parseValue(depth: 0)
            skipSpace()
            guard i == bytes.count else { throw CanonicalJSONError.badJSON }
            return value
        }

        mutating func skipSpace() {
            while i < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[i]) { i += 1 }
        }

        mutating func expect(_ literal: String) throws {
            let lit = Array(literal.utf8)
            guard i + lit.count <= bytes.count, Array(bytes[i..<(i + lit.count)]) == lit else { throw CanonicalJSONError.badJSON }
            i += lit.count
        }

        mutating func parseValue(depth: Int) throws -> WaveJSON {
            guard depth <= CanonicalJSON.maxDepth else { throw CanonicalJSONError.tooDeep }
            guard i < bytes.count else { throw CanonicalJSONError.badJSON }
            switch bytes[i] {
            case UInt8(ascii: "n"): try expect("null"); return .null
            case UInt8(ascii: "t"): try expect("true"); return .bool(true)
            case UInt8(ascii: "f"): try expect("false"); return .bool(false)
            case UInt8(ascii: "\""): return .string(try parseString())
            case UInt8(ascii: "["):
                i += 1
                var items: [WaveJSON] = []
                skipSpace()
                if i < bytes.count, bytes[i] == UInt8(ascii: "]") { i += 1; return .array(items) }
                while true {
                    skipSpace()
                    items.append(try parseValue(depth: depth + 1))
                    skipSpace()
                    guard i < bytes.count else { throw CanonicalJSONError.badJSON }
                    if bytes[i] == UInt8(ascii: ",") { i += 1; continue }
                    if bytes[i] == UInt8(ascii: "]") { i += 1; return .array(items) }
                    throw CanonicalJSONError.badJSON
                }
            case UInt8(ascii: "{"):
                i += 1
                var members: [String: WaveJSON] = [:]
                skipSpace()
                if i < bytes.count, bytes[i] == UInt8(ascii: "}") { i += 1; return .object(members) }
                while true {
                    skipSpace()
                    guard i < bytes.count, bytes[i] == UInt8(ascii: "\"") else { throw CanonicalJSONError.badJSON }
                    let key = try parseString()
                    skipSpace()
                    guard i < bytes.count, bytes[i] == UInt8(ascii: ":") else { throw CanonicalJSONError.badJSON }
                    i += 1
                    skipSpace()
                    let value = try parseValue(depth: depth + 1)
                    guard members[key] == nil else { throw CanonicalJSONError.notCanonical }
                    members[key] = value
                    skipSpace()
                    guard i < bytes.count else { throw CanonicalJSONError.badJSON }
                    if bytes[i] == UInt8(ascii: ",") { i += 1; continue }
                    if bytes[i] == UInt8(ascii: "}") { i += 1; return .object(members) }
                    throw CanonicalJSONError.badJSON
                }
            case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"):
                return .int(try parseNumber())
            default:
                throw CanonicalJSONError.badJSON
            }
        }

        mutating func parseNumber() throws -> Int64 {
            let start = i
            if bytes[i] == UInt8(ascii: "-") { i += 1 }
            guard i < bytes.count, (48...57).contains(bytes[i]) else { throw CanonicalJSONError.badJSON }
            if bytes[i] == 48 {
                i += 1
            } else {
                while i < bytes.count, (48...57).contains(bytes[i]) { i += 1 }
            }
            if i < bytes.count, [UInt8(ascii: "."), UInt8(ascii: "e"), UInt8(ascii: "E")].contains(bytes[i]) {
                throw CanonicalJSONError.badNumber
            }
            let digits = String(decoding: bytes[start..<i], as: UTF8.self)
            guard digits.count <= 20, let n = Int64(digits), n >= -CanonicalJSON.maxSafeInteger, n <= CanonicalJSON.maxSafeInteger else {
                throw CanonicalJSONError.badNumber
            }
            return n
        }

        mutating func parseString() throws -> String {
            i += 1 // opening quote
            var scalars = String.UnicodeScalarView()
            var run = [UInt8]() // raw UTF-8 between escapes
            func flush() {
                if !run.isEmpty { scalars.append(contentsOf: String(decoding: run, as: UTF8.self).unicodeScalars); run.removeAll() }
            }
            while true {
                guard i < bytes.count else { throw CanonicalJSONError.badJSON }
                let c = bytes[i]
                if c == UInt8(ascii: "\"") { i += 1; break }
                if c < 0x20 { throw CanonicalJSONError.badJSON }
                if c != UInt8(ascii: "\\") { run.append(c); i += 1; continue }
                flush()
                i += 1
                guard i < bytes.count else { throw CanonicalJSONError.badJSON }
                let e = bytes[i]
                i += 1
                switch e {
                case UInt8(ascii: "\""): scalars.append("\"")
                case UInt8(ascii: "\\"): scalars.append("\\")
                case UInt8(ascii: "/"): scalars.append("/")
                case UInt8(ascii: "b"): scalars.append(Unicode.Scalar(0x08))
                case UInt8(ascii: "f"): scalars.append(Unicode.Scalar(0x0C))
                case UInt8(ascii: "n"): scalars.append("\n")
                case UInt8(ascii: "r"): scalars.append("\r")
                case UInt8(ascii: "t"): scalars.append("\t")
                case UInt8(ascii: "u"):
                    let unit = try hex4()
                    if (0xD800...0xDBFF).contains(unit) {
                        guard i + 1 < bytes.count, bytes[i] == UInt8(ascii: "\\"), bytes[i + 1] == UInt8(ascii: "u") else {
                            throw CanonicalJSONError.badString
                        }
                        i += 2
                        let low = try hex4()
                        guard (0xDC00...0xDFFF).contains(low) else { throw CanonicalJSONError.badString }
                        let value = 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00)
                        guard let scalar = Unicode.Scalar(value) else { throw CanonicalJSONError.badString }
                        scalars.append(scalar)
                    } else if (0xDC00...0xDFFF).contains(unit) {
                        throw CanonicalJSONError.badString
                    } else {
                        guard let scalar = Unicode.Scalar(unit) else { throw CanonicalJSONError.badString }
                        scalars.append(scalar)
                    }
                default:
                    throw CanonicalJSONError.badJSON
                }
            }
            flush()
            return String(scalars)
        }

        mutating func hex4() throws -> UInt32 {
            guard i + 4 <= bytes.count else { throw CanonicalJSONError.badJSON }
            var v: UInt32 = 0
            for _ in 0..<4 {
                let c = bytes[i]
                let d: UInt32
                switch c {
                case 48...57: d = UInt32(c - 48)
                case 65...70: d = UInt32(c - 55)
                case 97...102: d = UInt32(c - 87)
                default: throw CanonicalJSONError.badJSON
                }
                v = v << 4 | d
                i += 1
            }
            return v
        }
    }
}
