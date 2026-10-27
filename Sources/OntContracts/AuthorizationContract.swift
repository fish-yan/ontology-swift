import BigInt
import Foundation
import OntClient
import OntCore
import OntCrypto

public enum NativeContractProtocol {
    public static let defaultVersion: UInt8 = 0
    /// The Go SDK's legacy ParsePayload skip table. Membership is not script validation.
    public static let legacyPayloadOpcodes: Set<UInt8> = [0xc6, 0x6b, 0x6a, 0xc8, 0x6c, 0x68, 0x67, 0x7c, 0xc1]
}

public enum AuthorizationOperation: Sendable, Equatable {
    case assignFunctions(contract: Address, administrator: Data, role: Data, functions: [Data], keyIndex: Int64)
    case delegate(contract: Address, from: Data, to: Data, role: Data, period: Int64, level: Int64, keyIndex: Int64)
    case withdraw(contract: Address, initiator: Data, delegate: Data, role: Data, keyIndex: Int64)
    case assignIdentities(contract: Address, administrator: Data, role: Data, identities: [Data], keyIndex: Int64)
    case transferAdministrator(contract: Address, identity: Data, keyIndex: Int64)
    case verifyToken(contract: Address, caller: Data, function: Data, keyIndex: Int64)

    var invocation: (method: String, parameters: [NeoVMParameter]) {
        switch self {
        case .assignFunctions(let contract, let administrator, let role, let functions, let index):
            return (
                "assignFuncsToRole",
                [
                    .address(contract), .bytes(administrator), .bytes(role),
                    .array(functions.map(NeoVMParameter.bytes)), .integer(BigInt(index)),
                ]
            )
        case .delegate(let contract, let from, let to, let role, let period, let level, let index):
            return (
                "delegate",
                [
                    .address(contract), .bytes(from), .bytes(to), .bytes(role), .integer(BigInt(period)),
                    .integer(BigInt(level)), .integer(BigInt(index)),
                ]
            )
        case .withdraw(let contract, let initiator, let delegate, let role, let index):
            return (
                "withdraw",
                [.address(contract), .bytes(initiator), .bytes(delegate), .bytes(role), .integer(BigInt(index))]
            )
        case .assignIdentities(let contract, let administrator, let role, let identities, let index):
            return (
                "assignOntIDsToRole",
                [
                    .address(contract), .bytes(administrator), .bytes(role),
                    .array(identities.map(NeoVMParameter.bytes)), .integer(BigInt(index)),
                ]
            )
        case .transferAdministrator(let contract, let identity, let index):
            return ("transfer", [.address(contract), .bytes(identity), .integer(BigInt(index))])
        case .verifyToken(let contract, let caller, let function, let index):
            return ("verifyToken", [.address(contract), .bytes(caller), .bytes(function), .integer(BigInt(index))])
        }
    }
}

public struct AuthorizationContract: Sendable {
    public let native: NativeContract
    public init(node: NodeClient, parameterLimits: ContractParameterLimits? = nil) {
        native = NativeContract(node: node, parameterLimits: parameterLimits)
    }
    public func transactionDraft(
        for operation: AuthorizationOperation, gasPrice: UInt64, gasLimit: UInt64, nonce: UInt32? = nil
    ) throws -> TransactionDraft {
        let invocation = operation.invocation
        return try native.invocation(
            contract: .authorization, version: NativeContractProtocol.defaultVersion,
            method: Data(invocation.method.utf8), parameters: invocation.parameters, gasPrice: gasPrice,
            gasLimit: gasLimit, nonce: nonce)
    }
    /// Mirrors Go Auth: even verifyToken is an explicit signed transaction call.
    public func invoke(
        _ operation: AuthorizationOperation, gasPrice: UInt64, gasLimit: UInt64,
        signers: [any TransactionSigner], payer: (any TransactionSigner)? = nil, nonce: UInt32? = nil
    ) async throws -> Hash256 {
        try Task.checkCancellation()
        let draft = try transactionDraft(for: operation, gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
        let signed = try await draft.signAll(
            using: payer.map { [$0] + signers } ?? signers, domain: native.node.signingDomain)
        return try await native.node.broadcast(signed)
    }
}
