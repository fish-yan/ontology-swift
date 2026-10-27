import Foundation
import OntClient
import OntCore
import Testing

private let socketLoopbackURL = ProcessInfo.processInfo.environment["ONT_WEBSOCKET_LOOPBACK_URL"]

@Test(.enabled(if: socketLoopbackURL != nil), .timeLimit(.minutes(1)))
func webSocketFoundationTransportUsesRealGoPeer() async throws {
    let url = try #require(socketLoopbackURL)
    let endpoint = try #require(URL(string: url))
    let session = try WebSocketSession(endpoint: endpoint)
    try await session.connect()
    let value = try await session.call(.version)
    #expect(value.objectValue?["integer"] == .number(try JSONNumber("9007199254740993")))
    try await withThrowingTaskGroup(of: JSONValue.self) { group in
        for _ in 0..<16 { group.addTask { try await session.call(.version) } }
        for try await result in group { #expect(result == value) }
    }
    await session.close()
    #expect(await session.pendingRequestCount == 0)
    #expect(await session.state == .closed)
    for route in ["reject", "redirect"] {
        let rejected = try WebSocketSession(
            endpoint: endpoint.deletingLastPathComponent().appendingPathComponent(route))
        await #expect(throws: (any Error).self) { try await rejected.connect() }
        #expect(await rejected.state == .disconnected)
        await rejected.close()
    }
}

@Test(.enabled(if: socketLoopbackURL != nil), .timeLimit(.minutes(1)))
func webSocketFoundationTransportRejectsOversizeMalformedAndRemoteClose() async throws {
    let url = try #require(socketLoopbackURL)
    let endpoint = try #require(URL(string: url))
    for action in ["testLarge", "testMalformed", "testClose"] {
        let limits = try WebSocketLimits(maximumResponseBytes: 1024)
        let session = try WebSocketSession(endpoint: endpoint, limits: limits)
        try await session.connect()
        await #expect(throws: (any Error).self) { try await session.request(action: action) }
        try await socketEventually { await session.state == .disconnected }
        #expect(await session.pendingRequestCount == 0)
        await session.close()
    }
}

@Test(.enabled(if: socketLoopbackURL != nil), .timeLimit(.minutes(1)))
func webSocketFoundationDispatchesAllPushKindsAndRestoresSingleSnapshot() async throws {
    let url = try #require(socketLoopbackURL)
    let endpoint = try #require(URL(string: url))
    let fixture = try SocketPushVectors.load()
    let session = try WebSocketSession(endpoint: endpoint)
    let events = try await session.events()
    var iterator = events.makeAsyncIterator()
    try await session.connect()
    let snapshot = WebSocketSubscriptions(
        contracts: ["A", "B"], events: true, jsonBlocks: true, rawBlocks: true, blockTransactions: true)
    try await session.replaceSubscriptions(snapshot)
    for action in WebSocketPushAction.allCases {
        let vector = try #require(fixture.records.first { $0.action == action.rawValue && $0.swiftAccepted })
        let payload = try JSONValue(json: Data(vector.payloadJSON.utf8))
        _ = try await session.request(action: "testEmit", parameters: ["Push": socketPush(action, result: payload)])
        let event = try #require(await iterator.next())
        #expect(event.action == action)
        #expect(try socketEventSummary(event) == JSONValue(json: Data(#require(vector.summaryJSON).utf8)))
    }
    await #expect(throws: (any Error).self) { try await session.request(action: "testClose") }
    try await socketEventually { await session.state == .disconnected }
    try await session.connect()
    let state = try #require(await session.request(action: "testSubscriptionState").result)
    #expect(try #require(state.objectValue?["count"]).integer(Int.self) == 1)
    #expect(state.objectValue?["snapshot"] == .object(snapshot.requestParameters))
    _ = try await session.request(
        action: "testEmit",
        parameters: ["Push": socketPush(.log, result: .object(["Message": .string("after restore")]))])
    let restoredEvent = try #require(await iterator.next())
    if case .log(let log) = restoredEvent.payload {
        #expect(log?.message == "after restore")
    } else {
        Issue.record("Missing event on restored connection")
    }
    await session.close()
    #expect(try await iterator.next() == nil)
}
