import BigInt
import Foundation

/// NeoVM integers are minimal little-endian two's complement; zero is empty.
public enum NeoInteger {
    public static func encode(_ value: BigInt, maximumBytes: Int = 4096) throws -> Data {
        guard maximumBytes >= 0 else { throw EncodingError.limitExceeded }
        guard value != 0 else { return Data() }
        guard (value.magnitude.bitWidth + 7) / 8 <= maximumBytes else { throw EncodingError.limitExceeded }
        var bytes = Array(value.magnitude.serialize().reversed())
        if value.sign == .minus {
            var carry = true
            for index in bytes.indices {
                let inverted = ~bytes[index]
                bytes[index] = carry ? inverted &+ 1 : inverted
                carry = carry && inverted == 255
            }
            if bytes[bytes.count - 1] < 128 { bytes.append(255) }
        } else if bytes[bytes.count - 1] >= 128 {
            bytes.append(0)
        }
        guard bytes.count <= maximumBytes else { throw EncodingError.limitExceeded }
        return Data(bytes)
    }

    /// Sign-extended inputs are accepted to match Go's BigIntFromNeoBytes.
    public static func decode(_ bytes: Data, maximumBytes: Int = 4096) throws -> BigInt {
        guard maximumBytes >= 0, bytes.count <= maximumBytes else { throw EncodingError.limitExceeded }
        guard let last = bytes.last else { return BigInt(0) }
        let unsigned = BigInt(BigUInt(Data(bytes.reversed())))
        guard last & 128 != 0 else { return unsigned }
        return unsigned - (BigInt(1) << (bytes.count * 8))
    }
}
