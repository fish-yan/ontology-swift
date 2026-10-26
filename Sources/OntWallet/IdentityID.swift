import Foundation
import OntCore
import OntCrypto
import Security

public enum IdentityIDError: Error, Equatable, Sendable {
    case invalidEncoding
}

/// Ontology's did:ont identifier. Its digest is RIPEMD160(nonce), distinct
/// from the SHA256 + RIPEMD160 construction used for account addresses.
public struct IdentityID: Hashable, Sendable, CustomStringConvertible {
    public static let scheme = "did"
    public static let method = "ont"
    public static let version: UInt8 = 0x41
    public let rawValue: String

    public init(_ rawValue: String) throws {
        guard rawValue.hasPrefix("did:ont:") else { throw IdentityIDError.invalidEncoding }
        do {
            let payload = try Base58Check.decode(String(rawValue.dropFirst(8)), maximumCharacters: 35)
            guard payload.count == 21, payload.first == Self.version else { throw IdentityIDError.invalidEncoding }
        } catch {
            throw IdentityIDError.invalidEncoding
        }
        self.rawValue = rawValue
    }

    /// Preserves Go CreateID semantics for arbitrary nonce bytes, including empty.
    public init(nonce: Data) {
        rawValue = "did:ont:" + Base58Check.encode(Data([Self.version]) + Hashing.ripemd160(nonce))
    }

    public static func generate() throws -> Self {
        var nonce = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, nonce.count, &nonce) == errSecSuccess else {
            throw CryptoError.backendFailure
        }
        return Self(nonce: Data(nonce))
    }

    public var description: String { rawValue }
}
