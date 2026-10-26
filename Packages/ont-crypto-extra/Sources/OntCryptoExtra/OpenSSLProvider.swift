import COpenSSLBridge
import Foundation
import OntCrypto

/// Explicit extension primitives. Native NIST/secp256k1 operations retain their
/// built-in provider; this provider owns no persistent C handles or mutable state.
public struct OpenSSLProvider: P256PublicKeyTweakProvider {
    public init() {}

    public func addingP256Tweak(_ tweak: Data, to publicKey: Data) throws -> Data {
        guard tweak.count == 32 else { throw CryptoError.invalidDerivedKey }
        let normalized = try PublicKey(rawRepresentation: publicKey, descriptor: .p256).rawRepresentation
        var output = [UInt8](repeating: 0, count: 33)
        let result = ont_extra_p256_tweak(Array(normalized), Array(tweak), &output)
        guard result >= 0 else { throw CryptoError.backendFailure }
        guard result == 1 else { throw CryptoError.invalidDerivedKey }
        return Data(output)
    }

    public func supports(key: KeyDescriptor, scheme: SignatureScheme?) -> Bool {
        guard key.algorithm == .ecdsa || key.algorithm == .sm2,
            key.curve == .p224 || key.curve == .sm2
        else { return false }
        guard let scheme else { return true }
        if scheme.algorithm == .ecdsa { return true }
        return scheme == .sm3SM2 && key.curve == .sm2
    }

    public func supports(digest: DigestAlgorithm) -> Bool { digest == .ripemd160 || digest == .sm3 }

    public func digest(_ data: Data, algorithm: DigestAlgorithm) throws -> Data {
        guard supports(digest: algorithm) else { throw CryptoError.unsupportedDigest }
        let name = algorithm == .ripemd160 ? "RIPEMD160" : "SM3"
        var output = [UInt8](repeating: 0, count: algorithm.byteCount)
        guard ont_extra_digest(name, Array(data), data.count, &output, output.count) == 1 else {
            throw CryptoError.backendFailure
        }
        return Data(output)
    }

    public func generatePrivateKey(for descriptor: KeyDescriptor) throws -> Data {
        guard supports(key: descriptor, scheme: nil) else { throw CryptoError.unsupportedKey }
        let size = descriptor.curve.scalarByteCount
        var output = [UInt8](repeating: 0, count: size)
        guard ont_extra_generate(Int32(descriptor.curve.rawValue), &output, size) == 1 else {
            throw CryptoError.backendFailure
        }
        return Data(output)
    }

    public func publicKey(for privateKey: Data, descriptor: KeyDescriptor) throws -> Data {
        guard supports(key: descriptor, scheme: nil) else { throw CryptoError.unsupportedKey }
        guard privateKey.count == descriptor.curve.scalarByteCount else { throw CryptoError.invalidPrivateKey }
        let size = descriptor.curve.scalarByteCount + 1
        var output = [UInt8](repeating: 0, count: size)
        guard
            ont_extra_public(Int32(descriptor.curve.rawValue), Array(privateKey), privateKey.count, &output, size) == 1
        else {
            throw CryptoError.invalidPrivateKey
        }
        return Data(output)
    }

    public func normalizePublicKey(_ data: Data, descriptor: KeyDescriptor) throws -> Data {
        guard supports(key: descriptor, scheme: nil) else { throw CryptoError.unsupportedKey }
        let size = descriptor.curve.scalarByteCount + 1
        var output = [UInt8](repeating: 0, count: size)
        guard ont_extra_normalize(Int32(descriptor.curve.rawValue), Array(data), data.count, &output, size) == 1 else {
            throw CryptoError.invalidPublicKey
        }
        return Data(output)
    }

    public func uncompressedPublicKey(_ data: Data, descriptor: KeyDescriptor) throws -> Data {
        guard supports(key: descriptor, scheme: nil) else { throw CryptoError.unsupportedKey }
        let size = descriptor.curve.scalarByteCount * 2 + 1
        var output = [UInt8](repeating: 0, count: size)
        guard ont_extra_normalize(Int32(descriptor.curve.rawValue), Array(data), data.count, &output, size) == 1 else {
            throw CryptoError.invalidPublicKey
        }
        return Data(output)
    }

    public func sign(
        payload: Data, privateKey: Data, descriptor: KeyDescriptor, scheme: SignatureScheme, sm2Identity: Data
    ) throws -> Data {
        guard supports(key: descriptor, scheme: scheme) else { throw CryptoError.unsupportedOperation }
        guard privateKey.count == descriptor.curve.scalarByteCount else { throw CryptoError.invalidPrivateKey }
        try validateIdentity(sm2Identity, scheme: scheme)
        if scheme == .sm3SM2 {
            let allowed = ont_extra_sm2_can_sign(Array(privateKey), privateKey.count)
            guard allowed >= 0 else { throw CryptoError.backendFailure }
            guard allowed == 1 else { throw CryptoError.invalidPrivateKey }
        }
        let size = descriptor.curve.scalarByteCount * 2
        var output = [UInt8](repeating: 0, count: size)
        guard
            ont_extra_sign(
                Int32(descriptor.curve.rawValue), scheme == .sm3SM2 ? 1 : 0, Array(privateKey), privateKey.count,
                Array(payload), payload.count, Array(sm2Identity), sm2Identity.count, &output, size) == 1
        else { throw CryptoError.backendFailure }
        return Data(output)
    }

    public func verify(
        payload: Data, signature: Data, publicKey: Data, descriptor: KeyDescriptor, scheme: SignatureScheme,
        sm2Identity: Data
    ) throws -> Bool {
        guard supports(key: descriptor, scheme: scheme) else { throw CryptoError.unsupportedOperation }
        try validateIdentity(sm2Identity, scheme: scheme)
        guard signature.count == descriptor.curve.scalarByteCount * 2 else { return false }
        let result = ont_extra_verify(
            Int32(descriptor.curve.rawValue), scheme == .sm3SM2 ? 1 : 0, Array(publicKey), publicKey.count,
            Array(payload), payload.count, Array(sm2Identity), sm2Identity.count, Array(signature), signature.count)
        guard result >= 0 else { throw CryptoError.backendFailure }
        return result == 1
    }

    private func validateIdentity(_ identity: Data, scheme: SignatureScheme) throws {
        guard identity.count <= 8191, !identity.contains(0), identity.isEmpty || scheme == .sm3SM2 else {
            throw CryptoError.invalidSM2Identity
        }
    }
}
