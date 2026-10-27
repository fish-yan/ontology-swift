import Foundation
import OntCore

public enum WebSocketMethod: String, CaseIterable, Sendable {
    case heartbeat = "heartbeat"
    case subscribe = "subscribe"
    case blockTransactions = "getblocktxsbyheight"
    case blockByHeight = "getblockbyheight"
    case blockByHash = "getblockbyhash"
    case blockHeight = "getblockheight"
    case blockHash = "getblockhash"
    case transaction = "gettransaction"
    case sendTransaction = "sendrawtransaction"
    case storage = "getstorage"
    case contract = "getcontract"
    case eventsByHeight = "getsmartcodeeventbyheight"
    case eventsByHash = "getsmartcodeeventbyhash"
    case heightByTransaction = "getblockheightbytxhash"
    case merkleProof = "getmerkleproof"
    case generateBlockTime = "getgenerateblocktime"
    case gasPrice = "getgasprice"
    case mempoolState = "getmempooltxstate"
    case mempoolCount = "getmempooltxcount"
    case version = "getversion"
    case networkID = "getnetworkid"
    case storeProof = "getstoreproof"
}

public enum WebSocketPushAction: String, CaseIterable, Hashable, Sendable {
    case rawBlock = "sendrawblock"
    case jsonBlock = "sendjsonblock"
    case blockTransactions = "sendblocktxhashs"
    case notify = "Notify"
    case log = "Log"
}

public enum WebSocketSubscriptionKey: String, CaseIterable, Sendable {
    case contracts = "ContractsFilter"
    case events = "SubscribeEvent"
    case jsonBlocks = "SubscribeJsonBlock"
    case rawBlocks = "SubscribeRawBlock"
    case blockTransactions = "SubscribeBlockTxHashs"
}

public enum WebSocketProtocol {
    public static let version = "1.0.0"
    public static let successCode: Int64 = 0
    public static let bufferCapacity = 1024
    public static let requestTimeout: Duration = .seconds(10)
    public static let heartbeatInterval: Duration = .seconds(60)
    public static let heartbeatTimeout: Duration = .seconds(300)
}

public enum WebSocketError: Error, Sendable, Equatable {
    case invalidEndpoint
    case invalidConfiguration
    case invalidEnvelope
    case reservedParameter(String)
    case alreadyConnected
    case notConnected
    case closed
    case requestTooLarge
    case responseTooLarge
    case overloaded
    case requestIDExhausted
    case timedOut
    case heartbeatTimedOut
    case writeInterrupted
    case missingResult
    case mismatchedAction(expected: String, actual: String)
    case streamOverflow
    case unknownPushAction(String)
    case unsupportedOperation
    case remote(code: Int64, description: String, result: JSONValue?)
}

public struct WebSocketRequest: Sendable, Equatable {
    public let id: String
    public let action: String
    public let parameters: [String: JSONValue]
    public let jsonValue: JSONValue

    public init(id: String, action: String, parameters: [String: JSONValue] = [:]) throws {
        guard !action.isEmpty else { throw WebSocketError.invalidEnvelope }
        let fields = try HTTPEnvelopeFields(.object(parameters))
        for name in ["Id", "Action", "Version"] {
            guard try fields.value(name) == nil else { throw WebSocketError.reservedParameter(name) }
        }
        self.id = id
        self.action = action
        self.parameters = parameters
        var object = parameters
        object["Id"] = .string(id)
        object["Action"] = .string(action)
        object["Version"] = .string(WebSocketProtocol.version)
        jsonValue = .object(object)
    }
    public func encoded(maximumBytes: Int = 4 * 1024 * 1024) throws -> Data {
        let data = try jsonValue.encoded(
            limits: JSONLimits(maximumBytes: maximumBytes, maximumStringBytes: maximumBytes))
        guard data.count <= maximumBytes else { throw WebSocketError.requestTooLarge }
        return data
    }
}

public struct WebSocketResponse: JSONModel, Equatable {
    public let id: String
    public let action: String
    public let result: JSONValue?
    public let errorCode: Int64
    public let description: String
    public let version: String
    public let jsonValue: JSONValue
    public init(jsonValue: JSONValue) throws {
        let fields = try HTTPEnvelopeFields(jsonValue)
        id = try fields.string("Id")
        action = try fields.string("Action")
        result = try fields.value("Result")
        errorCode = try fields.integer("Error")
        description = try fields.string("Desc")
        version = try fields.string("Version")
        self.jsonValue = jsonValue
    }
    public var protocolJSONValue: JSONValue {
        .object([
            "Id": .string(id), "Action": .string(action), "Result": result ?? .null,
            "Error": .number(JSONNumber(integer: .init(errorCode))), "Desc": .string(description),
            "Version": .string(version),
        ])
    }
}

public struct WebSocketSubscriptions: Sendable, Equatable {
    private var storedContracts: [String]?
    public var contracts: [String] { storedContracts ?? [] }
    public var events: Bool
    public var jsonBlocks: Bool
    public var rawBlocks: Bool
    public var blockTransactions: Bool
    public init(
        contracts: [String]? = nil, events: Bool = false, jsonBlocks: Bool = false, rawBlocks: Bool = false,
        blockTransactions: Bool = false
    ) {
        storedContracts = contracts
        self.events = events
        self.jsonBlocks = jsonBlocks
        self.rawBlocks = rawBlocks
        self.blockTransactions = blockTransactions
    }
    public func containsContract(_ address: String) -> Bool {
        contracts.contains { $0.utf8.elementsEqual(address.utf8) }
    }
    public mutating func addContract(_ address: String) {
        if storedContracts == nil { storedContracts = [] }
        guard !containsContract(address) else { return }
        storedContracts?.append(address)
    }
    public mutating func removeContract(_ address: String) {
        guard let index = storedContracts?.firstIndex(where: { $0.utf8.elementsEqual(address.utf8) }) else { return }
        storedContracts?.remove(at: index)
    }
    public static func == (lhs: Self, rhs: Self) -> Bool {
        (lhs.storedContracts == nil) == (rhs.storedContracts == nil) && lhs.hasSameRequest(as: rhs)
    }
    func hasSameRequest(as other: Self) -> Bool {
        events == other.events && jsonBlocks == other.jsonBlocks && rawBlocks == other.rawBlocks
            && blockTransactions == other.blockTransactions && contracts.count == other.contracts.count
            && zip(contracts, other.contracts).allSatisfy { $0.utf8.elementsEqual($1.utf8) }
    }
    public var requestParameters: [String: JSONValue] {
        [
            "ContractsFilter": .array(contracts.map(JSONValue.string)), "SubscribeEvent": .boolean(events),
            "SubscribeJsonBlock": .boolean(jsonBlocks), "SubscribeRawBlock": .boolean(rawBlocks),
            "SubscribeBlockTxHashs": .boolean(blockTransactions),
        ]
    }
    public var protocolJSONValue: JSONValue {
        .object([
            "ContractsFilter": storedContracts.map { .array($0.map(JSONValue.string)) } ?? .null,
            "SubscribeEvent": .boolean(events), "SubscribeJsonBlock": .boolean(jsonBlocks),
            "SubscribeRawBlock": .boolean(rawBlocks), "SubscribeBlockTxHashes": .boolean(blockTransactions),
        ])
    }
}
