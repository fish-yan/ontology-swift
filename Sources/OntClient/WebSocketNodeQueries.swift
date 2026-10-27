import Foundation
import OntCore

extension WebSocketSession: NodeQueryClient {
    public func submit(serializedTransaction: Data, preExecute: Bool) async throws -> JSONValue {
        guard serializedTransaction.count <= 1024 * 1024 else { throw WebSocketError.requestTooLarge }
        var parameters: [String: JSONValue] = ["Data": .string(Hex.encode(serializedTransaction))]
        if preExecute { parameters["PreExec"] = .string("1") }
        return try await call(.sendTransaction, parameters: parameters)
    }

    public func query(_ query: NodeQuery) async throws -> JSONValue {
        let method: WebSocketMethod
        let parameters: [String: JSONValue]
        switch query {
        case .version:
            method = .version
            parameters = [:]
        case .networkID:
            method = .networkID
            parameters = [:]
        case .currentBlockHeight:
            method = .blockHeight
            parameters = [:]
        case .currentBlockHash:
            let height = try await self.query(.currentBlockHeight).integer(UInt32.self)
            return try await self.query(.blockHash(height: height))
        case .block(.height(let height)):
            method = .blockByHeight
            parameters = ["Height": number(height), "Raw": .string("1")]
        case .block(.hash(let hash)):
            method = .blockByHash
            parameters = ["Hash": .string(hash.hex), "Raw": .string("1")]
        case .blockInfo(let height):
            method = .blockByHeight
            parameters = ["Height": number(height), "Raw": .string("0")]
        case .blockHash(let height):
            method = .blockHash
            parameters = ["Height": number(height)]
        case .blockHeight(let hash):
            method = .heightByTransaction
            parameters = ["Hash": .string(hash.hex)]
        case .blockTransactions(let height):
            method = .blockTransactions
            parameters = ["Height": number(height)]
        case .transaction(let hash):
            method = .transaction
            parameters = ["Hash": .string(hash.hex), "Raw": .string("1")]
        case .contract(let address):
            method = .contract
            parameters = ["Hash": .string(address.hex), "Raw": .string("1")]
        case .storage(let address, let key):
            method = .storage
            parameters = ["Hash": .string(address.hex), "Key": .string(Hex.encode(key))]
        case .events(let hash):
            method = .eventsByHash
            parameters = ["Hash": .string(hash.hex)]
        case .eventsInBlock(let height):
            method = .eventsByHeight
            parameters = ["Height": number(height)]
        case .merkleProof(let hash):
            method = .merkleProof
            parameters = ["Hash": .string(hash.hex)]
        case .mempoolState(let hash):
            method = .mempoolState
            parameters = ["Hash": .string(hash.hex)]
        case .mempoolCount:
            method = .mempoolCount
            parameters = [:]
        case .storeProof(let key):
            method = .storeProof
            parameters = ["Key": .string(Hex.encode(key))]
        case .crossStatesProof, .crossStatesLeafHashes, .crossChainMessage: throw WebSocketError.unsupportedOperation
        }
        return try await call(method, parameters: parameters)
    }
    private func number(_ value: UInt32) -> JSONValue { .number(JSONNumber(integer: .init(value))) }
}
