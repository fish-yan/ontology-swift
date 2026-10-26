import BigInt
import Foundation

public enum JSONValueError: Error, Equatable, Sendable {
    case invalidSyntax(offset: Int)
    case invalidNumber
    case limitExceeded
    case unexpectedType
    case missingField(String)
    case numberOutOfRange
    case duplicateKey(String)
}

public struct JSONLimits: Sendable {
    public let maximumBytes: Int
    public let maximumDepth: Int
    public let maximumValues: Int
    public let maximumStringBytes: Int

    public init(
        maximumBytes: Int = 16 * 1024 * 1024, maximumDepth: Int = 128,
        maximumValues: Int = 100_000, maximumStringBytes: Int = 1024 * 1024
    ) throws {
        guard maximumBytes >= 0, maximumDepth >= 0, maximumValues >= 0, maximumStringBytes >= 0 else {
            throw JSONValueError.limitExceeded
        }
        self.maximumBytes = maximumBytes
        self.maximumDepth = maximumDepth
        self.maximumValues = maximumValues
        self.maximumStringBytes = maximumStringBytes
    }
}

/// A valid JSON numeric token, preserving arbitrary precision and exponent spelling.
public struct JSONNumber: Equatable, Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) throws {
        let bytes = Array(rawValue.utf8)
        var offset = 0
        try scanJSONNumber(bytes, offset: &offset)
        guard offset == bytes.count else { throw JSONValueError.invalidNumber }
        self.rawValue = rawValue
    }

    public init(integer: BigInt) { rawValue = String(integer) }

    /// Integer APIs deliberately reject fractional/exponent forms, as Go's typed integer decoder does.
    public func integer() throws -> BigInt {
        guard !rawValue.contains("."), !rawValue.contains("e"), !rawValue.contains("E"),
            let integer = BigInt(rawValue)
        else { throw JSONValueError.invalidNumber }
        return integer
    }

    public var description: String { rawValue }

    public func integer<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
        guard !rawValue.contains("."), !rawValue.contains("e"), !rawValue.contains("E") else {
            throw JSONValueError.invalidNumber
        }
        guard T.isSigned || !rawValue.hasPrefix("-") else { throw JSONValueError.numberOutOfRange }
        guard let value = T(rawValue, radix: 10) else { throw JSONValueError.numberOutOfRange }
        return value
    }
}

/// Dynamic JSON that never passes numbers through Double. Use init(json:) to
/// preserve numeric tokens; Foundation's generic Codable path cannot guarantee it.
public indirect enum JSONValue: Equatable, Sendable {
    case null
    case boolean(Bool)
    case string(String)
    case number(JSONNumber)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(json: Data, limits: JSONLimits? = nil) throws {
        let limits = try limits ?? JSONLimits()
        guard json.count <= limits.maximumBytes else { throw JSONValueError.limitExceeded }
        var parser = JSONValueParser(bytes: Array(json), limits: limits)
        self = try parser.value(depth: 0)
        parser.skipWhitespace()
        guard parser.offset == parser.bytes.count else { throw JSONValueError.invalidSyntax(offset: parser.offset) }
    }

    /// Deterministic object ordering and lossless numbers; not a VC/JWT signing canonicalizer.
    public func encoded(limits: JSONLimits? = nil) throws -> Data {
        var writer = JSONValueWriter(limits: try limits ?? JSONLimits())
        try writer.write(self, depth: 0)
        return writer.data
    }

    public var stringValue: String? {
        guard case .string(let value) = self else { return nil }
        return value
    }

    public var arrayValue: [JSONValue]? {
        guard case .array(let value) = self else { return nil }
        return value
    }

    public var objectValue: [String: JSONValue]? {
        guard case .object(let value) = self else { return nil }
        return value
    }

    public func integer() throws -> BigInt {
        guard case .number(let number) = self else { throw JSONValueError.unexpectedType }
        return try number.integer()
    }

    public func integer<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
        guard case .number(let number) = self else { throw JSONValueError.unexpectedType }
        return try number.integer(type)
    }
}

private func scanJSONNumber(_ bytes: [UInt8], offset: inout Int) throws {
    func digit(_ byte: UInt8) -> Bool { (48...57).contains(byte) }
    if offset < bytes.count, bytes[offset] == 45 { offset += 1 }
    guard offset < bytes.count, digit(bytes[offset]) else { throw JSONValueError.invalidNumber }
    if bytes[offset] == 48 {
        offset += 1
    } else {
        while offset < bytes.count, digit(bytes[offset]) { offset += 1 }
    }
    if offset < bytes.count, bytes[offset] == 46 {
        offset += 1
        let start = offset
        while offset < bytes.count, digit(bytes[offset]) { offset += 1 }
        guard offset > start else { throw JSONValueError.invalidNumber }
    }
    if offset < bytes.count, bytes[offset] == 69 || bytes[offset] == 101 {
        offset += 1
        if offset < bytes.count, bytes[offset] == 43 || bytes[offset] == 45 { offset += 1 }
        let start = offset
        while offset < bytes.count, digit(bytes[offset]) { offset += 1 }
        guard offset > start else { throw JSONValueError.invalidNumber }
    }
}

