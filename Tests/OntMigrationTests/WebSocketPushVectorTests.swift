import Foundation
import OntClient
import OntCore
import Testing

struct SocketPushVectors: Decodable {
    struct Record: Decodable {
        let id: String
        let action: String
        let payloadJSON: String
        let category: String
        let goAccepted: Bool
        let swiftAccepted: Bool
        let summaryJSON: String?
    }
    let goSDKRevision: String
    let records: [Record]
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "websocket-push", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

func socketEventSummary(_ event: WebSocketEvent) -> JSONValue {
    switch event.payload {
    case .rawBlock(let block):
        .object([
            "hash": .string(block.hash.hex), "height": .number(JSONNumber(integer: .init(block.header.height))),
            "transactionCount": .number(JSONNumber(integer: .init(block.transactions.count))),
            "wireHex": .string(Hex.encode(block.serialized)),
        ])
    case .jsonBlock(let json): json
    case .blockTransactions(let block):
        .object([
            "hash": .string(block.hash.hex), "height": .number(JSONNumber(integer: .init(block.height))),
            "transactions": .array(block.transactions.map { .string($0.hex) }),
        ])
    case .notify(let event):
        if let event {
            .object([
                "hash": .string(event.transactionHash), "state": .number(JSONNumber(integer: .init(event.state))),
                "gas": .number(JSONNumber(integer: .init(event.gasConsumed))),
                "notifications": .array(
                    event.notifications.map { value in
                        guard let value else { return .null }
                        return .object(["contract": .string(value.contractAddress), "states": value.states])
                    }),
            ])
        } else {
            .null
        }
    case .log(let log):
        if let log {
            .object([
                "hash": .string(log.transactionHash), "contract": .string(log.contractAddress),
                "message": .string(log.message),
            ])
        } else {
            .null
        }
    }
}

@Test func webSocketTypedPushesMatchGoParsersAndPreserveLosslessPayloads() throws {
    let fixture = try SocketPushVectors.load()
    #expect(fixture.goSDKRevision == "7be3a87f67896f1f18a0c404107896d244d00f4a")
    #expect(fixture.records.count == 25)
    var records: [JSONValue] = []
    for record in fixture.records {
        var witness: [String: JSONValue] = ["id": .string(record.id), "accepted": .boolean(false)]
        do {
            let action = try #require(WebSocketPushAction(rawValue: record.action))
            let payload = try JSONValue(json: Data(record.payloadJSON.utf8))
            let response = try WebSocketResponse(jsonValue: socketPush(action, result: payload))
            let event = try WebSocketEvent(response: response)
            #expect(record.swiftAccepted, "push \(record.id)")
            #expect(event.category.rawValue == record.category)
            let summary = socketEventSummary(event)
            #expect(try summary == JSONValue(json: Data(#require(record.summaryJSON).utf8)), "push \(record.id)")
            witness["accepted"] = .boolean(true)
            witness["summaryJSON"] = .string(String(decoding: try summary.encoded(), as: UTF8.self))
            witness["roundTripJSON"] = .string(
                String(decoding: try #require(event.response.result).encoded(), as: UTF8.self))
        } catch { #expect(!record.swiftAccepted, "push \(record.id): \(error)") }
        records.append(.object(witness))
    }
    if let path = ProcessInfo.processInfo.environment["ONT_WEBSOCKET_PUSH_RECORDS"] {
        try JSONValue.array(records).encoded().write(to: URL(fileURLWithPath: path))
    }
}

@Test(.timeLimit(.minutes(1))) func webSocketReaderDispatchesAllValidGoPushesInOrder() async throws {
    let fixture = try SocketPushVectors.load()
    let peer = SocketTestPeer { socketReply($0) }
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, heartbeatEnabled: false, reconnectPolicy: nil)
    let events = try await session.events(bufferCapacity: fixture.records.count)
    try await session.connect()
    for record in fixture.records where record.swiftAccepted {
        let action = try #require(WebSocketPushAction(rawValue: record.action))
        try await peer.inject(socketPush(action, result: JSONValue(json: Data(record.payloadJSON.utf8))))
    }
    _ = try await session.call(.version)
    var iterator = events.makeAsyncIterator()
    for record in fixture.records where record.swiftAccepted {
        let event = try #require(await iterator.next())
        #expect(event.action.rawValue == record.action)
        #expect(try socketEventSummary(event) == JSONValue(json: Data(#require(record.summaryJSON).utf8)))
    }
    await session.close()
    #expect(try await iterator.next() == nil)
}
