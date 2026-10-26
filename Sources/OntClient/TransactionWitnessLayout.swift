import Foundation
import OntCore
import OntCrypto

/// Go GetSig-compatible program structure, with unverified invocation bytes.
/// Unlike TransactionWitness, this also represents unknown/invalid signatures
/// and empty partial witnesses; use SignedTransaction to establish authorization.
public struct TransactionWitnessLayout: Sendable, Equatable {
    public let verification: VerificationProgram
    public let invocationParameters: [Data]
    public let raw: RawTransactionWitness

    public init(raw: RawTransactionWitness, context: CryptoContext = CryptoContext(), maximumParameters: Int = 100_000)
        throws
    {
        guard maximumParameters >= 0 else { throw OntCore.EncodingError.limitExceeded }
        verification = try VerificationProgram(serialized: raw.verificationScript, context: context)
        var reader = try WitnessScriptReader(raw.invocationScript)
        var parameters: [Data] = []
        while !reader.isAtEnd {
            guard parameters.count < maximumParameters else { throw OntCore.EncodingError.limitExceeded }
            parameters.append(try reader.readPush())
        }
        invocationParameters = parameters
        self.raw = raw
    }
}
