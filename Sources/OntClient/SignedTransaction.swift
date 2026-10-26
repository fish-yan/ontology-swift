import Foundation
import OntCore
import OntCrypto

public enum TransactionSigningDomain: UInt32, Sendable {
    case ontology = 0
    case layer2 = 1
}

/// Ledger activation is caller-supplied, not inferred from an offline SDK.
public enum ExtraSignerPolicy: Sendable {
    case declared
    case legacy
}

/// Signatures are always bound to this immutable draft/domain. Missing signers
/// or thresholds are allowed here, but never in a finalized SignedTransaction.
public struct PartiallySignedTransaction: Sendable, Equatable {
    public let draft: TransactionDraft
    public let domain: TransactionSigningDomain
    public let policy: ExtraSignerPolicy
    public let witnesses: [TransactionWitness]
    public let envelope: TransactionEnvelope

    public init(
        draft: TransactionDraft, domain: TransactionSigningDomain = .ontology, policy: ExtraSignerPolicy = .declared,
        witnesses: [TransactionWitness] = []
    ) throws {
        guard witnesses.count <= 16 else { throw TransactionError.tooManyWitnesses }
        guard policy != .legacy || draft.extraSigners.isEmpty else { throw TransactionError.extraSignersNotEnabled }
        let declared = Set([draft.payer] + draft.extraSigners)
        var seen: Set<Address> = []
        let hash = try draft.signingHash(chainID: domain.rawValue)
        for witness in witnesses {
            let address = witness.verification.address
            guard seen.insert(address).inserted else { throw TransactionError.duplicateWitness(address) }
            guard policy != .declared || declared.contains(address) else {
                throw TransactionError.undeclaredSigner(address)
            }
            _ = try witness.verifiedKeys(signingHash: hash)
        }
        envelope = try TransactionEnvelope(draft: draft, witnesses: witnesses.map(\.raw))
        self.draft = draft
        self.domain = domain
        self.policy = policy
        self.witnesses = witnesses
    }

    public init(
        serialized: Data, domain: TransactionSigningDomain = .ontology, policy: ExtraSignerPolicy = .declared,
        context: CryptoContext = CryptoContext(), limits: DecodingLimits? = nil
    ) throws {
        let envelope = try TransactionEnvelope(serialized: serialized, limits: limits)
        try self.init(
            draft: envelope.draft, domain: domain, policy: policy,
            witnesses: envelope.witnesses.map { try TransactionWitness(raw: $0, context: context) })
    }

    public func addingSignature(using signer: any TransactionSigner, for group: VerificationProgram? = nil) async throws
        -> Self
    {
        try Task.checkCancellation()
        let publicKey = try await signer.publicKey
        let scheme = try await signer.scheme
        let group = try group ?? VerificationProgram(publicKey: publicKey)
        guard group.publicKeys.contains(publicKey) else { throw TransactionError.signerNotInGroup }
        guard publicKey.descriptor.canSign(with: scheme) else { throw CryptoError.incompatibleScheme }
        if policy == .declared, !([draft.payer] + draft.extraSigners).contains(group.address) {
            throw TransactionError.undeclaredSigner(group.address)
        }
        let hash = try draft.signingHash(chainID: domain.rawValue)
        let index = witnesses.firstIndex { $0.verification.address == group.address }
        if let index {
            guard witnesses[index].verification.hasSameGroup(as: group) else {
                throw TransactionError.mismatchedSigningContext
            }
            if try witnesses[index].verifiedKeys(signingHash: hash).contains(publicKey) { return self }
        }
        let signature = try await signer.sign(TransactionWitness.input(for: scheme, hash: hash))
        try Task.checkCancellation()
        guard signature.scheme == scheme,
            try publicKey.verify(signature, for: TransactionWitness.input(for: scheme, hash: hash))
        else {
            throw TransactionError.invalidTransactionSignature
        }
        var updated = witnesses
        if let index {
            updated[index] = try TransactionWitness(
                verification: updated[index].verification, signatures: updated[index].signatures + [signature])
        } else {
            updated.append(try TransactionWitness(verification: group, signatures: [signature]))
        }
        return try Self(draft: draft, domain: domain, policy: policy, witnesses: updated)
    }

