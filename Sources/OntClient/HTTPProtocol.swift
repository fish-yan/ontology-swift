import Foundation
import OntCore

public enum RPCMethod: String, CaseIterable, Sendable {
    case version = "getversion"
    case transaction = "getrawtransaction"
    case sendTransaction = "sendrawtransaction"
    case block = "getblock"
    case blockCount = "getblockcount"
    case blockHash = "getblockhash"
    case currentBlockHash = "getbestblockhash"
    case balance = "getbalance"
    case smartContractEvent = "getsmartcodeevent"
    case storage = "getstorage"
    case smartContract = "getcontractstate"
    case generateBlockTime = "getgenerateblocktime"
    case merkleProof = "getmerkleproof"
    case crossStatesProof = "getcrossstatesproof"
    case crossChainMessage = "getcrosschainmsg"
    case networkID = "getnetworkid"
    case mempoolTransactionCount = "getmempooltxcount"
    case mempoolTransactionState = "getmempooltxstate"
    case blockTransactionsByHeight = "getblocktxsbyheight"
    case blockHeightByTransaction = "getblockheightbytxhash"
    case emergencyGovernance = "sendemergencygovreq"
    case blockRootWithNewTransactionRoot = "getblockrootwithnewtxroot"
    case storeProof = "getstoreproof"
    case crossStatesLeafHashes = "getcrossstatesleafhashes"
}

public enum RESTRoute: String, CaseIterable, Sendable {
    case generateBlockTime = "/api/v1/node/generateblocktime"
    case connectionCount = "/api/v1/node/connectioncount"
    case blockTransactionsByHeight = "/api/v1/block/transactions/height/"
    case blockByHeight = "/api/v1/block/details/height/"
    case blockByHash = "/api/v1/block/details/hash/"
    case blockHeight = "/api/v1/block/height"
    case blockHash = "/api/v1/block/hash/"
    case transaction = "/api/v1/transaction/"
    case storage = "/api/v1/storage/"
    case balance = "/api/v1/balance/"
    case contractState = "/api/v1/contract/"
    case eventsByBlockHeight = "/api/v1/smartcode/event/transactions/"
    case eventsByTransaction = "/api/v1/smartcode/event/txhash/"
    case blockHeightByTransaction = "/api/v1/block/height/txhash/"
    case merkleProof = "/api/v1/merkleproof/"
    case gasPrice = "/api/v1/gasprice"
    case allowance = "/api/v1/allowance/"
    case unboundONG = "/api/v1/unboundong/"
    case mempoolTransactionCount = "/api/v1/mempool/txcount"
    case mempoolTransactionState = "/api/v1/mempool/txstate/"
    case version = "/api/v1/version"
    case networkID = "/api/v1/networkid"
    case submitTransaction = "/api/v1/transaction"
    case storeProof = "/api/v1/storeproof/"
}

extension RPCClient {
    public func call(_ method: RPCMethod, parameters: [JSONValue] = [], requestID: String? = nil) async throws
        -> JSONValue
    {
        try await call(method: method.rawValue, parameters: parameters, requestID: requestID)
    }
}

extension RESTClient {
    /// Arguments are individual path segments; a trailing route slash is retained
    /// only when no argument replaces it. Query encoding remains centralized.
    public func get(_ route: RESTRoute, arguments: [String] = [], query: [String: String]? = nil) async throws
        -> JSONValue
    {
        var segments = route.rawValue.dropFirst().split(separator: "/", omittingEmptySubsequences: false).map(
            String.init)
        if !arguments.isEmpty, segments.last == "" { segments.removeLast() }
        return try await get(path: segments + arguments, query: query)
    }
}
