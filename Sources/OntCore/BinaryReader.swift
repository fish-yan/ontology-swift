import Foundation

public enum ByteOrder: Sendable {
    case littleEndian
    case bigEndian
}

/// Parsing limits are independent of network trust. Callers can lower them per protocol.
public struct DecodingLimits: Sendable, Equatable {
    public let maximumInputBytes: Int
    public let maximumByteStringBytes: Int
    public let maximumCollectionCount: Int

    public init(
        maximumInputBytes: Int = 16 * 1024 * 1024,
        maximumByteStringBytes: Int = 1024 * 1024,
        maximumCollectionCount: Int = 100_000
    ) throws {
        guard maximumInputBytes >= 0, maximumByteStringBytes >= 0, maximumCollectionCount >= 0 else {
            throw EncodingError.limitExceeded
        }
        self.maximumInputBytes = maximumInputBytes
        self.maximumByteStringBytes = maximumByteStringBytes
        self.maximumCollectionCount = maximumCollectionCount
    }
}

/// A bounded reader. Each read is atomic: on failure its offset remains unchanged.
public struct BinaryReader: Sendable {
    private let bytes: [UInt8]
    public let limits: DecodingLimits
    public private(set) var offset = 0

    public init(data: Data, limits: DecodingLimits? = nil) throws {
        let limits = try limits ?? DecodingLimits()
        guard data.count <= limits.maximumInputBytes else { throw EncodingError.limitExceeded }
        bytes = Array(data)
        self.limits = limits
    }

    public var remainingCount: Int { bytes.count - offset }
    public var isAtEnd: Bool { offset == bytes.count }

    public func requireEnd() throws {
        guard isAtEnd else { throw EncodingError.trailingBytes }
    }

    func consumedBytes(from start: Int) throws -> Data {
        guard start >= 0, start <= offset else { throw EncodingError.limitExceeded }
        return Data(bytes[start..<offset])
    }

    public mutating func readBytes(count: Int) throws -> Data {
        guard count >= 0 else { throw EncodingError.limitExceeded }
        guard count <= remainingCount else { throw EncodingError.unexpectedEnd }
        let end = offset + count
        let result = Data(bytes[offset..<end])
        offset = end
        return result
    }

    public mutating func readByte() throws -> UInt8 {
        guard !isAtEnd else { throw EncodingError.unexpectedEnd }
        defer { offset += 1 }
        return bytes[offset]
    }

    public mutating func readBoolean() throws -> Bool {
        guard !isAtEnd else { throw EncodingError.unexpectedEnd }
        guard bytes[offset] <= 1 else { throw EncodingError.invalidBoolean }
        return try readByte() == 1
    }

    public mutating func readInteger<T: FixedWidthInteger>(
        _ type: T.Type, byteOrder: ByteOrder = .littleEndian
    ) throws -> T {
        let raw = try readBytes(count: T.bitWidth / 8)
        var value: T = 0
        let ordered = byteOrder == .littleEndian ? Array(raw.reversed()) : Array(raw)
        for byte in ordered { value = (value &<< 8) | T(truncatingIfNeeded: byte) }
        return value
    }

    public mutating func readVarUInt(maximum: UInt64 = .max) throws -> UInt64 {
        var reader = self
        let prefix = try reader.readByte()
        let value: UInt64
        switch prefix {
        case 253:
            value = UInt64(try reader.readInteger(UInt16.self))
            guard value >= 253 else { throw EncodingError.nonCanonicalEncoding }
        case 254:
            value = UInt64(try reader.readInteger(UInt32.self))
            guard value > UInt16.max else { throw EncodingError.nonCanonicalEncoding }
        case 255:
            value = try reader.readInteger(UInt64.self)
            guard value > UInt32.max else { throw EncodingError.nonCanonicalEncoding }
        default:
            value = UInt64(prefix)
        }
        guard value <= maximum else { throw EncodingError.limitExceeded }
        self = reader
        return value
    }

    public mutating func readCount() throws -> Int {
        Int(try readVarUInt(maximum: UInt64(limits.maximumCollectionCount)))
    }

    public mutating func readVarBytes() throws -> Data {
        var reader = self
        let count = try reader.readVarUInt(maximum: UInt64(limits.maximumByteStringBytes))
        let data = try reader.readBytes(count: Int(count))
        self = reader
        return data
    }

    public mutating func readString() throws -> String {
        var reader = self
        let data = try reader.readVarBytes()
        guard let string = String(data: data, encoding: .utf8) else { throw EncodingError.invalidUTF8 }
        self = reader
        return string
    }

    public mutating func readAddress() throws -> Address {
        try Address(wireBytes: readBytes(count: 20))
    }

    public mutating func readHash() throws -> Hash256 {
        try Hash256(wireBytes: readBytes(count: 32))
    }
}
