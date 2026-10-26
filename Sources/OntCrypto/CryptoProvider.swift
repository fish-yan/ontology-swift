import Foundation

/// Stateless or otherwise Sendable cryptographic primitives. ECDSA/Ethereum
/// payloads are prehashed; Ed25519/SM2 payloads are the original message.
/// Public keys must be returned in compressed form, except Ed25519 (raw 32 bytes)
/// and Ethereum (uncompressed 65 bytes). SM2 signatures return r || s only.
public protocol CryptoProvider: Sendable {
    func supports(key: KeyDescriptor, scheme: SignatureScheme?) -> Bool
    func supports(digest: DigestAlgorithm) -> Bool
    func digest(_ data: Data, algorithm: DigestAlgorithm) throws -> Data
    func generatePrivateKey(for descriptor: KeyDescriptor) throws -> Data
    func publicKey(for privateKey: Data, descriptor: KeyDescriptor) throws -> Data
    func normalizePublicKey(_ data: Data, descriptor: KeyDescriptor) throws -> Data
    func uncompressedPublicKey(_ data: Data, descriptor: KeyDescriptor) throws -> Data
    func sign(payload: Data, privateKey: Data, descriptor: KeyDescriptor, scheme: SignatureScheme, sm2Identity: Data)
        throws -> Data
    func verify(
        payload: Data, signature: Data, publicKey: Data, descriptor: KeyDescriptor, scheme: SignatureScheme,
        sm2Identity: Data
    ) throws
        -> Bool
}

extension CryptoProvider {
    /// Providers that support only signing may omit point export. Go-compatible
    /// multisignature ordering requires full affine coordinates.
    public func uncompressedPublicKey(_ data: Data, descriptor: KeyDescriptor) throws -> Data {
        throw CryptoError.unsupportedOperation
    }
}

/// Optional mature-backend operation needed by P256 public HD derivation.
/// CryptoKit retains ordinary P256 key and signature operations.
public protocol P256PublicKeyTweakProvider: CryptoProvider {
    func addingP256Tweak(_ tweak: Data, to publicKey: Data) throws -> Data
}

/// Built-in ECDSA/Ed25519 operations take priority. Unsupported schemes can use
/// explicit extensions; no mutable global provider registry is used.
public struct CryptoContext: Sendable {
    private let providers: [any CryptoProvider]

    public init(additionalProviders: [any CryptoProvider] = []) {
        providers = [SystemCryptoProvider()] + additionalProviders
    }

    func addingP256Tweak(_ tweak: Data, to publicKey: Data) throws -> Data {
        guard let provider = providers.compactMap({ $0 as? any P256PublicKeyTweakProvider }).first else {
            throw CryptoError.unsupportedOperation
        }
        return try provider.addingP256Tweak(tweak, to: publicKey)
    }

    public func digest(_ data: Data, algorithm: DigestAlgorithm) throws -> Data {
        guard let provider = providers.first(where: { $0.supports(digest: algorithm) }) else {
            throw CryptoError.unsupportedDigest
        }
        let bytes = try provider.digest(data, algorithm: algorithm)
        guard bytes.count == algorithm.byteCount else { throw CryptoError.backendFailure }
        return bytes
    }

    func provider(for descriptor: KeyDescriptor, scheme: SignatureScheme? = nil) throws -> any CryptoProvider {
        guard let provider = providers.first(where: { $0.supports(key: descriptor, scheme: scheme) }) else {
            throw scheme == nil ? CryptoError.unsupportedKey : CryptoError.unsupportedOperation
        }
        return provider
    }

    func sign(_ input: SigningInput, key: PrivateKey, scheme: SignatureScheme, identity: Data) throws -> Signature {
        guard canUse(scheme, with: key.descriptor) else { throw CryptoError.incompatibleScheme }
        guard identity.isEmpty || scheme == .sm3SM2 else { throw CryptoError.invalidSM2Identity }
        guard identity.count <= 8191, !identity.contains(0) else { throw CryptoError.invalidSM2Identity }
        let payload = try signingPayload(input, scheme: scheme)
        var signature = try provider(for: key.descriptor, scheme: scheme).sign(
            payload: payload, privateKey: key.exportRawRepresentation(), descriptor: key.descriptor,
            scheme: scheme,
            sm2Identity: identity)
        let expected =
            (scheme.algorithm == .ethereum || scheme.algorithm == .ecdsa && key.descriptor.curve == .secp256k1)
            ? 65 : key.descriptor.curve.scalarByteCount * 2
        guard signature.count == expected else { throw CryptoError.backendFailure }
        if scheme == .sm3SM2 { signature = identity + Data([0]) + signature }
        return try Signature(scheme: scheme, payload: signature)
    }

    func verify(_ signature: Signature, input: SigningInput, key: PublicKey) throws -> Bool {
        guard canUse(signature.scheme, with: key.descriptor) else { return false }
        // Matches ontology-crypto Verify's explicit empty-message policy.
        if case .message(let message) = input, message.isEmpty { return false }
        let payload = try signingPayload(input, scheme: signature.scheme)
        let identity = signature.sm2Identity ?? Data()
        let bytes =
            signature.scheme == .sm3SM2 ? Data(signature.payload.dropFirst(identity.count + 1)) : signature.payload
        let expected =
            (signature.scheme.algorithm == .ethereum
                || signature.scheme.algorithm == .ecdsa && key.descriptor.curve == .secp256k1)
            ? 65 : key.descriptor.curve.scalarByteCount * 2
        guard bytes.count == expected else { return false }
        return try provider(for: key.descriptor, scheme: signature.scheme).verify(
            payload: payload, signature: bytes, publicKey: key.rawRepresentation, descriptor: key.descriptor,
            scheme: signature.scheme,
            sm2Identity: signature.sm2Identity ?? Data())
    }

    private func canUse(_ scheme: SignatureScheme, with key: KeyDescriptor) -> Bool {
        switch key.algorithm {
        case .ecdsa, .sm2: return scheme.algorithm == .ecdsa || scheme.algorithm == .sm2
        case .eddsa: return scheme == .ed25519
        case .ethereum: return scheme == .keccak256ECDSA
        }
    }

    private func signingPayload(_ input: SigningInput, scheme: SignatureScheme) throws -> Data {
        switch input {
        case .ethereumDigest(let digest):
            guard scheme == .keccak256ECDSA, digest.count == 32 else { throw CryptoError.invalidDigest }
            return digest
        case .message(let message):
            if scheme == .ed25519 || scheme == .sm3SM2 { return message }
            return try digest(message, algorithm: scheme.digestAlgorithm)
        }
    }
}
