import Foundation
import OntCore

/// Untrusted witness bytes. Their presence does not imply valid authorization.
public struct RawTransactionWitness: Sendable, Equatable {
    public let invocationScript: Data
    public let verificationScript: Data

    public init(invocationScript: Data, verificationScript: Data) throws {
        guard invocationScript.count <= 1024 * 1024, verificationScript.count <= 1024 * 1024 else {
            throw EncodingError.limitExceeded
        }
        self.invocationScript = invocationScript
        self.verificationScript = verificationScript
    }
}

/// The typed standard Ontology wire envelope, without authentication. Ethereum
/// envelopes remain available through RawTransaction's separate opaque path.
public struct TransactionEnvelope: Sendable, Equatable {
    public let draft: TransactionDraft
    public let witnesses: [RawTransactionWitness]
    public let serialized: Data
    public var hash: Hash256 { draft.hash }

    public init(draft: TransactionDraft, witnesses: [RawTransactionWitness] = []) throws {
        guard witnesses.count <= 16 else { throw TransactionError.tooManyWitnesses }
        var writer = BinaryWriter()
        writer.writeBytes(draft.unsignedBytes)
        writer.writeVarUInt(UInt64(witnesses.count))
        for witness in witnesses {
            for script in [witness.invocationScript, witness.verificationScript] {
                var prefix = BinaryWriter()
                prefix.writeVarUInt(UInt64(script.count))
                let remaining = 1024 * 1024 - writer.data.count
                guard prefix.data.count <= remaining, script.count <= remaining - prefix.data.count else {
                    throw EncodingError.limitExceeded
                }
                writer.writeBytes(prefix.data)
                writer.writeBytes(script)
            }
        }
        guard writer.data.count <= 1024 * 1024 else { throw EncodingError.limitExceeded }
        self.draft = draft
        self.witnesses = witnesses
        serialized = writer.data
    }

    public init(serialized: Data, limits: DecodingLimits? = nil) throws {
        guard serialized.count <= 1024 * 1024 else { throw EncodingError.limitExceeded }
        var reader = try BinaryReader(data: serialized, limits: limits)
        let draft = try TransactionDraft(reader: &reader)
        let count = try reader.readVarUInt(maximum: UInt64(min(16, reader.limits.maximumCollectionCount)))
        var witnesses: [RawTransactionWitness] = []
        for _ in 0..<count {
            witnesses.append(
                try RawTransactionWitness(
                    invocationScript: reader.readVarBytes(), verificationScript: reader.readVarBytes()))
        }
        try reader.requireEnd()
        try self.init(draft: draft, witnesses: witnesses)
    }
}
