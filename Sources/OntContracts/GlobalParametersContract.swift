import BigInt
import Foundation
import OntClient
import OntCore
import OntCrypto

public struct GlobalParameterEntry: Sendable, Equatable {
    public let key: Data
    public let value: Data
    public init(key: Data, value: Data) {
        self.key = key
        self.value = value
    }
    public init(key: String, value: String) { self.init(key: Data(key.utf8), value: Data(value.utf8)) }
}

public enum GlobalParameterOperation: Sendable, Equatable {
    /// Preserve explicit order. Repeated keys replace the value at their first position.
    case setParameters([GlobalParameterEntry])
    case transferAdmin(Address)
    case acceptAdmin(Address)
    case setOperator(Address)
    case createSnapshot
}

public enum GlobalParameterError: Error, Sendable, Equatable {
    case executionFailed(state: UInt8)
    case missingResult
    case invalidCount
}

public struct GlobalParametersContract: Sendable {
    public static let contractVersion: UInt8 = 0
    public let native: NativeContract
    public let decodingLimits: DecodingLimits?
    public init(
        node: NodeClient, parameterLimits: ContractParameterLimits? = nil, decodingLimits: DecodingLimits? = nil
    ) {
        native = NativeContract(node: node, parameterLimits: parameterLimits)
        self.decodingLimits = decodingLimits
    }

    public func transactionDraft(
        for operation: GlobalParameterOperation, gasPrice: UInt64, gasLimit: UInt64, nonce: UInt32? = nil
    ) throws -> TransactionDraft {
        let method: String
        let parameters: [NeoVMParameter]
        switch operation {
        case .setParameters(let entries):
            let limits = try native.parameterLimits ?? ContractParameterLimits()
            guard entries.count <= limits.maximumValues else { throw ContractParameterError.limitExceeded }
            var positions: [Data: Int] = [:]
            var unique: [GlobalParameterEntry] = []
            for entry in entries {
                if let index = positions[entry.key] {
                    unique[index] = entry
                } else {
                    positions[entry.key] = unique.count
                    unique.append(entry)
                }
            }
            method = "setGlobalParam"
            parameters = [.array(unique.map { .structure([.bytes($0.key), .bytes($0.value)]) })]
        case .transferAdmin(let address):
            method = "transferAdmin"
            parameters = [.address(address)]
        case .acceptAdmin(let address):
            method = "acceptAdmin"
            parameters = [.address(address)]
        case .setOperator(let address):
            method = "setOperator"
            parameters = [.address(address)]
        case .createSnapshot:
            method = "createSnapshot"
            parameters = []
        }
        return try native.invocation(
            contract: .globalParameters, version: Self.contractVersion, method: Data(method.utf8),
            parameters: parameters,
            gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
    }

    public func invoke(
        _ operation: GlobalParameterOperation, gasPrice: UInt64, gasLimit: UInt64,
        signers: [any TransactionSigner], payer: (any TransactionSigner)? = nil, nonce: UInt32? = nil
    ) async throws -> Hash256 {
        try Task.checkCancellation()
        let draft = try transactionDraft(for: operation, gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
        let signed = try await draft.signAll(
            using: payer.map { [$0] + signers } ?? signers, domain: native.node.signingDomain)
        return try await native.node.broadcast(signed)
    }

    public func queryDraft(keys: [Data], nonce: UInt32? = nil) throws -> TransactionDraft {
        try native.invocation(
            contract: .globalParameters, version: Self.contractVersion, method: Data("getGlobalParam".utf8),
            parameters: [.array(keys.map(NeoVMParameter.bytes))], gasPrice: 0, gasLimit: 0, nonce: nonce)
    }

    public func parameters(for keys: [Data], nonce: UInt32? = nil) async throws -> [Data: Data] {
        try Task.checkCancellation()
        let response = try await native.node.preExecute(queryDraft(keys: keys, nonce: nonce))
        guard response.state == 1 else { throw GlobalParameterError.executionFailed(state: response.state) }
        guard let result = response.result else { throw GlobalParameterError.missingResult }
        var reader = try BinaryReader(data: result.bytes(), limits: decodingLimits)
        let number = try NeoInteger.decode(reader.readVarBytes())
        guard number >= 0, let count = Int(exactly: number) else { throw GlobalParameterError.invalidCount }
        guard count <= reader.limits.maximumCollectionCount else { throw EncodingError.limitExceeded }
        let requested = Set(keys)
        var values: [Data: Data] = [:]
        for _ in 0..<count {
            let key = try reader.readVarBytes()
            let value = try reader.readVarBytes()
            if requested.contains(key), values[key] == nil { values[key] = value }
        }
        try reader.requireEnd()
        return values
    }
}
