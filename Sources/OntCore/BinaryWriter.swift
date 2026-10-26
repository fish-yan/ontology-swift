import Foundation

public struct BinaryWriter: Sendable {
    public private(set) var data = Data()

    public init() {}

    public mutating func writeBytes(_ bytes: Data) {
        data.append(bytes)
    }

    public mutating func writeByte(_ byte: UInt8) {
        data.append(byte)
    }

    public mutating func writeBoolean(_ value: Bool) {
        writeByte(value ? 1 : 0)
    }

    public mutating func writeInteger<T: FixedWidthInteger>(_ value: T, byteOrder: ByteOrder = .littleEndian) {
        let indices = Array(0..<(T.bitWidth / 8))
        for index in byteOrder == .littleEndian ? indices : indices.reversed() {
            writeByte(UInt8(truncatingIfNeeded: value &>> (index * 8)))
        }
    }

    public mutating func writeVarUInt(_ value: UInt64) {
        switch value {
        case 0..<253:
            writeByte(UInt8(value))
        case 253...UInt64(UInt16.max):
            writeByte(253)
            writeInteger(UInt16(value))
        case ...UInt64(UInt32.max):
            writeByte(254)
            writeInteger(UInt32(value))
        default:
            writeByte(255)
            writeInteger(value)
        }
    }

    public mutating func writeVarBytes(_ bytes: Data) {
        writeVarUInt(UInt64(bytes.count))
        writeBytes(bytes)
    }

    public mutating func writeString(_ string: String) {
        writeVarBytes(Data(string.utf8))
    }

    public mutating func writeAddress(_ address: Address) {
        writeBytes(address.wireBytes)
    }

    public mutating func writeHash(_ hash: Hash256) {
        writeBytes(hash.wireBytes)
    }
}