    public func mergingSignatures(from other: Self) throws -> Self {
        guard draft == other.draft, domain == other.domain, policy == other.policy else {
            throw TransactionError.mismatchedSigningContext
        }
        let hash = try draft.signingHash(chainID: domain.rawValue)
        var updated = witnesses
        for incoming in other.witnesses {
            guard let index = updated.firstIndex(where: { $0.verification.address == incoming.verification.address })
            else {
                updated.append(incoming)
                continue
            }
            guard updated[index].verification.hasSameGroup(as: incoming.verification) else {
                throw TransactionError.mismatchedSigningContext
            }
            var keys = Set(try updated[index].verifiedKeys(signingHash: hash))
            var signatures = updated[index].signatures
            for (signature, key) in zip(incoming.signatures, try incoming.verifiedKeys(signingHash: hash))
            where keys.insert(key).inserted {
                signatures.append(signature)
            }
            if signatures != updated[index].signatures {
                updated[index] = try TransactionWitness(
                    verification: updated[index].verification, signatures: signatures)
            }
        }
        return try Self(draft: draft, domain: domain, policy: policy, witnesses: updated)
    }

    public func finalized() throws -> SignedTransaction { try SignedTransaction(partial: self) }
}

/// Complete cryptographic witness authorization, not VM execution, fee/nonce
/// validation or a promise that a node will accept/broadcast the transaction.
public struct SignedTransaction: Sendable, Equatable {
    public let draft: TransactionDraft
    public let domain: TransactionSigningDomain
    public let policy: ExtraSignerPolicy
    public let witnesses: [TransactionWitness]
    public let serialized: Data
    public var hash: Hash256 { draft.hash }

    public init(partial: PartiallySignedTransaction) throws {
        var actual: Set<Address> = []
        for witness in partial.witnesses {
            guard witness.signatures.count >= witness.verification.threshold else {
                throw TransactionError.insufficientSignatures(
                    required: witness.verification.threshold, actual: witness.signatures.count)
            }
            actual.insert(witness.verification.address)
        }
        let required =
            partial.policy == .declared ? [partial.draft.payer] + partial.draft.extraSigners : [partial.draft.payer]
        for address in required where !actual.contains(address) { throw TransactionError.missingSigner(address) }
        draft = partial.draft
        domain = partial.domain
        policy = partial.policy
        witnesses = partial.witnesses
        serialized = partial.envelope.serialized
    }

    public init(
        serialized: Data, domain: TransactionSigningDomain = .ontology, policy: ExtraSignerPolicy = .declared,
        context: CryptoContext = CryptoContext(), limits: DecodingLimits? = nil
    ) throws {
        try self.init(
            partial: PartiallySignedTransaction(
                serialized: serialized, domain: domain, policy: policy, context: context, limits: limits))
    }
}

extension TransactionDraft {
    /// Matches Go SignAllToTransaction: derive and finalize the complete payer /
    /// extra signer list before the first signature. Duplicate signers are no-op.
    public func signAll(
        using signers: [any TransactionSigner], domain: TransactionSigningDomain = .ontology,
        policy: ExtraSignerPolicy = .declared
    ) async throws -> SignedTransaction {
        try Task.checkCancellation()
        var addresses: [Address] = []
        for signer in signers { addresses.append(try await signer.publicKey.address()) }
        let draft = try settingSignerAddresses(addresses)
        var partial = try PartiallySignedTransaction(draft: draft, domain: domain, policy: policy)
        for signer in signers { partial = try await partial.addingSignature(using: signer) }
        return try partial.finalized()
    }
}
