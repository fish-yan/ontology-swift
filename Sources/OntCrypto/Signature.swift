import CSecpBridge
import Foundation

/// Ontology's signature scheme and payload, including compact recovery or SM2 ID.
public struct Signature: Sendable, Equatable {
    public let scheme: SignatureScheme
    public let payload: Data

    public init(scheme: SignatureScheme, payload: Data) throws {
        guard payload.count <= 8324 else { throw CryptoError.invalidSignature }
        let bytes = Array(payload)
        switch scheme {
        case .ed25519:
            guard bytes.count == 64 else { throw CryptoError.invalidSignature }
        case .keccak256ECDSA:
            guard bytes.count == 65 else { throw CryptoError.invalidSignature }
        case .sm3SM2:
            guard let end = bytes.firstIndex(of: 0), end <= 8191, [56, 64, 96, 132].contains(bytes.count - end - 1)
            else {
                throw CryptoError.invalidSignature
            }
        default:
            if bytes.count == 65 {
                guard (27...34).contains(bytes[0]) else { throw CryptoError.invalidSignature }
            } else {
                guard [56, 64, 96, 132].contains(bytes.count) else { throw CryptoError.invalidSignature }
            }
        }
        self.scheme = scheme
        self.payload = payload
    }

    public init(serialized: Data) throws {
        guard serialized.count <= 8325 else { throw CryptoError.invalidSignature }
        if serialized.count == 64 {
            try self.init(scheme: .sha256ECDSA, payload: serialized)
            return
        }
        guard let first = serialized.first, let scheme = SignatureScheme(rawValue: first) else {
            throw CryptoError.invalidSignature
        }
        try self.init(scheme: scheme, payload: Data(serialized.dropFirst()))
    }

    public var serialized: Data {
        if scheme == .sha256ECDSA, payload.count == 64 { return payload }
        return Data([scheme.rawValue]) + payload
    }

    public var sm2Identity: Data? {
        guard scheme == .sm3SM2, let end = payload.firstIndex(of: 0) else { return nil }
        return Data(payload.prefix(upTo: end))
    }
}

extension Signature {
    /// Ethereum r || s || recoveryID (0/1), with Homestead low-s validation.
    /// Recovery honors the recovery byte; ordinary Go-compatible Ethereum
    /// verify() intentionally checks r/s only and has different semantics.
    public func recoverEthereumPublicKey(digest: Data) throws -> PublicKey {
        guard scheme == .keccak256ECDSA else { throw CryptoError.incompatibleScheme }
        guard digest.count == 32 else { throw CryptoError.invalidDigest }
        let bytes = Array(payload)
        guard bytes.count == 65, bytes[64] <= 1 else { throw CryptoError.invalidSignature }
        var output = [UInt8](repeating: 0, count: 65)
        guard ont_secp_recover(Array(digest), Array(bytes.prefix(64)), Int32(bytes[64]), &output) == 1 else {
            throw CryptoError.invalidSignature
        }
        return try PublicKey(rawRepresentation: Data(output), descriptor: .ethereum)
    }
}
