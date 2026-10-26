import CSecpBridge
import CryptoKit
import CryptoSwift
import Foundation
import OntCore

struct SystemCryptoProvider: CryptoProvider {
    func supports(key: KeyDescriptor, scheme: SignatureScheme?) -> Bool {
        if key == .ed25519 { return scheme == nil || scheme == .ed25519 }
        if key == .ethereum { return scheme == nil || scheme == .keccak256ECDSA }
        let nativeCurve = [.p256, .p384, .p521, .secp256k1].contains(key.curve)
        let ec = key.algorithm == .ecdsa || key.algorithm == .sm2
        return ec && nativeCurve && (scheme == nil || scheme?.algorithm == .ecdsa)
    }

    func supports(digest: DigestAlgorithm) -> Bool { digest != .sm3 }

    func digest(_ data: Data, algorithm: DigestAlgorithm) throws -> Data {
        let bytes = Array(data)
        switch algorithm {
        case .sha224: return Data(CryptoSwift.SHA2(variant: .sha224).calculate(for: bytes))
        case .sha256: return Data(CryptoKit.SHA256.hash(data: data))
        case .sha384: return Data(CryptoKit.SHA384.hash(data: data))
        case .sha512: return Data(CryptoKit.SHA512.hash(data: data))
        case .sha3With224Bits: return Data(CryptoSwift.SHA3(variant: .sha224).calculate(for: bytes))
        case .sha3With256Bits: return Data(CryptoSwift.SHA3(variant: .sha256).calculate(for: bytes))
        case .sha3With384Bits: return Data(CryptoSwift.SHA3(variant: .sha384).calculate(for: bytes))
        case .sha3With512Bits: return Data(CryptoSwift.SHA3(variant: .sha512).calculate(for: bytes))
        case .keccak256: return Data(CryptoSwift.SHA3(variant: .keccak256).calculate(for: bytes))
        case .ripemd160: return Hashing.ripemd160(data)
        case .sm3: throw CryptoError.unsupportedDigest
        }
    }

    func generatePrivateKey(for descriptor: KeyDescriptor) throws -> Data {
        switch descriptor.curve {
        case .p256: return P256.Signing.PrivateKey().rawRepresentation
        case .p384: return P384.Signing.PrivateKey().rawRepresentation
        case .p521: return P521.Signing.PrivateKey().rawRepresentation
        case .ed25519: return Curve25519.Signing.PrivateKey().rawRepresentation
        case .secp256k1:
            var output = [UInt8](repeating: 0, count: 32)
            guard ont_secp_generate(&output) == 1 else { throw CryptoError.backendFailure }
            return Data(output)
        default: throw CryptoError.unsupportedKey
        }
    }

    func publicKey(for privateKey: Data, descriptor: KeyDescriptor) throws -> Data {
        do {
            return try derivePublicKey(for: privateKey, descriptor: descriptor)
        } catch is CryptoKitError {
            // Keep invalid scalar errors consistent across native and extension backends.
            throw CryptoError.invalidPrivateKey
        }
    }

    private func derivePublicKey(for privateKey: Data, descriptor: KeyDescriptor) throws -> Data {
        switch descriptor.curve {
        case .p256: return try P256.Signing.PrivateKey(rawRepresentation: privateKey).publicKey.compressedRepresentation
        case .p384: return try P384.Signing.PrivateKey(rawRepresentation: privateKey).publicKey.compressedRepresentation
        case .p521: return try P521.Signing.PrivateKey(rawRepresentation: privateKey).publicKey.compressedRepresentation
        case .ed25519:
            return try Curve25519.Signing.PrivateKey(rawRepresentation: privateKey).publicKey.rawRepresentation
        case .secp256k1:
            guard privateKey.count == 32 else { throw CryptoError.invalidPrivateKey }
            let size = descriptor == .ethereum ? 65 : 33
            var output = [UInt8](repeating: 0, count: size)
            guard ont_secp_public(Array(privateKey), &output, size) == 1 else { throw CryptoError.invalidPrivateKey }
            return Data(output)
        default: throw CryptoError.unsupportedKey
        }
    }

