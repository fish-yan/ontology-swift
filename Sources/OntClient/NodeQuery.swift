import Foundation
import OntCore

public enum BlockReference: Sendable, Equatable {
    case height(UInt32)
    case hash(Hash256)
}

/// All read operations in Go's OntologyClient interface, without stringly typed
/// hashes/addresses. Proof queries return data only; they do not verify a root.
public enum NodeQuery: Sendable, Equatable {
    case version
    case networkID
    case currentBlockHeight
    case currentBlockHash
    case block(BlockReference)
    case blockInfo(height: UInt32)
    case blockHash(height: UInt32)
    case blockHeight(transaction: Hash256)
    case blockTransactions(height: UInt32)
    case transaction(Hash256)
    case contract(Address)
    case storage(contract: Address, key: Data)
    case events(transaction: Hash256)
    case eventsInBlock(height: UInt32)
    case merkleProof(transaction: Hash256)
    case crossStatesProof(height: UInt32, key: Data)
    case crossStatesLeafHashes(height: JSONNumber)
    case crossChainMessage(height: UInt32)
    case mempoolState(transaction: Hash256)
    case mempoolCount
    case storeProof(key: Data)
}

/// Implementations must honor cancellation and avoid implicit submission retries.
public protocol NodeQueryClient: Sendable {
    func query(_ query: NodeQuery) async throws -> JSONValue
    func submit(serializedTransaction: Data, preExecute: Bool) async throws -> JSONValue
}

extension RPCClient: NodeQueryClient {
    public func submit(serializedTransaction: Data, preExecute: Bool) async throws -> JSONValue {
        guard serializedTransaction.count <= 1024 * 1024 else { throw HTTPClientError.requestTooLarge }
        var parameters: [JSONValue] = [.string(Hex.encode(serializedTransaction))]
        if preExecute { parameters.append(.number(JSONNumber(integer: 1))) }
        return try await call(method: "sendrawtransaction", parameters: parameters)
    }

    public func query(_ query: NodeQuery) async throws -> JSONValue {
        let method: String
        let parameters: [JSONValue]
        switch query {
        case .version: (method, parameters) = ("getversion", [])
        case .networkID: (method, parameters) = ("getnetworkid", [])
        case .currentBlockHash: (method, parameters) = ("getbestblockhash", [])
        case .currentBlockHeight:
            let result = try await call(method: "getblockcount")
            let count = try result.integer(UInt32.self)
            guard count > 0 else { throw HTTPClientError.invalidEnvelope }
            return .number(JSONNumber(integer: .init(count - 1)))
        case .block(.hash(let hash)): (method, parameters) = ("getblock", [.string(hash.hex)])
        case .block(.height(let height)): (method, parameters) = ("getblock", [heightJSON(height)])
        case .blockInfo(let height): (method, parameters) = ("getblock", [heightJSON(height), heightJSON(1)])
        case .blockHash(let height): (method, parameters) = ("getblockhash", [heightJSON(height)])
        case .blockHeight(let hash): (method, parameters) = ("getblockheightbytxhash", [.string(hash.hex)])
        case .blockTransactions(let height): (method, parameters) = ("getblocktxsbyheight", [heightJSON(height)])
        case .transaction(let hash): (method, parameters) = ("getrawtransaction", [.string(hash.hex)])
        case .contract(let address): (method, parameters) = ("getcontractstate", [.string(address.hex)])
        case .storage(let address, let key):
            (method, parameters) = ("getstorage", [.string(address.hex), .string(Hex.encode(key))])
        case .events(let hash): (method, parameters) = ("getsmartcodeevent", [.string(hash.hex)])
        case .eventsInBlock(let height): (method, parameters) = ("getsmartcodeevent", [heightJSON(height)])
        case .merkleProof(let hash): (method, parameters) = ("getmerkleproof", [.string(hash.hex)])
        case .crossStatesProof(let height, let key):
            (method, parameters) = ("getcrossstatesproof", [heightJSON(height), .string(Hex.encode(key))])
        case .crossStatesLeafHashes(let height): (method, parameters) = ("getcrossstatesleafhashes", [.number(height)])
        case .crossChainMessage(let height): (method, parameters) = ("getcrosschainmsg", [heightJSON(height)])
        case .mempoolState(let hash): (method, parameters) = ("getmempooltxstate", [.string(hash.hex)])
        case .mempoolCount: (method, parameters) = ("getmempooltxcount", [])
        case .storeProof(let key): (method, parameters) = ("getstoreproof", [.string(Hex.encode(key))])
        }
        return try await call(method: method, parameters: parameters)
    }
}

extension RESTClient: NodeQueryClient {
    public func query(_ query: NodeQuery) async throws -> JSONValue {
        let path: [String]
        let values: [String: String]?
        let prefix = ["api", "v1"]
        switch query {
        case .version: (path, values) = (["version"], nil)
        case .networkID: (path, values) = (["networkid"], nil)
        case .currentBlockHeight: (path, values) = (["block", "height"], nil)
        case .currentBlockHash:
            let height = try await self.query(.currentBlockHeight).integer(UInt32.self)
            return try await self.query(.blockHash(height: height))
        case .block(.hash(let hash)): (path, values) = (["block", "details", "hash", hash.hex], ["raw": "1"])
        case .block(.height(let height)):
            (path, values) = (["block", "details", "height", String(height)], ["raw": "1"])
        case .blockInfo(let height): (path, values) = (["block", "details", "height", String(height)], ["raw": "0"])
        case .blockHash(let height): (path, values) = (["block", "hash", String(height)], nil)
        case .blockHeight(let hash): (path, values) = (["block", "height", "txhash", hash.hex], nil)
        case .blockTransactions(let height):
            (path, values) = (["block", "transactions", "height", String(height)], nil)
        case .transaction(let hash): (path, values) = (["transaction", hash.hex], ["raw": "1"])
        case .contract(let address): (path, values) = (["contract", address.hex], ["raw": "1"])
        case .storage(let address, let key): (path, values) = (["storage", address.hex, Hex.encode(key)], nil)
        case .events(let hash): (path, values) = (["smartcode", "event", "txhash", hash.hex], nil)
        case .eventsInBlock(let height): (path, values) = (["smartcode", "event", "transactions", String(height)], nil)
        case .merkleProof(let hash): (path, values) = (["merkleproof", hash.hex], nil)
        case .mempoolState(let hash): (path, values) = (["mempool", "txstate", hash.hex], nil)
        case .mempoolCount: (path, values) = (["mempool", "txcount"], nil)
        case .storeProof(let key): (path, values) = (["storeproof", Hex.encode(key)], nil)
        case .crossStatesProof, .crossStatesLeafHashes, .crossChainMessage: throw HTTPClientError.unsupportedOperation
        }
        return try await get(path: prefix + path, query: values)
    }
}

private func heightJSON(_ height: UInt32) -> JSONValue { .number(JSONNumber(integer: .init(height))) }
