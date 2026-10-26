import Foundation

/// Strict hexadecimal encoding without a prefix; accepts upper and lower case.
public enum Hex {
    public static func decode(_ string: String, maximumBytes: Int = 16 * 1024 * 1024) throws -> Data {
        guard maximumBytes >= 0 else { throw EncodingError.limitExceeded }
        let count = string.utf8.count
        guard count.isMultiple(of: 2) else { throw EncodingError.invalidHex }
        guard count / 2 <= maximumBytes else { throw EncodingError.limitExceeded }
        var result = Data()
        result.reserveCapacity(count / 2)
        var iterator = string.utf8.makeIterator()
        while let high = iterator.next(), let low = iterator.next() {
            result.append(try nibble(high) << 4 | nibble(low))
        }
        return result
    }

    public static func encode(_ bytes: Data) -> String {
        let alphabet = Array("0123456789abcdef".utf8)
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count * 2)
        for byte in bytes {
            output.append(alphabet[Int(byte >> 4)])
            output.append(alphabet[Int(byte & 15)])
        }
        return String(decoding: output, as: UTF8.self)
    }

    private static func nibble(_ byte: UInt8) throws -> UInt8 {
        switch byte {
        case 48...57: byte - 48
        case 65...70: byte - 55
        case 97...102: byte - 87
        default: throw EncodingError.invalidHex
        }
    }
}
