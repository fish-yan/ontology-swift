import Foundation
import OntCore

public struct PublicKey: Sendable, Hashable, CustomStringConvertible, CustomReflectable {
    public let descriptor: KeyDescriptor
    public let rawRepresentation: Data
    private let context: CryptoContext

    public init(rawRepresentation: Data, descriptor: KeyDescriptor = .p256, context: CryptoContext = CryptoContext())
        throws
    {
        if descriptor.algorithm == .eddsa {
            guard rawRepresentation.count == 32 else { throw CryptoError.invalidPublicKey }
        } else {
            let size = descriptor.curve.scalarByteCount
            let compressed = rawRepresentation.count == size + 1 && [2, 3].contains(rawRepresentation.first)
            let uncompressed = rawRepresentation.count == size * 2 + 1 && rawRepresentation.first == 4
            guard compressed || uncompressed else { throw CryptoError.invalidPublicKey }
        }
        let normalized = try context.provider(for: descriptor).normalizePublicKey(
            rawRepresentation, descriptor: descriptor)
        let expected =
            descriptor.algorithm == .eddsa
            ? 32 : descriptor.algorithm == .ethereum ? 65 : descriptor.curve.scalarByteCount + 1
        guard normalized.count == expected else { throw CryptoError.backendFailure }
        self.rawRepresentation = normalized
        self.descriptor = descriptor
        self.context = context
    }

    public init(serialized: Data, context: CryptoContext = CryptoContext()) throws {
        guard serialized.count > 3, serialized.count <= 135, let first = serialized.first else {
            throw CryptoError.invalidKeyEncoding
        }
        if [2, 3, 4].contains(first) {
            try self.init(rawRepresentation: serialized, descriptor: .p256, context: context)
            return
        }
        guard let algorithm = KeyAlgorithm(rawValue: first) else { throw CryptoError.invalidKeyEncoding }
        if algorithm == .ethereum {
            guard serialized.count == 66, serialized.dropFirst().first == 4 else {
                throw CryptoError.invalidKeyEncoding
            }
            try self.init(rawRepresentation: Data(serialized.dropFirst()), descriptor: .ethereum, context: context)
            return
        }
        let bytes = Array(serialized)
        guard let curve = KeyCurve(rawValue: bytes[1]) else { throw CryptoError.invalidKeyEncoding }
        try self.init(
            rawRepresentation: Data(bytes.dropFirst(2)),
            descriptor: KeyDescriptor(algorithm: algorithm, curve: curve), context: context)
    }

    public var serialized: Data {
        if descriptor == .p256 { return rawRepresentation }
        if descriptor.algorithm == .ethereum { return Data([KeyAlgorithm.ethereum.rawValue]) + rawRepresentation }
        return Data([descriptor.algorithm.rawValue, descriptor.curve.rawValue]) + rawRepresentation
    }

    public func uncompressedRepresentation() throws -> Data {
        let bytes = try context.provider(for: descriptor).uncompressedPublicKey(
            rawRepresentation, descriptor: descriptor)
        let expected = descriptor.algorithm == .eddsa ? 32 : descriptor.curve.scalarByteCount * 2 + 1
        guard bytes.count == expected, descriptor.algorithm == .eddsa || bytes.first == 4 else {
            throw CryptoError.backendFailure
        }
        return bytes
    }

    public func address() throws -> Address {
        if descriptor == .ethereum {
            // Go stores the Ethereum address bytes directly in common.Address.
            let digest = Hashing.keccak256(Data(rawRepresentation.dropFirst())).wireBytes
            // The key invariant fixes this suffix at exactly 20 bytes.
            return try Address(wireBytes: Data(digest.suffix(20)))
        }
        return VerificationScript(publicKey: self).address
    }

    /// Go orders EC keys by algorithm, curve, X, then full Y (not its parity).
    public static func sorted(_ keys: [PublicKey]) throws -> [PublicKey] {
        let records = try keys.map { key -> (key: PublicKey, ordering: Data) in
            let coordinates = try key.uncompressedRepresentation()
            let prefix = Data([key.descriptor.algorithm.rawValue])
            if key.descriptor.algorithm == .eddsa { return (key, prefix + coordinates) }
            let curve = key.descriptor.algorithm == .ethereum ? Data() : Data([key.descriptor.curve.rawValue])
            return (key, prefix + curve + coordinates.dropFirst())
        }
        return records.sorted { $0.ordering.lexicographicallyPrecedes($1.ordering) }.map(\.key)
    }

