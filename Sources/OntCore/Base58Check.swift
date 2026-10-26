import BigInt
import Foundation

public enum Base58Check {
    private static let alphabet = Array("123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz".utf8)

    /// The payload includes its version byte, if the format defines one.
    public static func encode(_ payload: Data) -> String {
        let bytes = payload + Hashing.doubleSHA256(payload).wireBytes.prefix(4)
        var number = BigUInt(bytes)
        var encoded: [UInt8] = []
        while number > 0 {
            let division = number.quotientAndRemainder(dividingBy: 58)
            encoded.append(alphabet[Int(division.remainder)])
            number = division.quotient
        }
        encoded.append(contentsOf: repeatElement(alphabet[0], count: bytes.prefix(while: { $0 == 0 }).count))
        return String(decoding: encoded.reversed(), as: UTF8.self)
    }

    public static func decode(_ encoded: String, maximumCharacters: Int = 2048) throws -> Data {
        guard maximumCharacters > 0, !encoded.isEmpty, encoded.utf8.count <= maximumCharacters else {
            throw EncodingError.limitExceeded
        }
        var number = BigUInt(0)
        for character in encoded.utf8 {
            guard let digit = alphabet.firstIndex(of: character) else { throw EncodingError.invalidBase58 }
            number *= 58
            number += BigUInt(digit)
        }
        let leadingZeros = encoded.utf8.prefix(while: { $0 == alphabet[0] }).count
        let bytes = Data(repeating: 0, count: leadingZeros) + (number == 0 ? Data() : number.serialize())
        guard bytes.count >= 4 else { throw EncodingError.invalidBase58 }
        let payload = Data(bytes.dropLast(4))
        guard bytes.suffix(4) == Hashing.doubleSHA256(payload).wireBytes.prefix(4) else {
            throw EncodingError.invalidChecksum
        }
        guard encode(payload) == encoded else { throw EncodingError.nonCanonicalEncoding }
        return payload
    }
}