    func normalizePublicKey(_ data: Data, descriptor: KeyDescriptor) throws -> Data {
        switch descriptor.curve {
        case .p256:
            return try
                (data.count == 33
                ? P256.Signing.PublicKey(compressedRepresentation: data)
                : P256.Signing.PublicKey(x963Representation: data)).compressedRepresentation
        case .p384:
            return try
                (data.count == 49
                ? P384.Signing.PublicKey(compressedRepresentation: data)
                : P384.Signing.PublicKey(x963Representation: data)).compressedRepresentation
        case .p521:
            return try
                (data.count == 67
                ? P521.Signing.PublicKey(compressedRepresentation: data)
                : P521.Signing.PublicKey(x963Representation: data)).compressedRepresentation
        case .ed25519: return try Curve25519.Signing.PublicKey(rawRepresentation: data).rawRepresentation
        case .secp256k1:
            let size = descriptor == .ethereum ? 65 : 33
            var output = [UInt8](repeating: 0, count: size)
            guard ont_secp_normalize(Array(data), data.count, &output, size) == 1 else {
                throw CryptoError.invalidPublicKey
            }
            return Data(output)
        default: throw CryptoError.unsupportedKey
        }
    }

    func uncompressedPublicKey(_ data: Data, descriptor: KeyDescriptor) throws -> Data {
        let normalized = try normalizePublicKey(data, descriptor: descriptor)
        switch descriptor.curve {
        case .p256: return try P256.Signing.PublicKey(compressedRepresentation: normalized).x963Representation
        case .p384: return try P384.Signing.PublicKey(compressedRepresentation: normalized).x963Representation
        case .p521: return try P521.Signing.PublicKey(compressedRepresentation: normalized).x963Representation
        case .ed25519: return normalized
        case .secp256k1:
            var output = [UInt8](repeating: 0, count: 65)
            guard ont_secp_normalize(Array(normalized), normalized.count, &output, 65) == 1 else {
                throw CryptoError.invalidPublicKey
            }
            return Data(output)
        default: throw CryptoError.unsupportedKey
        }
    }

    func sign(payload: Data, privateKey: Data, descriptor: KeyDescriptor, scheme: SignatureScheme, sm2Identity: Data)
        throws -> Data
    {
        if descriptor == .ed25519 {
            return try Curve25519.Signing.PrivateKey(rawRepresentation: privateKey).signature(for: payload)
        }
        if descriptor.curve == .secp256k1 {
            guard privateKey.count == 32 else { throw CryptoError.invalidPrivateKey }
            let digest = try secpDigest(payload)
            var output = [UInt8](repeating: 0, count: 64)
            var recoveryID: Int32 = 0
            guard ont_secp_sign(Array(privateKey), digest, &output, &recoveryID) == 1 else {
                throw CryptoError.backendFailure
            }
            if descriptor == .ethereum { return Data(output + [UInt8(recoveryID)]) }
            return Data([UInt8(recoveryID + 27)] + output)
        }
        switch payload.count {
        case 20: return try sign(DigestBytes<Size20>(bytes: payload), privateKey: privateKey, curve: descriptor.curve)
        case 28: return try sign(DigestBytes<Size28>(bytes: payload), privateKey: privateKey, curve: descriptor.curve)
        case 32: return try sign(DigestBytes<Size32>(bytes: payload), privateKey: privateKey, curve: descriptor.curve)
        case 48: return try sign(DigestBytes<Size48>(bytes: payload), privateKey: privateKey, curve: descriptor.curve)
        case 64: return try sign(DigestBytes<Size64>(bytes: payload), privateKey: privateKey, curve: descriptor.curve)
        default: throw CryptoError.invalidDigest
        }
    }

