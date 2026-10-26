import BigInt
import Foundation
import OntCore
import OntCrypto

/// A decoded transaction, including unsigned/partial and unverified signatures.
/// Standard witness layout is checked; complete authorization is a separate API.
public struct TransactionDocument: Sendable, Equatable {
    private enum Body: Sendable, Equatable {
        case standard(TransactionEnvelope, [TransactionWitnessLayout])
        case ethereum(LegacyEthereumTransaction)
    }
    private let body: Body

    public var standard: TransactionEnvelope? {
        guard case .standard(let envelope, _) = body else { return nil }
        return envelope
    }
    public var ethereum: LegacyEthereumTransaction? {
        guard case .ethereum(let transaction) = body else { return nil }
        return transaction
    }
    public var witnessLayouts: [TransactionWitnessLayout] {
        guard case .standard(_, let witnesses) = body else { return [] }
        return witnesses
    }
    public var serialized: Data {
        switch body {
        case .standard(let envelope, _): envelope.serialized
        case .ethereum(let transaction): transaction.serialized
        }
    }
    public var hash: Hash256 {
        switch body {
        case .standard(let envelope, _): envelope.hash
        case .ethereum(let transaction): transaction.hash
        }
    }
    public var kind: TransactionKind {
        switch body {
        case .standard(let envelope, _): envelope.draft.payload.kind
        case .ethereum: .eip155
        }
    }

    public init(
        serialized: Data, context: CryptoContext = CryptoContext(), expectedEthereumChainID: BigUInt? = nil,
        limits: DecodingLimits? = nil
    ) throws {
        if serialized.count >= 2, serialized[serialized.startIndex + 1] == TransactionKind.eip155.rawValue {
            body = .ethereum(
                try LegacyEthereumTransaction(
                    serialized: serialized, expectedChainID: expectedEthereumChainID, limits: limits))
        } else {
            let envelope = try TransactionEnvelope(serialized: serialized, limits: limits)
            let maximum = try limits?.maximumCollectionCount ?? DecodingLimits().maximumCollectionCount
            let witnesses = try envelope.witnesses.map {
                try TransactionWitnessLayout(raw: $0, context: context, maximumParameters: maximum)
            }
            body = .standard(envelope, witnesses)
        }
    }

    public init(
        hex: String, context: CryptoContext = CryptoContext(), expectedEthereumChainID: BigUInt? = nil,
        limits: DecodingLimits? = nil
    ) throws {
        try self.init(
            serialized: Hex.decode(hex, maximumBytes: 1024 * 1024), context: context,
            expectedEthereumChainID: expectedEthereumChainID, limits: limits)
    }

    public init(
        draft: TransactionDraft, witnesses: [RawTransactionWitness] = [], context: CryptoContext = CryptoContext()
    ) throws {
        let envelope = try TransactionEnvelope(draft: draft, witnesses: witnesses)
        let layouts = try witnesses.map { try TransactionWitnessLayout(raw: $0, context: context) }
        body = .standard(envelope, layouts)
    }

    public static func decodeRPCResult(
        _ json: Data, context: CryptoContext = CryptoContext(), expectedEthereumChainID: BigUInt? = nil,
        limits: DecodingLimits? = nil
    ) throws -> Self {
        let value = try JSONValue(json: json)
        guard let hex = value.stringValue else { throw JSONValueError.unexpectedType }
        return try Self(hex: hex, context: context, expectedEthereumChainID: expectedEthereumChainID, limits: limits)
    }

    /// Go IntoMutable/GetTxData rebuilds witness scripts. Preserve the original
    /// via serialized, and make canonical re-encoding an explicit operation.
    public func normalizedSerialization() throws -> Data {
        guard case .standard(let envelope, let layouts) = body else { return serialized }
        let witnesses = try layouts.map { layout in
            let program = layout.verification
            let verification =
                try program.publicKeys.count == 1
                ? VerificationProgram(publicKey: program.publicKeys[0])
                : VerificationProgram(publicKeys: program.publicKeys, threshold: program.threshold)
            var builder = try NeoScriptBuilder(encoding: .program)
            for parameter in layout.invocationParameters { try builder.pushBytes(parameter) }
            return try RawTransactionWitness(
                invocationScript: builder.bytes, verificationScript: verification.serialized)
        }
        return try TransactionEnvelope(draft: envelope.draft, witnesses: witnesses).serialized
    }

    /// Replacing fields creates a new unsigned document and discards old witnesses.
    public func replacingDraft(with draft: TransactionDraft) throws -> Self {
        guard standard != nil else { throw TransactionError.ethereumEnvelopeRequiresSeparateSemantics }
        return try Self(draft: draft)
    }
}
