import Foundation
import OntCore

/// An explicitly owned software account. Other TransactionSigner implementations
/// can sign without exposing a private key or constructing this value.
public struct Account: TransactionSigner, CustomStringConvertible, CustomReflectable {
    public let publicKey: PublicKey
    public let address: Address
    public let scheme: SignatureScheme
    private let key: PrivateKey

    public init(privateKey: PrivateKey, scheme: SignatureScheme? = nil) throws {
        let scheme = scheme ?? privateKey.descriptor.defaultScheme
        guard privateKey.descriptor.canSign(with: scheme) else { throw CryptoError.incompatibleScheme }
        publicKey = privateKey.publicKey
        address = try privateKey.publicKey.address()
        self.scheme = scheme
        key = privateKey
    }

    /// The Go raw-private-key account entry point always uses ECDSA P256.
    public init(privateKeyBytes: Data, scheme: SignatureScheme = .sha256ECDSA) throws {
        try self.init(privateKey: PrivateKey(rawRepresentation: privateKeyBytes), scheme: scheme)
    }

    public static func generate(
        scheme: SignatureScheme = .sha256ECDSA,
        context: CryptoContext = CryptoContext()
    ) throws -> Self {
        let descriptor: KeyDescriptor
        switch scheme {
        case .sha224ECDSA, .sha3With224BitsECDSA: descriptor = .p224
        case .sha256ECDSA, .sha3With256BitsECDSA, .ripemd160ECDSA: descriptor = .p256
        case .sha384ECDSA, .sha3With384BitsECDSA: descriptor = .p384
        case .sha512ECDSA, .sha3With512BitsECDSA: descriptor = .p521
        case .sm3SM2: descriptor = .sm2
        case .ed25519: descriptor = .ed25519
        case .keccak256ECDSA: throw CryptoError.unsupportedOperation
        }
        return try Self(privateKey: PrivateKey.generate(descriptor: descriptor, context: context), scheme: scheme)
    }

    public func signature(for input: SigningInput) throws -> Signature { try key.sign(input, scheme: scheme) }

    public func sign(_ input: SigningInput) async throws -> Signature {
        try Task.checkCancellation()
        let signature = try signature(for: input)
        try Task.checkCancellation()
        return signature
    }

    public func exportPrivateKey() -> PrivateKey { key }
    public func makeSigner() -> KeySigner { KeySigner(privateKey: key, scheme: scheme) }
    public var description: String { "Account(\(address), \(scheme.goName))" }
    public var customMirror: Mirror {
        Mirror(self, children: ["address": address, "publicKey": publicKey, "scheme": scheme])
    }
}

extension KeyDescriptor {
    public func canSign(with scheme: SignatureScheme) -> Bool {
        switch algorithm {
        case .ethereum: return scheme == .keccak256ECDSA
        case .eddsa: return scheme == .ed25519
        case .ecdsa, .sm2: return scheme.algorithm == .ecdsa || scheme == .sm3SM2 && curve == .sm2
        }
    }

    public var supportsAccountCreation: Bool {
        switch algorithm {
        case .ecdsa: [.p224, .p256, .p384, .p521].contains(curve)
        case .sm2: curve == .sm2
        case .eddsa: curve == .ed25519
        case .ethereum: false
        }
    }
}

extension SignatureScheme {
    public func supportsAccountCreation(algorithm: KeyAlgorithm) -> Bool {
        switch algorithm {
        case .ecdsa: self.algorithm == .ecdsa
        case .sm2: self == .sm3SM2
        case .eddsa: self == .ed25519
        case .ethereum: false
        }
    }
}

extension KeyAlgorithm {
    /// Name used by the Go account helper, whose factory excludes Ethereum.
    public var accountTypeName: String {
        switch self {
        case .ecdsa: "ECDSA"
        case .sm2: "SM2"
        case .eddsa: "Ed25519"
        case .ethereum: "unknown key type"
        }
    }
}

extension KeyCurve {
    public var name: String {
        switch self {
        case .p224: "P-224"
        case .p256: "P-256"
        case .p384: "P-384"
        case .p521: "P-521"
        case .secp256k1: "secp256k1"
        case .sm2: "sm2p256v1"
        case .ed25519: "ed25519"
        }
    }

    /// Reproduces Go GetCurveName's header-only inspection. The canonical,
    /// headerless P256 encoding has no result; this does not validate a point.
    public static func legacyName(inPublicKeyEncoding bytes: Data) -> String? {
        guard bytes.count >= 2 else { return nil }
        let prefix = Array(bytes.prefix(2))
        if prefix[0] == KeyAlgorithm.eddsa.rawValue { return prefix[1] == KeyCurve.ed25519.rawValue ? "ed25519" : nil }
        guard [KeyAlgorithm.ecdsa.rawValue, KeyAlgorithm.sm2.rawValue].contains(prefix[0]),
            let curve = KeyCurve(rawValue: prefix[1]), curve != .ed25519
        else { return nil }
        return curve.name
    }
}
