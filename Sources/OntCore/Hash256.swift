import CRIPEMD160
import CryptoKit
import CryptoSwift
import Foundation

public enum Hashing {
    public static func ripemd160(_ data: Data) -> Data {
        var output = [UInt8](repeating: 0, count: 20)
        let result = data.withUnsafeBytes { bytes in
            ont_ripemd160(bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, &output)
        }
        // The C function has no fallible allocation; these buffers satisfy its contract.
        precondition(result == 1)
        return Data(output)
    }

    public static func sha256(_ data: Data) -> Data {
        Data(SHA256.hash(data: data))
    }

    public static func doubleSHA256(_ data: Data) -> Hash256 {
        Hash256(digest: SHA256.hash(data: Data(SHA256.hash(data: data))))
    }

    public static func keccak256(_ data: Data) -> Hash256 {
        Hash256(uncheckedBytes: Data(SHA3(variant: .keccak256).calculate(for: Array(data))))
    }
}

/// A hash stores bytes in wire order. Display hexadecimal reverses that order.
public struct Hash256: Hashable, Sendable, CustomStringConvertible {
    public static let zero = Hash256(uncheckedBytes: Data(repeating: 0, count: 32))
    public let wireBytes: Data

    public init(wireBytes: Data) throws {
        guard wireBytes.count == 32 else {
            throw EncodingError.invalidLength(expected: 32, actual: wireBytes.count)
        }
        self.wireBytes = wireBytes
    }

    public init(hex: String) throws {
        try self.init(wireBytes: Data(Hex.decode(hex, maximumBytes: 32).reversed()))
    }

    public var hex: String { Hex.encode(Data(wireBytes.reversed())) }
    public var description: String { hex }

    fileprivate init(uncheckedBytes: Data) {
        wireBytes = uncheckedBytes
    }

    init(digest: SHA256.Digest) {
        wireBytes = Data(digest)
    }
}
