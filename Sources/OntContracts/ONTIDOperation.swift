import BigInt
import Foundation
import OntClient
import OntCore
import OntCrypto

public struct ONTIDAttribute: JSONModel, Equatable {
    public let key: Data
    public let valueType: Data
    public let value: Data
    public let jsonValue: JSONValue
    public let protocolJSONValue: JSONValue

    public init(key: Data, valueType: Data, value: Data) {
        self.key = key
        self.valueType = valueType
        self.value = value
        let json: JSONValue = .object([
            "Key": .string(key.base64EncodedString()), "ValueType": .string(valueType.base64EncodedString()),
            "Value": .string(value.base64EncodedString()),
        ])
        jsonValue = json
        protocolJSONValue = json
    }

    var parameter: NeoVMParameter { .structure([.bytes(key), .bytes(valueType), .bytes(value)]) }
}

public enum ONTIDKeyAuthorization: Sendable, Equatable {
    case publicKey(PublicKey)
    case index(UInt32)

    var parameter: NeoVMParameter {
        switch self {
        case .publicKey(let key): return .bytes(key.serialized)
        case .index(let index): return .integer(BigInt(index))
        }
    }

    var methodSuffix: String {
        switch self {
        case .publicKey: return ""
        case .index: return "ByIndex"
        }
    }
}

/// Contract arguments are independent of transaction witnesses. The supplied
/// signers must satisfy the identity's current on-chain authorization policy.
public enum ONTIDOperation: Sendable, Equatable {
    case register(identity: Data, publicKey: PublicKey)
    case registerWithAttributes(identity: Data, publicKey: PublicKey, attributes: [ONTIDAttribute])
    case revoke(identity: Data, index: UInt32)
    case addKey(identity: Data, newPublicKey: Data, authorization: ONTIDKeyAuthorization, controller: Data)
    case removeKey(identity: Data, publicKey: Data, authorization: ONTIDKeyAuthorization)
    case addAttributes(identity: Data, attributes: [ONTIDAttribute], authorization: ONTIDKeyAuthorization)
    case removeAttribute(identity: Data, key: Data, authorization: ONTIDKeyAuthorization)

    case registerWithController(identity: Data, controller: ONTIDGroup, participants: [ONTIDParticipant])
    case revokeByController(identity: Data, participants: [ONTIDParticipant])
    case removeController(identity: Data, index: UInt32)
    case setRecovery(identity: Data, recovery: ONTIDGroup, index: UInt32)
    case updateRecovery(identity: Data, recovery: ONTIDGroup, participants: [ONTIDParticipant])
    case removeRecovery(identity: Data, index: UInt32)
    case addKeyByController(identity: Data, publicKey: Data, participants: [ONTIDParticipant], controller: Data)
    case removeKeyByController(identity: Data, index: UInt32, participants: [ONTIDParticipant])
    case addKeyByRecovery(identity: Data, publicKey: Data, participants: [ONTIDParticipant], controller: Data)
    case removeKeyByRecovery(identity: Data, index: UInt32, participants: [ONTIDParticipant])
    case addAttributesByController(identity: Data, attributes: [ONTIDAttribute], participants: [ONTIDParticipant])
    case removeAttributeByController(identity: Data, key: Data, participants: [ONTIDParticipant])

    case addAuthenticationKey(identity: Data, publicKey: Data, controller: Data, authorization: ONTIDAuthorization)
    case setAuthenticationKey(identity: Data, index: UInt32, authorization: ONTIDAuthorization)
    case removeAuthenticationKey(identity: Data, index: UInt32, authorization: ONTIDAuthorization)
    case addService(identity: Data, service: ONTIDService, index: UInt32)
    case updateService(identity: Data, service: ONTIDService, index: UInt32)
    case removeService(identity: Data, id: Data, index: UInt32)
    case addContexts(identity: Data, contexts: [Data], index: UInt32)
    case removeContexts(identity: Data, contexts: [Data], index: UInt32)

