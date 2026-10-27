import BigInt
import Foundation
import OntClient
import OntCore

/// Identity and selector bytes preserve Go strings, including non-UTF8 input.
public enum ONTIDQuery: Sendable, Equatable {
    case publicKeys(identity: Data)
    case attributesJSON(identity: Data)
    case attributes(identity: Data)
    case attribute(identity: Data, key: Data)
    case service(identity: Data, id: Data)
    case keyState(identity: Data, index: Int64)
    case controller(identity: Data)
    case document(identity: Data)
    case ddo(identity: Data)

    var invocation: (method: String, parameters: [NeoVMParameter]) {
        switch self {
        case .publicKeys(let identity): return ("getPublicKeysJson", [.bytes(identity)])
        case .attributesJSON(let identity): return ("getAttributesJson", [.bytes(identity)])
        case .attributes(let identity): return ("getAttributes", [.bytes(identity)])
        case .attribute(let identity, let key):
            return ("getAttributeByKey", [.structure([.bytes(identity), .bytes(key)])])
        case .service(let identity, let id):
            return ("getServiceJson", [.structure([.bytes(identity), .bytes(id)])])
        case .keyState(let identity, let index):
            return ("getKeyState", [.structure([.bytes(identity), .integer(BigInt(index))])])
        case .controller(let identity): return ("getControllerJson", [.bytes(identity)])
        case .document(let identity): return ("getDocumentJson", [.bytes(identity)])
        case .ddo(let identity): return ("getDDO", [.bytes(identity)])
        }
    }
}

public enum ONTIDError: Error, Sendable, Equatable {
    case executionFailed(state: UInt8)
    case missingResult
    case invalidGroupIdentity
    case requiresSingleSigner
}

/// Native ONT ID operations. Returned bytes are not a proof of identity
/// or chain consensus; callers choose their trusted node.
public struct ONTIDContract: Sendable {
    public let native: NativeContract

    public init(node: NodeClient, parameterLimits: ContractParameterLimits? = nil) {
        native = NativeContract(node: node, parameterLimits: parameterLimits)
    }

    public func queryDraft(_ query: ONTIDQuery, nonce: UInt32? = nil) throws -> TransactionDraft {
        let invocation = query.invocation
        return try native.invocation(
            contract: .ontID, method: Data(invocation.method.utf8), parameters: invocation.parameters,
            gasPrice: 0, gasLimit: 0, nonce: nonce)
    }

    public func query(_ query: ONTIDQuery, nonce: UInt32? = nil) async throws -> Data {
        try Task.checkCancellation()
        let response = try await native.node.preExecute(queryDraft(query, nonce: nonce))
        guard response.state == 1 else { throw ONTIDError.executionFailed(state: response.state) }
        guard let result = response.result else { throw ONTIDError.missingResult }
        return try result.bytes()
    }

    /// Optional lossless decoding; raw queries also support binary and legacy DDO results.
    public func queryJSON(_ query: ONTIDQuery, nonce: UInt32? = nil, limits: JSONLimits? = nil) async throws
        -> JSONValue
    {
        try await JSONValue(json: self.query(query, nonce: nonce), limits: limits)
    }

    public func keyState(identity: Data, index: Int64, nonce: UInt32? = nil) async throws -> String {
        let bytes = try await query(.keyState(identity: identity, index: index), nonce: nonce)
        guard let state = String(data: bytes, encoding: .utf8) else { throw EncodingError.invalidUTF8 }
        return state
    }
}
