import Foundation
import OntClient
import OntCore
import Testing

private struct SocketVectors: Decodable {
    struct Response: Decodable {
        let id: String
        let inputJSON: String
        let goAccepted: Bool
        let swiftAccepted: Bool
        let protocolJSON: String?
    }
    struct Status: Decodable {
        let id: String
        let operation: String
        let address: String
        let protocolJSON: String
        let filters: [String]
        let has: Bool
    }
    struct Wire: Decodable, Sendable {
        let operation: String
        let requests: [String]
    }
    let goSDKRevision: String
    let constants: [String: String]
    let responses: [Response]
    let statuses: [Status]
    let wires: [Wire]
    let transactionHex: String
    let requestJSONError: String
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "websocket", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

@Test func webSocketEnvelopesAndFiltersMatchFrozenGoVectors() throws {
    let fixture = try SocketVectors.load()
    #expect(fixture.goSDKRevision == "7be3a87f67896f1f18a0c404107896d244d00f4a")
    #expect(fixture.responses.count == 19 && fixture.statuses.count == 10 && fixture.constants.count == 42)
    #expect(fixture.requestJSONError.contains("chan"))
    #expect(WebSocketMethod.allCases.count == 22)
    #expect(WebSocketPushAction.allCases.count == 5)
    #expect(WebSocketSubscriptionKey.allCases.count == 5)
    let constants = fixture.constants
    #expect(
        Set(constants.filter { $0.key.hasPrefix("WS_SUBSCRIBE_ACTION_") }.values)
            == Set(WebSocketEventCategory.allCases.map(\.rawValue)))
    #expect(constants["WS_VERSION"] == WebSocketProtocol.version)
    #expect(constants["WS_ERROR_SUCCESS"] == String(WebSocketProtocol.successCode))
    #expect(constants["WS_RECV_CHAN_SIZE"] == String(WebSocketProtocol.bufferCapacity))
    #expect(constants["DEFAULT_REQ_TIMEOUT"] == "10" && WebSocketProtocol.requestTimeout == .seconds(10))
    #expect(constants["DEFAULT_WS_HEARTBEAT_INTERVAL"] == "60" && WebSocketProtocol.heartbeatInterval == .seconds(60))
    #expect(constants["DEFAULT_WS_HEARTBEAT_TIMEOUT"] == "300" && WebSocketProtocol.heartbeatTimeout == .seconds(300))
    #expect(
        Set(constants.filter { $0.key.hasPrefix("WS_ACTION_") }.values) == Set(WebSocketMethod.allCases.map(\.rawValue))
    )
    #expect(
        Set(constants.filter { $0.key.hasPrefix("WS_SUB_ACTION_") }.values)
            == Set(WebSocketPushAction.allCases.map(\.rawValue)))
    #expect(
        Set(constants.filter { $0.key.hasPrefix("WS_SUB_") && !$0.key.hasPrefix("WS_SUB_ACTION_") }.values)
            == Set(WebSocketSubscriptionKey.allCases.map(\.rawValue)))
    var responseRecords: [JSONValue] = []
    for record in fixture.responses {
        var witness: [String: JSONValue] = ["id": .string(record.id), "accepted": .boolean(false)]
        do {
            let model = try WebSocketResponse(json: Data(record.inputJSON.utf8))
            #expect(record.swiftAccepted, "response \(record.id)")
            #expect(
                try model.protocolJSONValue == JSONValue(json: Data(#require(record.protocolJSON).utf8)),
                "response \(record.id)")
            #expect(try JSONValue(json: model.encoded()) == JSONValue(json: Data(record.inputJSON.utf8)))
            witness["accepted"] = .boolean(true)
            witness["protocolJSON"] = .string(String(decoding: try model.protocolJSONValue.encoded(), as: UTF8.self))
            witness["roundTripJSON"] = .string(String(decoding: try model.encoded(), as: UTF8.self))
        } catch { #expect(!record.swiftAccepted, "response \(record.id): \(error)") }
        responseRecords.append(.object(witness))
    }
    var subscriptions = WebSocketSubscriptions()
    var statusRecords: [JSONValue] = []
    for record in fixture.statuses {
        switch record.operation {
        case "add": subscriptions.addContract(record.address)
        case "remove": subscriptions.removeContract(record.address)
        default: break
        }
        #expect(
            try subscriptions.protocolJSONValue == JSONValue(json: Data(record.protocolJSON.utf8)),
            "status \(record.id)")
        #expect(subscriptions.contracts.map { Array($0.utf8) } == record.filters.map { Array($0.utf8) })
        #expect(subscriptions.containsContract(record.address) == record.has)
        statusRecords.append(
            .object([
                "id": .string(record.id),
                "protocolJSON": .string(String(decoding: try subscriptions.protocolJSONValue.encoded(), as: UTF8.self)),
                "filters": .array(subscriptions.contracts.map(JSONValue.string)),
                "has": .boolean(subscriptions.containsContract(record.address)),
            ]))
    }
    if let path = ProcessInfo.processInfo.environment["ONT_WEBSOCKET_MODELS_RECORDS"] {
        try JSONValue.object(["responses": .array(responseRecords), "statuses": .array(statusRecords)]).encoded().write(
            to: URL(fileURLWithPath: path))
    }
    for key in ["Id", "id", "ID", "Action", "action", "Version", "Verſion"] {
        #expect(throws: (any Error).self) { try WebSocketRequest(id: "1", action: "custom", parameters: [key: .null]) }
    }
    #expect(try WebSocketResponse(json: Data("{}".utf8)).result == nil)
    #expect(try WebSocketResponse(json: Data(#"{"Result":null}"#.utf8)).result == .null)
}

