import Foundation

/// Standard padded Base64, with Go's CR/LF tolerance and non-strict padding bits.
/// Foundation decoding alone accepts excess padding on some platforms.
public enum Base64 {
    public static func encode(_ bytes: Data) -> String { bytes.base64EncodedString() }

    public static func decode(_ string: String, maximumCharacters: Int = 1024 * 1024) throws -> Data {
        guard maximumCharacters >= 0, string.utf8.count <= maximumCharacters else { throw EncodingError.limitExceeded }
        let normalized = string.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
        let characters = Array(normalized.utf8)
        guard characters.count.isMultiple(of: 4),
            characters.allSatisfy({
                (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0)
                    || $0 == 43 || $0 == 47 || $0 == 61
            })
        else { throw EncodingError.invalidBase64 }
        if let padding = characters.firstIndex(of: 61) {
            guard characters.count - padding <= 2, characters[padding...].allSatisfy({ $0 == 61 }) else {
                throw EncodingError.invalidBase64
            }
        }
        guard let bytes = Data(base64Encoded: normalized) else { throw EncodingError.invalidBase64 }
        return bytes
    }
}