    func invocation(limits: ContractParameterLimits?) throws -> (method: String, fields: [NeoVMParameter]) {
        switch self {
        case .addAuthenticationKey(let identity, let key, let controller, let authorization):
            return (
                "addNewAuthKey" + authorization.methodSuffix,
                [
                    .bytes(identity), .structure([.bytes(key), .bytes(controller)]),
                    try authorization.parameter(limits: limits),
                ]
            )
        case .setAuthenticationKey(let identity, let index, let authorization):
            return (
                "setAuthKey" + authorization.methodSuffix,
                [.bytes(identity), .integer(BigInt(index)), try authorization.parameter(limits: limits)]
            )
        case .removeAuthenticationKey(let identity, let index, let authorization):
            return (
                "removeAuthKey" + authorization.methodSuffix,
                [.bytes(identity), .integer(BigInt(index)), try authorization.parameter(limits: limits)]
            )
        case .addService(let identity, let service, let index):
            return ("addService", [.bytes(identity)] + service.parameters + [.integer(BigInt(index))])
        case .updateService(let identity, let service, let index):
            return ("updateService", [.bytes(identity)] + service.parameters + [.integer(BigInt(index))])
        case .removeService(let identity, let id, let index):
            return ("removeService", [.bytes(identity), .bytes(id), .integer(BigInt(index))])
        case .addContexts(let identity, let contexts, let index):
            return (
                "addContext", [.bytes(identity), .array(contexts.map(NeoVMParameter.bytes)), .integer(BigInt(index))]
            )
        case .removeContexts(let identity, let contexts, let index):
            return (
                "removeContext",
                [.bytes(identity), .array(contexts.map(NeoVMParameter.bytes)), .integer(BigInt(index))]
            )
        case .registerWithController(let identity, let group, let participants):
            return (
                "regIDWithController",
                [
                    .bytes(identity), .bytes(try group.serialized(limits: limits)),
                    .bytes(try ONTIDParticipant.serialize(participants, limits: limits)),
                ]
            )
        case .revokeByController(let identity, let participants):
            return (
                "revokeIDByController",
                [.bytes(identity), .bytes(try ONTIDParticipant.serialize(participants, limits: limits))]
            )
        case .removeController(let identity, let index):
            return ("removeController", [.bytes(identity), .integer(BigInt(index))])
        case .setRecovery(let identity, let group, let index):
            return (
                "setRecovery",
                [.bytes(identity), .bytes(try group.serialized(limits: limits)), .integer(BigInt(index))]
            )
        case .updateRecovery(let identity, let group, let participants):
            return (
                "updateRecovery",
                [
                    .bytes(identity), .bytes(try group.serialized(limits: limits)),
                    .bytes(try ONTIDParticipant.serialize(participants, limits: limits)),
                ]
            )
        case .removeRecovery(let identity, let index):
            return ("removeRecovery", [.bytes(identity), .integer(BigInt(index))])
        case .addKeyByController(let identity, let key, let participants, let controller):
            return (
                "addKeyByController",
                [
                    .bytes(identity), .bytes(key),
                    .bytes(try ONTIDParticipant.serialize(participants, limits: limits)), .bytes(controller),
                ]
            )
        case .addKeyByRecovery(let identity, let key, let participants, let controller):
            return (
                "addKeyByRecovery",
                [
                    .bytes(identity), .bytes(key),
                    .bytes(try ONTIDParticipant.serialize(participants, limits: limits)), .bytes(controller),
                ]
            )
        case .removeKeyByController(let identity, let index, let participants):
            return (
                "removeKeyByController",
                [
                    .bytes(identity), .integer(BigInt(index)),
                    .bytes(try ONTIDParticipant.serialize(participants, limits: limits)),
                ]
            )
        case .removeKeyByRecovery(let identity, let index, let participants):
            return (
                "removeKeyByRecovery",
                [
                    .bytes(identity), .integer(BigInt(index)),
                    .bytes(try ONTIDParticipant.serialize(participants, limits: limits)),
                ]
            )
        case .addAttributesByController(let identity, let attributes, let participants):
            return (
                "addAttributesByController",
                [
                    .bytes(identity), .array(attributes.map(\.parameter)),
                    .bytes(try ONTIDParticipant.serialize(participants, limits: limits)),
                ]
            )
        case .removeAttributeByController(let identity, let key, let participants):
            return (
                "removeAttributeByController",
                [
                    .bytes(identity), .bytes(key),
                    .bytes(try ONTIDParticipant.serialize(participants, limits: limits)),
                ]
            )
        case .register(let identity, let key):
            return ("regIDWithPublicKey", [.bytes(identity), .bytes(key.serialized)])
        case .registerWithAttributes(let identity, let key, let attributes):
            return (
                "regIDWithAttributes", [.bytes(identity), .bytes(key.serialized), .array(attributes.map(\.parameter))]
            )
        case .revoke(let identity, let index):
            return ("revokeID", [.bytes(identity), .integer(BigInt(index))])
        case .addKey(let identity, let key, let authorization, let controller):
            return (
                "addKey" + authorization.methodSuffix,
                [.bytes(identity), .bytes(key), authorization.parameter, .bytes(controller)]
            )
        case .removeKey(let identity, let key, let authorization):
            return ("removeKey" + authorization.methodSuffix, [.bytes(identity), .bytes(key), authorization.parameter])
        case .addAttributes(let identity, let attributes, let authorization):
            return (
                "addAttributes" + authorization.methodSuffix,
                [.bytes(identity), .array(attributes.map(\.parameter)), authorization.parameter]
            )
        case .removeAttribute(let identity, let key, let authorization):
            return (
                "removeAttribute" + authorization.methodSuffix,
                [.bytes(identity), .bytes(key), authorization.parameter]
            )
        }
    }
}

extension ONTIDContract {
    public func transactionDraft(
        for operation: ONTIDOperation, gasPrice: UInt64, gasLimit: UInt64, nonce: UInt32? = nil
    ) throws -> TransactionDraft {
        let invocation = try operation.invocation(limits: native.parameterLimits)
        return try native.invocation(
            contract: .ontID, method: Data(invocation.method.utf8), parameters: [.structure(invocation.fields)],
            gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
    }

    /// Explicitly signs and broadcasts once. A nil payer uses the first signer;
    /// duplicate accounts are deduplicated by the transaction signing layer.
    public func invoke(
        _ operation: ONTIDOperation, gasPrice: UInt64, gasLimit: UInt64,
        signers: [any TransactionSigner], payer: (any TransactionSigner)? = nil,
        nonce: UInt32? = nil
    ) async throws -> Hash256 {
        try Task.checkCancellation()
        let draft = try transactionDraft(for: operation, gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
        let signed = try await draft.signAll(
            using: payer.map { [$0] + signers } ?? signers, domain: native.node.signingDomain)
        return try await native.node.broadcast(signed)
    }
}