@Test(.timeLimit(.minutes(1))) func webSocketNodeQueryWireParametersMatchGo() async throws {
    let fixture = try SocketVectors.load()
    let hash = try Hash256(hex: String(repeating: "0", count: 64))
    let address = try Address(hex: String(repeating: "0", count: 40))
    let key = Data([0, 255])
    var wireRecords: [JSONValue] = []
    for record in fixture.wires {
        let peer = SocketTestPeer { request in
            if record.operation == "currentHash", request.objectValue?["Action"] == .string("getblockheight") {
                return socketReply(request, result: .number(JSONNumber(integer: 7)))
            }
            return socketReply(request, code: 9)
        }
        let session = try WebSocketSession(
            endpoint: socketEndpoint(), connector: peer, heartbeatEnabled: false, reconnectPolicy: nil)
        try await session.connect()
        do {
            let query: NodeQuery
            switch record.operation {
            case "version": query = .version
            case "networkID": query = .networkID
            case "height": query = .currentBlockHeight
            case "currentHash": query = .currentBlockHash
            case "blockHeight": query = .block(.height(7))
            case "blockHash": query = .block(.hash(hash))
            case "blockInfo": query = .blockInfo(height: 7)
            case "hash": query = .blockHash(height: 7)
            case "transaction": query = .transaction(hash)
            case "transactionHeight": query = .blockHeight(transaction: hash)
            case "blockTransactions": query = .blockTransactions(height: 7)
            case "storage": query = .storage(contract: address, key: key)
            case "contract": query = .contract(address)
            case "events": query = .events(transaction: hash)
            case "eventsInBlock": query = .eventsInBlock(height: 7)
            case "proof": query = .merkleProof(transaction: hash)
            case "mempoolState": query = .mempoolState(transaction: hash)
            case "mempoolCount": query = .mempoolCount
            case "storeProof": query = .storeProof(key: key)
            case "crossStates": query = .crossStatesProof(height: 7, key: key)
            case "crossLeaves": query = .crossStatesLeafHashes(height: JSONNumber(integer: 7))
            case "crossMessage": query = .crossChainMessage(height: 7)
            case "heartbeat":
                _ = try await session.request(.heartbeat)
                throw WebSocketError.invalidEnvelope
            case "broadcast", "preExecute":
                _ = try await session.submit(
                    serializedTransaction: Hex.decode(fixture.transactionHex),
                    preExecute: record.operation == "preExecute")
                throw WebSocketError.invalidEnvelope
            case "subscribeBlock", "subscribeEvent", "subscribeHashes":
                var subscriptions = WebSocketSubscriptions()
                subscriptions.rawBlocks = record.operation == "subscribeBlock"
                subscriptions.events = record.operation == "subscribeEvent"
                subscriptions.blockTransactions = record.operation == "subscribeHashes"
                _ = try await session.request(.subscribe, parameters: subscriptions.requestParameters)
                throw WebSocketError.invalidEnvelope
            default: throw WebSocketError.invalidEnvelope
            }
            _ = try await session.query(query)
            Issue.record("Expected Go sentinel/unsupported error: \(record.operation)")
        } catch let error as WebSocketError {
            #expect(
                error == .unsupportedOperation || error == .remote(code: 9, description: "capture", result: .null),
                "\(record.operation): \(error)")
        }
        let actual = await peer.messages.map { value -> JSONValue in
            var fields = value.objectValue ?? [:]
            fields["Id"] = .string("fixture-id")
            return .object(fields)
        }
        #expect(try actual == record.requests.map { try JSONValue(json: Data($0.utf8)) }, "wire \(record.operation)")
        let ids = await peer.messages.compactMap { $0.objectValue?["Id"]?.stringValue }
        #expect(Set(ids).count == ids.count)
        wireRecords.append(
            .object([
                "operation": .string(record.operation),
                "requests": .array(
                    try actual.map {
                        .string(String(decoding: try $0.encoded(), as: UTF8.self))
                    }),
            ]))
        await session.close()
        #expect(await session.pendingRequestCount == 0)
    }
    if let path = ProcessInfo.processInfo.environment["ONT_WEBSOCKET_WIRE_RECORDS"] {
        try JSONValue.array(wireRecords).encoded().write(to: URL(fileURLWithPath: path))
    }
}
