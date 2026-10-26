import Foundation
import OntCore
import OntCrypto

/// A structurally parsed witness. Cryptographic validity is checked against
/// a specific frozen signing hash, never inferred merely from parsing.
public struct TransactionWitness: Sendable, Equatable {
    public let verification: VerificationProgram
    public let signatures: [Signature]
    public let raw: RawTransactionWitness

    public init(verification: VerificationProgram, signatures: [Signature]) throws {
        guard signatures.count <= verification.publicKeys.count else {
            throw TransactionError.invalidTransactionSignature
        }
        guard Set(signatures.map(\.serialized)).count == signatures.count else {
            throw TransactionError.duplicateSignature
        }
        var script = try NeoScriptBuilder(encoding: .program)
        for signature in signatures { try script.pushBytes(signature.serialized) }
        self.verification = verification
        self.signatures = signatures
        raw = try RawTransactionWitness(invocationScript: script.bytes, verificationScript: verification.serialized)
    }

    public init(raw: RawTransactionWitness, context: CryptoContext = CryptoContext()) throws {
        let verification = try VerificationProgram(serialized: raw.verificationScript, context: context)
        var reader = try WitnessScriptReader(raw.invocationScript)
        var signatures: [Signature] = []
        while !reader.isAtEnd {
            guard signatures.count < verification.publicKeys.count else {
                throw TransactionError.invalidTransactionSignature
            }
            signatures.append(try Signature(serialized: reader.readPush()))
        }
        guard Set(signatures.map(\.serialized)).count == signatures.count else {
            throw TransactionError.duplicateSignature
        }
        self.verification = verification
        self.signatures = signatures
        self.raw = raw
    }

    /// Validate every provided signature, including signatures beyond m.
    /// Repeated normalized keys cannot count twice toward a threshold.
    public func verifiedKeys(signingHash: Hash256) throws -> [PublicKey] {
        var used: Set<PublicKey> = []
        var matched: [PublicKey] = []
        for signature in signatures {
            var key: PublicKey?
            for candidate in verification.publicKeys
            where !used.contains(candidate) && candidate.descriptor.canSign(with: signature.scheme) {
                if try candidate.verify(signature, for: Self.input(for: signature.scheme, hash: signingHash)) {
                    key = candidate
                    break
                }
            }
            guard let key else { throw TransactionError.invalidTransactionSignature }
            used.insert(key)
            matched.append(key)
        }
        return matched
    }

    static func input(for scheme: SignatureScheme, hash: Hash256) -> SigningInput {
        scheme == .keccak256ECDSA ? .ethereumDigest(hash.wireBytes) : .message(hash.wireBytes)
    }
}
