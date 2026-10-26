import BigInt
import CryptoKit
import Foundation
import OntCore

/// Ontology's P256 BIP32 fork, not a Bitcoin secp256k1 extended key.
/// Its Go-compatible xprv/xpub version bytes do not identify the actual curve.
public struct HDPrivateKey: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public let depth: UInt8
    public let childIndex: UInt32
    public let parentFingerprint: Data
    public let publicKey: PublicKey
    private let scalar: Data
    private let chainCode: Data

    public init(seed: Data) throws {
        let digest = Self.hmac(seed, key: Data("Nist256p1 seed".utf8))
        try self.init(
            scalar: Data(digest.prefix(32)), chainCode: Data(digest.suffix(32)), depth: 0,
            childIndex: 0, parentFingerprint: Data(repeating: 0, count: 4))
    }

    public init(mnemonic: Mnemonic, passphrase: String = "") throws {
        try self.init(seed: mnemonic.exportSeed(passphrase: passphrase))
    }

    public init(extendedPrivateKey: String) throws {
        let data: Data
        do { data = try Base58Check.decode(extendedPrivateKey, maximumCharacters: 112) } catch {
            throw CryptoError.invalidExtendedKey
        }
        guard data.count == 78, data.prefix(4) == Data([4, 0x88, 0xad, 0xe4]), data[45] == 0 else {
            throw CryptoError.invalidExtendedKey
        }
        let depth = data[4]
        let fingerprint = Data(data[5..<9])
        let index = data[9..<13].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard depth != 0 || fingerprint == Data(repeating: 0, count: 4) && index == 0 else {
            throw CryptoError.invalidExtendedKey
        }
        try self.init(
            scalar: Data(data[46..<78]), chainCode: Data(data[13..<45]), depth: depth,
            childIndex: index, parentFingerprint: fingerprint)
    }

    public static func ontology(mnemonic: Mnemonic, index: UInt32 = 0) throws -> Self {
        try Self(mnemonic: mnemonic).derived(at: .ontology(index: index))
    }

    /// Exact SDK recovery compatibility: Go hashes any nonempty raw phrase,
    /// with an empty passphrase and without checksum or whitespace normalization.
    public static func ontology(goMnemonic phrase: String, index: UInt32 = 0) throws -> Self {
        guard !phrase.isEmpty else { throw CryptoError.invalidMnemonic }
        return try Self(seed: Mnemonic.goSeed(phrase: phrase)).derived(at: .ontology(index: index))
    }

    public func child(at index: UInt32) throws -> Self {
        let input =
            (index >= 0x8000_0000 ? Data([0]) + scalar : publicKey.rawRepresentation)
            + Self.bigEndian(index)
        return try child(at: index, intermediary: Self.hmac(input, key: chainCode))
    }

    /// Applies the path's child indices to this node, matching Go's master-key
    /// entry point even when the caller supplies an already-derived parent.
    public func derived(at path: HDPath) throws -> Self {
        guard path.indices.count <= 255 - Int(depth) else { throw CryptoError.derivationDepthExceeded }
        return try path.indices.reduce(self) { try $0.child(at: $1) }
    }

    // Go adds IL modulo N before validating the resulting scalar. In particular
    // it does not retry/skip indices when IL >= N, unlike standard BIP32.
    func child(at index: UInt32, intermediary: Data) throws -> Self {
        guard depth < 255 else { throw CryptoError.derivationDepthExceeded }
        guard intermediary.count == 64 else { throw CryptoError.invalidDerivedKey }
        let order = BigUInt(Data(try Hex.decode("ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551")))
        let child = (BigUInt(intermediary.prefix(32)) + BigUInt(scalar)) % order
        guard child != 0 else { throw CryptoError.invalidDerivedKey }
        let bytes = child.serialize()
        return try Self(
            scalar: Data(repeating: 0, count: 32 - bytes.count) + bytes,
            chainCode: Data(intermediary.suffix(32)), depth: depth + 1, childIndex: index,
            parentFingerprint: Data(Hashing.ripemd160(Hashing.sha256(publicKey.rawRepresentation)).prefix(4)))
    }

    public func exportPrivateKey() throws -> PrivateKey { try PrivateKey(rawRepresentation: scalar) }
    public func exportChainCode() -> Data { chainCode }
    public func exportExtendedPrivateKey() -> String {
        Base58Check.encode(serializedHeader(version: Data([4, 0x88, 0xad, 0xe4])) + Data([0]) + scalar)
    }
    public var extendedPublicKey: String {
        Base58Check.encode(serializedHeader(version: Data([4, 0x88, 0xb2, 0x1e])) + publicKey.rawRepresentation)
    }

    public var description: String { "HDPrivateKey(depth: \(depth), redacted)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["depth": depth, "publicKey": publicKey]) }

    private init(scalar: Data, chainCode: Data, depth: UInt8, childIndex: UInt32, parentFingerprint: Data) throws {
        do { publicKey = try PrivateKey(rawRepresentation: scalar).publicKey } catch {
            throw CryptoError.invalidDerivedKey
        }
        self.scalar = scalar
        self.chainCode = chainCode
        self.depth = depth
        self.childIndex = childIndex
        self.parentFingerprint = parentFingerprint
    }

    private func serializedHeader(version: Data) -> Data {
        version + Data([depth]) + parentFingerprint + Self.bigEndian(childIndex) + chainCode
    }
    private static func bigEndian(_ index: UInt32) -> Data {
        Data([24, 16, 8, 0].map { UInt8(truncatingIfNeeded: index >> $0) })
    }
    private static func hmac(_ data: Data, key: Data) -> Data {
        Data(HMAC<SHA512>.authenticationCode(for: data, using: SymmetricKey(data: key)))
    }
}
