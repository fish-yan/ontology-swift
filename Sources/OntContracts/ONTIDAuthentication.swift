import BigInt
import Foundation
import OntClient
import OntCore
import OntCrypto

public enum ONTIDAuthorization: Sendable, Equatable {
    case index(UInt32)
    case controller([ONTIDParticipant])
    case recovery([ONTIDParticipant])

    var methodSuffix: String {
        switch self {
        case .index: return ""
        case .controller: return "ByController"
        case .recovery: return "ByRecovery"
        }
    }

    func parameter(limits: ContractParameterLimits?) throws -> NeoVMParameter {
        switch self {
        case .index(let index): return .integer(BigInt(index))
        case .controller(let participants), .recovery(let participants):
            return .bytes(try ONTIDParticipant.serialize(participants, limits: limits))
        }
    }
}

public struct ONTIDService: Sendable, Equatable {
    public let id: Data
    public let type: Data
    public let endpoint: Data

    public init(id: Data, type: Data, endpoint: Data) {
        self.id = id
        self.type = type
        self.endpoint = endpoint
    }

    var parameters: [NeoVMParameter] { [.bytes(id), .bytes(type), .bytes(endpoint)] }
}

/// These are signed read-only pre-executions, not local cryptographic proof
/// verification. Results depend on the selected node and its identity state.
public enum ONTIDVerification: Sendable, Equatable {
    case signature(identity: Data, keyIndex: UInt64)
    case controller(identity: Data, participants: [ONTIDParticipant])
}

extension ONTIDContract {
    public func verificationDraft(_ verification: ONTIDVerification, nonce: UInt32? = nil) throws -> TransactionDraft {
        let method: String
        let fields: [NeoVMParameter]
        switch verification {
        case .signature(let identity, let index):
            method = "verifySignature"
            fields = [.bytes(identity), .integer(BigInt(index))]
        case .controller(let identity, let participants):
            method = "verifyController"
            fields = [
                .bytes(identity), .bytes(try ONTIDParticipant.serialize(participants, limits: native.parameterLimits)),
            ]
        }
        return try native.invocation(
            contract: .ontID, method: Data(method.utf8), parameters: [.structure(fields)],
            gasPrice: 0, gasLimit: 0, nonce: nonce)
    }

    /// Controller verification permits an unsigned request, as Go does.
    /// Signature verification requires exactly one signer.
    public func verify(
        _ verification: ONTIDVerification, signers: [any TransactionSigner], nonce: UInt32? = nil
    ) async throws -> Bool {
        try Task.checkCancellation()
        if case .signature = verification, signers.count != 1 { throw ONTIDError.requiresSingleSigner }
        let draft = try verificationDraft(verification, nonce: nonce)
        let response: PreExecutionResult
        if signers.isEmpty {
            response = try await native.node.preExecute(draft)
        } else {
            let signed = try await draft.signAll(using: signers, domain: native.node.signingDomain)
            response = try await native.node.preExecute(signed)
        }
        guard response.state == 1 else { throw ONTIDError.executionFailed(state: response.state) }
        guard let result = response.result else { throw ONTIDError.missingResult }
        return try result.boolean()
    }
}
