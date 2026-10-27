import Foundation
import OntContracts
import OntCore
import OntCrypto

public enum CredentialKeyError: Error, Sendable, Equatable {
    case invalidIdentity
    case invalidVerificationMethod
    case duplicateVerificationMethod
    case keyNotFound
    case ambiguousPublicKey
    case keyTypeMismatch
    case invalidKeyList
    case limitExceeded
    case unsupportedKeyType(String)
}

/// Results are trusted only to the extent that the caller trusts this resolver
/// or its node. A key lookup is not a state-root or consensus proof.
public protocol CredentialKeyResolver: Sendable {
    func publicKeys(for identity: String) async throws -> [CredentialVerificationKey]
}

public struct ONTIDCredentialKeyResolver: CredentialKeyResolver {
    public let contract: ONTIDContract
    private let limits: JSONLimits?

    public init(contract: ONTIDContract, limits: JSONLimits? = nil) {
        self.contract = contract
        self.limits = limits
    }

    public func publicKeys(for identity: String) async throws -> [CredentialVerificationKey] {
        try Task.checkCancellation()
        let value = try await contract.queryJSON(.publicKeys(identity: Data(identity.utf8)), limits: limits)
        try Task.checkCancellation()
        if value == .null { return [] }
        guard let array = value.arrayValue else { throw CredentialKeyError.invalidKeyList }
        return try array.map {
            guard $0 != .null else { throw CredentialKeyError.invalidKeyList }
            return try CredentialVerificationKey(jsonValue: $0)
        }
    }
}

public struct ResolvedCredentialKey: Sendable {
    public let record: CredentialVerificationKey
    public let publicKey: PublicKey
    /// The actual #keys-N suffix, not the position in a filtered key array.
    public let index: UInt32
}

public struct CredentialKeyDirectory: Sendable {
    private let resolver: any CredentialKeyResolver
    private let context: CryptoContext
    private let limits: JSONLimits
    private let maximumKeys: Int

    public init(
        resolver: any CredentialKeyResolver, context: CryptoContext = CryptoContext(), limits: JSONLimits? = nil,
        maximumKeys: Int = 1024
    ) throws {
        guard maximumKeys >= 0 else { throw CredentialKeyError.limitExceeded }
        self.resolver = resolver
        self.context = context
        self.limits = try limits ?? JSONLimits()
        self.maximumKeys = maximumKeys
    }

    public func records(for identity: String) async throws -> [CredentialVerificationKey] {
        try Task.checkCancellation()
        guard !identity.isEmpty, !identity.utf8.contains(35) else { throw CredentialKeyError.invalidIdentity }
        guard identity.utf8.count <= limits.maximumStringBytes else { throw CredentialKeyError.limitExceeded }
        let records = try await resolver.publicKeys(for: identity)
        try Task.checkCancellation()
        guard records.count <= maximumKeys else { throw CredentialKeyError.limitExceeded }
        _ = try JSONValue.array(records.map(\.jsonValue)).encoded(limits: limits)
        var seen: Set<Data> = []
        for record in records {
            _ = try record.keyIndex(for: identity)
            guard seen.insert(Data(record.id.utf8)).inserted else {
                throw CredentialKeyError.duplicateVerificationMethod
            }
        }
        try Task.checkCancellation()
        return records
    }

    public func key(for identity: String, verificationMethod: String) async throws -> ResolvedCredentialKey {
        let records = try await records(for: identity)
        guard let record = records.first(where: { $0.id.utf8.elementsEqual(verificationMethod.utf8) }) else {
            throw CredentialKeyError.keyNotFound
        }
        return try ResolvedCredentialKey(
            record: record, publicKey: record.publicKey(context: context), index: record.keyIndex(for: identity))
    }

