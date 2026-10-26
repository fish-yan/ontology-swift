import Foundation

public enum CryptoError: Error, Equatable, Sendable {
    case invalidKeyEncoding
    case invalidWIF
    case invalidMultisignature
    case invalidMnemonic
    case invalidEntropy
    case invalidDerivationPath
    case invalidDerivedKey
    case invalidExtendedKey
    case invalidScryptParameters
    case resourceLimitExceeded
    case invalidProtectedKey
    case invalidPassword
    case decryptionFailed
    case invalidAccountMetadata
    case derivationDepthExceeded
    case invalidPrivateKey
    case invalidPublicKey
    case invalidSignature
    case invalidScheme
    case invalidDigest
    case invalidSM2Identity
    case incompatibleScheme
    case unsupportedKey
    case unsupportedOperation
    case unsupportedDigest
    case backendFailure
}

public enum KeyAlgorithm: UInt8, Sendable {
    case ecdsa = 0x12
    case sm2 = 0x13
    case eddsa = 0x14
    case ethereum = 0x15
}

public enum KeyCurve: UInt8, Sendable, CaseIterable {
    case p224 = 1
    case p256 = 2
    case p384 = 3
    case p521 = 4
    case secp256k1 = 5
    case sm2 = 20
    case ed25519 = 25

    public var scalarByteCount: Int {
        switch self {
        case .p224: 28
        case .p384: 48
        case .p521: 66
        default: 32
        }
    }
}

public struct KeyDescriptor: Hashable, Sendable {
    public let algorithm: KeyAlgorithm
    public let curve: KeyCurve

    public init(algorithm: KeyAlgorithm, curve: KeyCurve) throws {
        let valid: Bool
        switch algorithm {
        case .ecdsa, .sm2: valid = curve != .ed25519
        case .eddsa: valid = curve == .ed25519
        case .ethereum: valid = curve == .secp256k1
        }
        guard valid else { throw CryptoError.invalidKeyEncoding }
        self.algorithm = algorithm
        self.curve = curve
    }

    private init(knownAlgorithm: KeyAlgorithm, curve: KeyCurve) {
        algorithm = knownAlgorithm
        self.curve = curve
    }

    public static let p224 = Self(knownAlgorithm: .ecdsa, curve: .p224)
    public static let p256 = Self(knownAlgorithm: .ecdsa, curve: .p256)
    public static let p384 = Self(knownAlgorithm: .ecdsa, curve: .p384)
    public static let p521 = Self(knownAlgorithm: .ecdsa, curve: .p521)
    public static let secp256k1 = Self(knownAlgorithm: .ecdsa, curve: .secp256k1)
    public static let sm2 = Self(knownAlgorithm: .sm2, curve: .sm2)
    public static let ed25519 = Self(knownAlgorithm: .eddsa, curve: .ed25519)
    public static let ethereum = Self(knownAlgorithm: .ethereum, curve: .secp256k1)

    public var defaultScheme: SignatureScheme {
        switch algorithm {
        case .sm2: return .sm3SM2
        case .eddsa: return .ed25519
        case .ethereum: return .keccak256ECDSA
        case .ecdsa:
            switch curve {
            case .p224: return .sha224ECDSA
            case .p384: return .sha384ECDSA
            case .p521: return .sha512ECDSA
            default: return .sha256ECDSA
            }
        }
    }
}

public enum DigestAlgorithm: Sendable {
    case sha224, sha256, sha384, sha512
    case sha3With224Bits, sha3With256Bits, sha3With384Bits, sha3With512Bits
    case ripemd160, sm3, keccak256

    public var byteCount: Int {
        switch self {
        case .ripemd160: 20
        case .sha224, .sha3With224Bits: 28
        case .sha384, .sha3With384Bits: 48
        case .sha512, .sha3With512Bits: 64
        default: 32
        }
    }
}

public enum SignatureScheme: UInt8, Sendable, CaseIterable {
    case sha224ECDSA = 0
    case sha256ECDSA = 1
    case sha384ECDSA = 2
    case sha512ECDSA = 3
    case sha3With224BitsECDSA = 4
    case sha3With256BitsECDSA = 5
    case sha3With384BitsECDSA = 6
    case sha3With512BitsECDSA = 7
    case ripemd160ECDSA = 8
    case sm3SM2 = 9
    case ed25519 = 10
    case keccak256ECDSA = 11

    public var goName: String {
        switch self {
        case .sha224ECDSA: "SHA224withECDSA"
        case .sha256ECDSA: "SHA256withECDSA"
        case .sha384ECDSA: "SHA384withECDSA"
        case .sha512ECDSA: "SHA512withECDSA"
        case .sha3With224BitsECDSA: "SHA3-224withECDSA"
        case .sha3With256BitsECDSA: "SHA3-256withECDSA"
        case .sha3With384BitsECDSA: "SHA3-384withECDSA"
        case .sha3With512BitsECDSA: "SHA3-512withECDSA"
        case .ripemd160ECDSA: "RIPEMD160withECDSA"
        case .sm3SM2: "SM3withSM2"
        case .ed25519: "SHA512withEdDSA"
        case .keccak256ECDSA: "KECCAK256WithECDSA"
        }
    }

    public init(goName: String) throws {
        guard let scheme = Self.allCases.first(where: { $0.goName.caseInsensitiveCompare(goName) == .orderedSame })
        else {
            throw CryptoError.invalidScheme
        }
        self = scheme
    }

    public var algorithm: KeyAlgorithm {
        switch self {
        case .sm3SM2: .sm2
        case .ed25519: .eddsa
        case .keccak256ECDSA: .ethereum
        default: .ecdsa
        }
    }

    public var digestAlgorithm: DigestAlgorithm {
        switch self {
        case .sha224ECDSA: .sha224
        case .sha256ECDSA: .sha256
        case .sha384ECDSA: .sha384
        case .sha512ECDSA, .ed25519: .sha512
        case .sha3With224BitsECDSA: .sha3With224Bits
        case .sha3With256BitsECDSA: .sha3With256Bits
        case .sha3With384BitsECDSA: .sha3With384Bits
        case .sha3With512BitsECDSA: .sha3With512Bits
        case .ripemd160ECDSA: .ripemd160
        case .sm3SM2: .sm3
        case .keccak256ECDSA: .keccak256
        }
    }
}

public enum SigningInput: Sendable {
    case message(Data)
    /// Ethereum's already-computed 32-byte digest; no additional hash is applied.
    case ethereumDigest(Data)
}
