import Foundation

/// Any JSON value, for messages whose shape isn't fixed (MCP arguments, tool schemas, answers).
public enum JSONValue: Codable, Equatable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v):
            if v == v.rounded(), abs(v) < 1e15 { try c.encode(Int64(v)) } else { try c.encode(v) }
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    public subscript(_ key: String) -> JSONValue? { if case .object(let o) = self { return o[key] }; return nil }
    public var string: String? { if case .string(let s) = self { return s }; return nil }
    public var int: Int? { if case .number(let n) = self, abs(n) < 9e15 { return Int(n) }; return nil }
    public var double: Double? { if case .number(let n) = self { return n }; return nil }
    public var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    public var array: [JSONValue]? { if case .array(let a) = self { return a }; return nil }
    public var object: [String: JSONValue]? { if case .object(let o) = self { return o }; return nil }

    public static func parse(_ text: String) -> JSONValue? { parse(Data(text.utf8)) }
    public static func parse(_ data: Data) -> JSONValue? { data.withUnsafeBytes { FastJSON.parse($0.bindMemory(to: UInt8.self)) } }

    /// One line, with stable key order.
    public var line: String {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? e.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }
}

/// A small JSON reader. Decoding an enum like this through Codable throws and catches several
/// errors per value, which takes minutes on a large scanner report.
struct FastJSON {
    private let b: UnsafeBufferPointer<UInt8>
    private var i = 0
    private var depth = 0
    private struct Bad: Error {}

    static func parse(_ b: UnsafeBufferPointer<UInt8>) -> JSONValue? {
        var p = FastJSON(b: b)
        if b.count >= 3, b[0] == 0xEF, b[1] == 0xBB, b[2] == 0xBF { p.i = 3 }
        guard let v = try? p.value() else { return nil }
        p.space()
        return p.i == b.count ? v : nil
    }
    private init(b: UnsafeBufferPointer<UInt8>) { self.b = b }

    private mutating func space() { while i < b.count, b[i] == 32 || b[i] == 10 || b[i] == 13 || b[i] == 9 { i += 1 } }
    private mutating func word(_ w: StaticString, _ v: JSONValue) throws -> JSONValue {
        let n = w.utf8CodeUnitCount
        guard i + n <= b.count, memcmp(b.baseAddress! + i, w.utf8Start, n) == 0 else { throw Bad() }
        i += n
        return v
    }
    private mutating func value() throws -> JSONValue {
        space()
        guard i < b.count else { throw Bad() }
        switch b[i] {
        case UInt8(ascii: "\""): return .string(try string())
        case UInt8(ascii: "{"):
            depth += 1; defer { depth -= 1 }
            guard depth < 200 else { throw Bad() }
            i += 1; space()
            var o: [String: JSONValue] = [:]
            if i < b.count, b[i] == UInt8(ascii: "}") { i += 1; return .object(o) }
            while true {
                space()
                guard i < b.count, b[i] == UInt8(ascii: "\"") else { throw Bad() }
                let k = try string()
                space()
                guard i < b.count, b[i] == UInt8(ascii: ":") else { throw Bad() }
                i += 1
                o[k] = try value()
                space()
                guard i < b.count else { throw Bad() }
                i += 1
                if b[i - 1] == UInt8(ascii: "}") { return .object(o) }
                guard b[i - 1] == UInt8(ascii: ",") else { throw Bad() }
            }
        case UInt8(ascii: "["):
            depth += 1; defer { depth -= 1 }
            guard depth < 200 else { throw Bad() }
            i += 1; space()
            var a: [JSONValue] = []
            if i < b.count, b[i] == UInt8(ascii: "]") { i += 1; return .array(a) }
            while true {
                a.append(try value())
                space()
                guard i < b.count else { throw Bad() }
                i += 1
                if b[i - 1] == UInt8(ascii: "]") { return .array(a) }
                guard b[i - 1] == UInt8(ascii: ",") else { throw Bad() }
            }
        case UInt8(ascii: "t"): return try word("true", .bool(true))
        case UInt8(ascii: "f"): return try word("false", .bool(false))
        case UInt8(ascii: "n"): return try word("null", .null)
        default:
            let from = i
            while i < b.count, (48...57).contains(b[i]) || b[i] == 43 || b[i] == 45 || b[i] == 46 || b[i] == 69 || b[i] == 101 { i += 1 }
            guard i > from, b[from] != 43, b[from] != 46, let d = Double(String(decoding: b[from..<i], as: UTF8.self)) else { throw Bad() }
            return .number(d)
        }
    }
    private mutating func hex() throws -> UInt32 {
        guard i + 4 <= b.count, let v = UInt32(String(decoding: b[i..<i + 4], as: UTF8.self), radix: 16) else { throw Bad() }
        i += 4
        return v
    }
    private mutating func string() throws -> String {
        i += 1
        var from = i, out: String?
        while i < b.count {
            let c = b[i]
            if c == UInt8(ascii: "\"") {
                let tail = String(decoding: b[from..<i], as: UTF8.self)
                i += 1
                return out.map { $0 + tail } ?? tail
            }
            guard c == UInt8(ascii: "\\") else { i += 1; continue }
            out = (out ?? "") + String(decoding: b[from..<i], as: UTF8.self)
            i += 1
            guard i < b.count else { throw Bad() }
            let e = b[i]
            i += 1
            switch e {
            case UInt8(ascii: "n"): out! += "\n"
            case UInt8(ascii: "t"): out! += "\t"
            case UInt8(ascii: "r"): out! += "\r"
            case UInt8(ascii: "b"): out! += "\u{8}"
            case UInt8(ascii: "f"): out! += "\u{c}"
            case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): out!.unicodeScalars.append(Unicode.Scalar(e))
            case UInt8(ascii: "u"):
                var u = try hex()
                if (0xD800..<0xDC00).contains(u), i + 1 < b.count, b[i] == UInt8(ascii: "\\"), b[i + 1] == UInt8(ascii: "u") {
                    let back = i
                    i += 2
                    let low = try hex()
                    if (0xDC00..<0xE000).contains(low) { u = 0x10000 + ((u - 0xD800) << 10) + (low - 0xDC00) } else { i = back }
                }
                out!.unicodeScalars.append(Unicode.Scalar(u) ?? "\u{FFFD}")
            default: throw Bad()
            }
            from = i
        }
        throw Bad()
    }
}
