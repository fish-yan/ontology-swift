import Foundation
import OntCore

extension PrivateKey {
    /// Ontology WIF is compressed ECDSA P-256, despite sharing Bitcoin's
    /// version byte. A WIF value does not identify its elliptic curve.
    public init(wif: String, context: CryptoContext = CryptoContext()) throws {
        let payload: Data
        do {
            payload = try Base58Check.decode(wif, maximumCharacters: 52)
        } catch {
            throw CryptoError.invalidWIF
        }
        guard payload.count == 34, payload.first == 0x80, payload.last == 0x01 else {
            throw CryptoError.invalidWIF
        }
        try self.init(rawRepresentation: Data(payload.dropFirst().dropLast()), descriptor: .p256, context: context)
    }

    /// Explicitly exports plaintext private key material. Only Go's ECDSA
    /// P-256 WIF variant is supported; other descriptors cannot be inferred.
    public func exportWIF() throws -> String {
        guard descriptor == .p256 else { throw CryptoError.unsupportedKey }
        return Base58Check.encode(Data([0x80]) + exportRawRepresentation() + Data([0x01]))
    }
}