private struct JSONValueParser {
    let bytes: [UInt8]
    let limits: JSONLimits
    var offset = 0
    var count = 0

    mutating func skipWhitespace() {
        while offset < bytes.count, [9, 10, 13, 32].contains(bytes[offset]) { offset += 1 }
    }

    mutating func value(depth: Int) throws -> JSONValue {
        guard count < limits.maximumValues else { throw JSONValueError.limitExceeded }
        count += 1
        skipWhitespace()
        guard offset < bytes.count else { throw JSONValueError.invalidSyntax(offset: offset) }
        switch bytes[offset] {
        case 110:
            try literal("null")
            return .null
        case 116:
            try literal("true")
            return .boolean(true)
        case 102:
            try literal("false")
            return .boolean(false)
        case 34: return .string(try string())
        case 91, 123:
            guard depth < limits.maximumDepth else { throw JSONValueError.limitExceeded }
            return try container(depth: depth)
        case 45, 48...57:
            let start = offset
            try scanJSONNumber(bytes, offset: &offset)
            return .number(try JSONNumber(String(decoding: bytes[start..<offset], as: UTF8.self)))
        default: throw JSONValueError.invalidSyntax(offset: offset)
        }
    }

    mutating func literal(_ string: String) throws {
        let expected = Array(string.utf8)
        guard bytes.count - offset >= expected.count,
            bytes[offset..<(offset + expected.count)].elementsEqual(expected)
        else { throw JSONValueError.invalidSyntax(offset: offset) }
        offset += expected.count
    }

    mutating func string() throws -> String {
        let start = offset
        guard take(34) else { throw JSONValueError.invalidSyntax(offset: offset) }
        while offset < bytes.count {
            guard offset - start - 1 <= limits.maximumStringBytes else { throw JSONValueError.limitExceeded }
            if bytes[offset] == 34 {
                offset += 1
                guard let string = try? JSONDecoder().decode(String.self, from: Data(bytes[start..<offset])) else {
                    throw JSONValueError.invalidSyntax(offset: start)
                }
                guard string.utf8.count <= limits.maximumStringBytes else { throw JSONValueError.limitExceeded }
                return string
            }
            if bytes[offset] == 92 { offset += 1 }
            offset += 1
        }
        throw JSONValueError.invalidSyntax(offset: start)
    }

    mutating func container(depth: Int) throws -> JSONValue {
        let isObject = bytes[offset] == 123
        offset += 1
        let end: UInt8 = isObject ? 125 : 93
        var array: [JSONValue] = []
        var object: [String: JSONValue] = [:]
        skipWhitespace()
        if take(end) { return isObject ? .object(object) : .array(array) }
        while true {
            skipWhitespace()
            if isObject {
                let key = try string()
                guard object[key] == nil else { throw JSONValueError.duplicateKey(key) }
                skipWhitespace()
                guard take(58) else { throw JSONValueError.invalidSyntax(offset: offset) }
                object[key] = try value(depth: depth + 1)
            } else {
                array.append(try value(depth: depth + 1))
            }
            skipWhitespace()
            if take(end) { return isObject ? .object(object) : .array(array) }
            guard take(44) else { throw JSONValueError.invalidSyntax(offset: offset) }
        }
    }

    mutating func take(_ byte: UInt8) -> Bool {
        guard offset < bytes.count, bytes[offset] == byte else { return false }
        offset += 1
        return true
    }
}

private struct JSONValueWriter {
    let limits: JSONLimits
    var data = Data()
    var count = 0

    mutating func append(_ bytes: Data) throws {
        guard bytes.count <= limits.maximumBytes - data.count else { throw JSONValueError.limitExceeded }
        data.append(bytes)
    }

    mutating func string(_ value: String) throws {
        guard value.utf8.count <= limits.maximumStringBytes else { throw JSONValueError.limitExceeded }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        try append(encoder.encode(value))
    }

    mutating func write(_ value: JSONValue, depth: Int) throws {
        guard count < limits.maximumValues else { throw JSONValueError.limitExceeded }
        count += 1
        switch value {
        case .null: try append(Data("null".utf8))
        case .boolean(let value): try append(Data((value ? "true" : "false").utf8))
        case .string(let value): try string(value)
        case .number(let number): try append(Data(number.rawValue.utf8))
        case .array(let values):
            guard depth < limits.maximumDepth else { throw JSONValueError.limitExceeded }
            try append(Data([91]))
            for (index, value) in values.enumerated() {
                if index > 0 { try append(Data([44])) }
                try write(value, depth: depth + 1)
            }
            try append(Data([93]))
        case .object(let values):
            guard depth < limits.maximumDepth, values.count <= limits.maximumValues else {
                throw JSONValueError.limitExceeded
            }
            try append(Data([123]))
            for (index, key) in values.keys.sorted().enumerated() {
                if index > 0 { try append(Data([44])) }
                try string(key)
                try append(Data([58]))
                if let value = values[key] { try write(value, depth: depth + 1) }
            }
            try append(Data([125]))
        }
    }
}