    public func key(for identity: String, publicKey: PublicKey) async throws -> ResolvedCredentialKey {
        let records = try await records(for: identity)
        var matches: [CredentialVerificationKey] = []
        for record in records where CredentialKeyMaterial.matches(type: record.type, descriptor: publicKey.descriptor) {
            // Compare representations of the trusted key rather than decoding
            // unrelated records or requiring their optional crypto providers.
            if try CredentialKeyMaterial.represents(record, publicKey: publicKey) { matches.append(record) }
        }
        guard let record = matches.first else { throw CredentialKeyError.keyNotFound }
        guard matches.count == 1 else { throw CredentialKeyError.ambiguousPublicKey }
        let decoded = try record.publicKey(context: context)
        guard decoded == publicKey else { throw CredentialKeyError.keyTypeMismatch }
        return try ResolvedCredentialKey(
            record: record, publicKey: decoded, index: record.keyIndex(for: identity))
    }
}

extension CredentialVerificationKey {
    public func keyIndex(for identity: String) throws -> UInt32 {
        guard !identity.isEmpty, !identity.utf8.contains(35) else { throw CredentialKeyError.invalidIdentity }
        let prefix = Array((identity + "#keys-").utf8)
        let bytes = Array(id.utf8)
        guard bytes.starts(with: prefix) else { throw CredentialKeyError.invalidVerificationMethod }
        let suffix = bytes.dropFirst(prefix.count)
        guard let first = suffix.first, (49...57).contains(first), suffix.allSatisfy({ (48...57).contains($0) }),
            let index = UInt32(String(decoding: suffix, as: UTF8.self))
        else { throw CredentialKeyError.invalidVerificationMethod }
        return index
    }

    /// ONT ID JSON omits the serialized algorithm/curve header. Legacy resolvers
    /// may supply the full encoding; both forms are bound to the declared type.
    public func publicKey(context: CryptoContext = CryptoContext()) throws -> PublicKey {
        let descriptor = try CredentialKeyMaterial.descriptor(for: type)
        let bytes = try Hex.decode(publicKeyHex, maximumBytes: 135)
        let rawLength = descriptor.algorithm == .eddsa ? 32 : descriptor.curve.scalarByteCount + 1
        let uncompressedLength = descriptor.curve.scalarByteCount * 2 + 1
        if bytes.count == rawLength || descriptor.algorithm != .eddsa && bytes.count == uncompressedLength {
            return try PublicKey(rawRepresentation: bytes, descriptor: descriptor, context: context)
        }
        let key = try PublicKey(serialized: bytes, context: context)
        guard CredentialKeyMaterial.matches(type: type, descriptor: key.descriptor) else {
            throw CredentialKeyError.keyTypeMismatch
        }
        return key
    }
}

enum CredentialKeyMaterial {
    static func represents(_ record: CredentialVerificationKey, publicKey: PublicKey) throws -> Bool {
        guard let bytes = try? Hex.decode(record.publicKeyHex, maximumBytes: 135) else { return false }
        let descriptor = publicKey.descriptor
        let header = Data([descriptor.algorithm.rawValue, descriptor.curve.rawValue])
        if bytes == publicKey.serialized || bytes == header + publicKey.rawRepresentation { return true }
        let defaultCurve = try Self.descriptor(for: record.type) == descriptor
        if defaultCurve && bytes == publicKey.rawRepresentation { return true }
        let length = descriptor.curve.scalarByteCount * 2 + 1
        guard bytes.count == length || bytes.count == length + header.count else { return false }
        let uncompressed = try publicKey.uncompressedRepresentation()
        return bytes == header + uncompressed || defaultCurve && bytes == uncompressed
    }

    static func descriptor(for type: String) throws -> KeyDescriptor {
        switch type {
        case "EcdsaSecp224r1VerificationKey2019": .p224
        case "EcdsaSecp256r1VerificationKey2019": .p256
        case "EcdsaSecp384r1VerificationKey2019": .p384
        case "EcdsaSecp521r1VerificationKey2019": .p521
        case "EcdsaSecp256k1VerificationKey2019": .secp256k1
        case "Ed25519VerificationKey2018": .ed25519
        case "SM2VerificationKey2019": .sm2
        default: throw CredentialKeyError.unsupportedKeyType(type)
        }
    }

    static func matches(type: String, descriptor: KeyDescriptor) -> Bool {
        if type == "SM2VerificationKey2019" { return descriptor.algorithm == .sm2 }
        return (try? Self.descriptor(for: type)) == descriptor
    }
}