    func verify(
        payload: Data, signature: Data, publicKey: Data, descriptor: KeyDescriptor, scheme: SignatureScheme,
        sm2Identity: Data
    ) throws
        -> Bool
    {
        if descriptor == .ed25519 {
            return try Curve25519.Signing.PublicKey(rawRepresentation: publicKey).isValidSignature(
                signature, for: payload)
        }
        if descriptor.curve == .secp256k1 {
            guard signature.count == 65 else { return false }
            let bytes = Array(signature)
            let compact: [UInt8]
            let recoveryID: Int32
            if descriptor == .secp256k1 {
                guard (27...34).contains(bytes[0]) else { return false }
                compact = Array(bytes.dropFirst())
                recoveryID = Int32((bytes[0] - 27) & 3)
            } else {
                compact = Array(bytes.prefix(64))
                recoveryID = 0  // Ethereum verification ignores the recovery byte, as Go does.
            }
            return ont_secp_verify(
                Array(publicKey), publicKey.count, try secpDigest(payload), compact,
                recoveryID, descriptor == .secp256k1 ? 1 : 0) == 1
        }
        switch payload.count {
        case 20:
            return try verify(
                DigestBytes<Size20>(bytes: payload), signature: signature, publicKey: publicKey, curve: descriptor.curve
            )
        case 28:
            return try verify(
                DigestBytes<Size28>(bytes: payload), signature: signature, publicKey: publicKey, curve: descriptor.curve
            )
        case 32:
            return try verify(
                DigestBytes<Size32>(bytes: payload), signature: signature, publicKey: publicKey, curve: descriptor.curve
            )
        case 48:
            return try verify(
                DigestBytes<Size48>(bytes: payload), signature: signature, publicKey: publicKey, curve: descriptor.curve
            )
        case 64:
            return try verify(
                DigestBytes<Size64>(bytes: payload), signature: signature, publicKey: publicKey, curve: descriptor.curve
            )
        default: throw CryptoError.invalidDigest
        }
    }

    private func sign<D: CryptoKit.Digest>(_ digest: D, privateKey: Data, curve: KeyCurve) throws -> Data {
        switch curve {
        case .p256:
            return try P256.Signing.PrivateKey(rawRepresentation: privateKey).signature(for: digest).rawRepresentation
        case .p384:
            return try P384.Signing.PrivateKey(rawRepresentation: privateKey).signature(for: digest).rawRepresentation
        case .p521:
            return try P521.Signing.PrivateKey(rawRepresentation: privateKey).signature(for: digest).rawRepresentation
        default: throw CryptoError.unsupportedKey
        }
    }

    private func verify<D: CryptoKit.Digest>(_ digest: D, signature: Data, publicKey: Data, curve: KeyCurve) throws
        -> Bool
    {
        switch curve {
        case .p256:
            guard let signature = try? P256.Signing.ECDSASignature(rawRepresentation: signature) else { return false }
            return try P256.Signing.PublicKey(compressedRepresentation: publicKey).isValidSignature(
                signature, for: digest)
        case .p384:
            guard let signature = try? P384.Signing.ECDSASignature(rawRepresentation: signature) else { return false }
            return try P384.Signing.PublicKey(compressedRepresentation: publicKey).isValidSignature(
                signature, for: digest)
        case .p521:
            guard let signature = try? P521.Signing.ECDSASignature(rawRepresentation: signature) else { return false }
            return try P521.Signing.PublicKey(compressedRepresentation: publicKey).isValidSignature(
                signature, for: digest)
        default: throw CryptoError.unsupportedKey
        }
    }

    private func secpDigest(_ digest: Data) throws -> [UInt8] {
        guard !digest.isEmpty, digest.count <= 64 else { throw CryptoError.invalidDigest }
        if digest.count >= 32 { return Array(digest.prefix(32)) }
        return [UInt8](repeating: 0, count: 32 - digest.count) + digest
    }
}

private protocol DigestSize: Sendable { static var count: Int { get } }
private enum Size20: DigestSize { static let count = 20 }
private enum Size28: DigestSize { static let count = 28 }
private enum Size32: DigestSize { static let count = 32 }
private enum Size48: DigestSize { static let count = 48 }
private enum Size64: DigestSize { static let count = 64 }

private struct DigestBytes<Size: DigestSize>: CryptoKit.Digest {
    let bytes: Data
    static var byteCount: Int { Size.count }
    var description: String { Hex.encode(bytes) }
    func makeIterator() -> Array<UInt8>.Iterator { Array(bytes).makeIterator() }
    func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
        try bytes.withUnsafeBytes(body)
    }
}
