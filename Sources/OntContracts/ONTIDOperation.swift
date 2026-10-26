import BigInt
import Foundation
import OntClient
import OntCore
import OntCrypto

public struct ONTIDAttribute: Sendable, Equatable {
    public let key: Data
    public let valueType: Data
    public let value: Data

    public init(key: Data, valueType: Data, value: Data) {
        self.key = key
        self.valueType = valueType
        self.value = value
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

    var invocation: (method: String, fields: [NeoVMParameter]) {
        switch self {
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
        let invocation = operation.invocation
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