    public func verify(_ signature: Signature, for input: SigningInput) throws -> Bool {
        try context.verify(signature, input: input, key: self)
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.descriptor == rhs.descriptor && lhs.rawRepresentation == rhs.rawRepresentation
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(descriptor)
        hasher.combine(rawRepresentation)
    }

    public var description: String { "PublicKey(\(Hex.encode(serialized)))" }
    public var customMirror: Mirror { Mirror(self, children: ["descriptor": descriptor, "serialized": serialized]) }
}

/// Plaintext key material is held only by explicitly created values. Exporting is
/// explicit; descriptions and mirrors redact the secret. Copies are not guaranteed
/// to be physically zeroed by Swift's memory model.
public struct PrivateKey: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public let descriptor: KeyDescriptor
    public let publicKey: PublicKey
    private let rawBytes: Data
    private let context: CryptoContext

    public init(rawRepresentation: Data, descriptor: KeyDescriptor = .p256, context: CryptoContext = CryptoContext())
        throws
    {
        guard rawRepresentation.count == descriptor.curve.scalarByteCount else { throw CryptoError.invalidPrivateKey }
        let publicBytes = try context.provider(for: descriptor).publicKey(
            for: rawRepresentation, descriptor: descriptor)
        publicKey = try PublicKey(rawRepresentation: publicBytes, descriptor: descriptor, context: context)
        self.descriptor = descriptor
        rawBytes = rawRepresentation
        self.context = context
    }

    public static func generate(descriptor: KeyDescriptor = .p256, context: CryptoContext = CryptoContext()) throws
        -> Self
    {
        let data = try context.provider(for: descriptor).generatePrivateKey(for: descriptor)
        return try Self(rawRepresentation: data, descriptor: descriptor, context: context)
    }

    public init(serialized: Data, context: CryptoContext = CryptoContext()) throws {
        guard serialized.count >= 2, serialized.count <= 512 else { throw CryptoError.invalidKeyEncoding }
        let bytes = Array(serialized)
        guard let algorithm = KeyAlgorithm(rawValue: bytes[0]) else {
            throw CryptoError.invalidKeyEncoding
        }
        if algorithm == .ethereum {
            guard bytes.count == 33 else { throw CryptoError.invalidKeyEncoding }
            try self.init(rawRepresentation: Data(bytes.dropFirst()), descriptor: .ethereum, context: context)
            return
        }
        guard let curve = KeyCurve(rawValue: bytes[1]) else { throw CryptoError.invalidKeyEncoding }
        let descriptor = try KeyDescriptor(algorithm: algorithm, curve: curve)
        let size = curve.scalarByteCount
        if algorithm == .eddsa {
            guard bytes.count == 66 else { throw CryptoError.invalidKeyEncoding }
            try self.init(rawRepresentation: Data(bytes[2..<34]), descriptor: descriptor, context: context)
            guard publicKey.rawRepresentation == Data(bytes[34..<66]) else { throw CryptoError.invalidPrivateKey }
            return
        }
        guard bytes.count > 2 + size else { throw CryptoError.invalidKeyEncoding }
        try self.init(rawRepresentation: Data(bytes[2..<(2 + size)]), descriptor: descriptor, context: context)
        let supplied = try PublicKey(
            rawRepresentation: Data(bytes.dropFirst(2 + size)), descriptor: descriptor, context: context)
        guard publicKey == supplied else { throw CryptoError.invalidPrivateKey }
    }

    public func exportRawRepresentation() -> Data { rawBytes }

    public func exportSerialized() -> Data {
        if descriptor.algorithm == .ethereum { return Data([KeyAlgorithm.ethereum.rawValue]) + rawBytes }
        return Data([descriptor.algorithm.rawValue, descriptor.curve.rawValue]) + rawBytes + publicKey.rawRepresentation
    }

    public func sign(_ input: SigningInput, scheme: SignatureScheme? = nil, sm2Identity: Data = Data()) throws
        -> Signature
    {
        try context.sign(input, key: self, scheme: scheme ?? descriptor.defaultScheme, identity: sm2Identity)
    }

    public var description: String { "PrivateKey(\(descriptor.algorithm), \(descriptor.curve), redacted)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["descriptor": descriptor, "publicKey": publicKey]) }
}
