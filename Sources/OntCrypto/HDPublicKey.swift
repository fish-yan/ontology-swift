import CryptoKit
import Foundation
import OntCore

/// P256 public HD node. Child derivation requires a P256PublicKeyTweakProvider;
/// importing, inspecting and verifying the public key use the native backend.
public struct HDPublicKey: Sendable, CustomStringConvertible, CustomReflectable {
    public let publicKey: PublicKey
    public let depth: UInt8
    public let childIndex: UInt32
    public let parentFingerprint: Data
    private let chainCode: Data
    private let context: CryptoContext

    public init(extendedPublicKey: String, context: CryptoContext = CryptoContext()) throws {
        let bytes: Data
        do { bytes = try Base58Check.decode(extendedPublicKey, maximumCharacters: 112) } catch {
            throw CryptoError.invalidExtendedKey
        }
        guard bytes.count == 78, bytes.prefix(4) == Data([4, 0x88, 0xb2, 0x1e]), [2, 3].contains(bytes[45]) else {
            throw CryptoError.invalidExtendedKey
        }
        let depth = bytes[4]
        let fingerprint = Data(bytes[5..<9])
        let index = bytes[9..<13].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard depth != 0 || fingerprint == Data(repeating: 0, count: 4) && index == 0 else {
            throw CryptoError.invalidExtendedKey
        }
        try self.init(
            publicKey: PublicKey(rawRepresentation: Data(bytes[45..<78])),
            chainCode: Data(bytes[13..<45]), depth: depth, childIndex: index,
            parentFingerprint: fingerprint, context: context)
    }

    public func child(at index: UInt32) throws -> Self {
        guard index < 0x8000_0000 else { throw CryptoError.invalidDerivationPath }
        guard depth < 255 else { throw CryptoError.derivationDepthExceeded }
        let input = publicKey.rawRepresentation + Self.bigEndian(index)
        let intermediary = Data(HMAC<SHA512>.authenticationCode(for: input, using: SymmetricKey(data: chainCode)))
        return try child(at: index, intermediary: intermediary)
    }

    func child(at index: UInt32, intermediary: Data) throws -> Self {
        guard index < 0x8000_0000 else { throw CryptoError.invalidDerivationPath }
        guard depth < 255 else { throw CryptoError.derivationDepthExceeded }
        guard intermediary.count == 64 else { throw CryptoError.invalidDerivedKey }
        let bytes = try context.addingP256Tweak(Data(intermediary.prefix(32)), to: publicKey.rawRepresentation)
        let publicKey = try PublicKey(rawRepresentation: bytes)
        return try Self(
            publicKey: publicKey, chainCode: Data(intermediary.suffix(32)), depth: depth + 1,
            childIndex: index,
            parentFingerprint: Data(Hashing.ripemd160(Hashing.sha256(self.publicKey.rawRepresentation)).prefix(4)),
            context: context)
    }

    /// Applies indices relative to this node. Hardened public derivation is rejected.
    public func derived(at path: HDPath) throws -> Self {
        guard path.indices.count <= 255 - Int(depth) else { throw CryptoError.derivationDepthExceeded }
        return try path.indices.reduce(self) { try $0.child(at: $1) }
    }

    public func exportChainCode() -> Data { chainCode }
    public var extendedPublicKey: String {
        Base58Check.encode(
            Data([4, 0x88, 0xb2, 0x1e, depth]) + parentFingerprint + Self.bigEndian(childIndex) + chainCode
                + publicKey.rawRepresentation)
    }
    public var description: String { "HDPublicKey(depth: \(depth))" }
    public var customMirror: Mirror { Mirror(self, children: ["depth": depth, "publicKey": publicKey]) }

    private init(
        publicKey: PublicKey, chainCode: Data, depth: UInt8, childIndex: UInt32,
        parentFingerprint: Data, context: CryptoContext
    ) throws {
        guard publicKey.descriptor == .p256, chainCode.count == 32, parentFingerprint.count == 4 else {
            throw CryptoError.invalidExtendedKey
        }
        self.publicKey = publicKey
        self.chainCode = chainCode
        self.depth = depth
        self.childIndex = childIndex
        self.parentFingerprint = parentFingerprint
        self.context = context
    }

    private static func bigEndian(_ index: UInt32) -> Data {
        Data([24, 16, 8, 0].map { UInt8(truncatingIfNeeded: index >> $0) })
    }
}

extension HDPrivateKey {
    public func publicNode(context: CryptoContext = CryptoContext()) throws -> HDPublicKey {
        try HDPublicKey(extendedPublicKey: extendedPublicKey, context: context)
    }
}
