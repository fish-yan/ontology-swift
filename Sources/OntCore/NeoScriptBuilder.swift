import BigInt
import Foundation

/// The pinned Go parameter and program builders differ at integer 16 and
/// byte-string length 75. Keep the choice explicit for byte compatibility.
public enum NeoScriptEncoding: Sendable {
    case parameters
    case program
}

public enum ScriptEncodingError: Error, Equatable, Sendable {
    case emptyProgramPush
}

/// Constructs script bytes only; does not execute or validate a VM program.
/// Each append is atomic on error and bounded before copying payload bytes.
public struct NeoScriptBuilder: Sendable {
    public private(set) var bytes = Data()
    public let encoding: NeoScriptEncoding
    public let maximumBytes: Int

    public init(encoding: NeoScriptEncoding = .parameters, maximumBytes: Int = 1024 * 1024) throws {
        guard maximumBytes >= 0 else { throw EncodingError.limitExceeded }
        self.encoding = encoding
        self.maximumBytes = maximumBytes
    }

    public mutating func appendOpcode(_ opcode: UInt8) throws {
        try requireCapacity(1)
        bytes.append(opcode)
    }

    public mutating func pushBoolean(_ value: Bool) throws { try appendOpcode(value ? 0x51 : 0) }

    public mutating func pushInteger(_ value: BigInt) throws {
        if value == -1 {
            try appendOpcode(0x4f)
            return
        }
        if value == 0 {
            try appendOpcode(0)
            return
        }
        let largestSmallInteger = encoding == .program ? 16 : 15
        if value > 0, value <= BigInt(largestSmallInteger) {
            try appendOpcode(0x50 + UInt8(value))
            return
        }
        try pushBytes(NeoInteger.encode(value, maximumBytes: maximumBytes))
    }

    public mutating func pushBytes(_ data: Data) throws {
        if data.isEmpty, encoding == .program { throw ScriptEncodingError.emptyProgramPush }
        guard data.count <= Int(UInt32.max) else { throw EncodingError.limitExceeded }
        let directLimit = encoding == .program ? 75 : 74
        var prefix = BinaryWriter()
        switch data.count {
        case 0...directLimit: prefix.writeByte(UInt8(data.count))
        case ...255:
            prefix.writeByte(0x4c)
            prefix.writeByte(UInt8(data.count))
        case ...65535:
            prefix.writeByte(0x4d)
            prefix.writeInteger(UInt16(data.count))
        default:
            prefix.writeByte(0x4e)
            prefix.writeInteger(UInt32(data.count))
        }
        try requireCapacity(prefix.data.count)
        guard data.count <= maximumBytes - bytes.count - prefix.data.count else { throw EncodingError.limitExceeded }
        bytes.append(prefix.data)
        bytes.append(data)
    }

    private func requireCapacity(_ count: Int) throws {
        guard count <= maximumBytes - bytes.count else { throw EncodingError.limitExceeded }
    }
}
