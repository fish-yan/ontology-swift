/// Invalid or unsupported protocol data. Errors never substitute an empty value.
public enum EncodingError: Error, Equatable, Sendable {
    case invalidHex
    case invalidBase64
    case invalidLength(expected: Int, actual: Int)
    case unexpectedEnd
    case nonCanonicalEncoding
    case limitExceeded
    case invalidUTF8
    case invalidBoolean
    case invalidBase58
    case invalidChecksum
    case invalidAddressVersion
    case trailingBytes
}
