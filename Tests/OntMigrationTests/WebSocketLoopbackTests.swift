import Foundation
import OntClient
import OntCore
import Testing

private let socketLoopbackURL = ProcessInfo.processInfo.environment["ONT_WEBSOCKET_LOOPBACK_URL"]

@Test(.enabled(if: socketLoopbackURL != nil), .timeLimit(.minutes(1)))
func webSocketFoundationTransportUsesRealGoPeer() async throws {
    let url = try #require(socketLoopbackURL)
    let endpoint = try #require(URL(string: url))
    let session = try WebSocketSession(endpoint: endpoint, heartbeatEnabled: false, reconnectPolicy: nil)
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
            endpoint: endpoint.deletingLastPathComponent().appendingPathComponent(route), heartbeatEnabled: false,
            reconnectPolicy: nil)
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
        let session = try WebSocketSession(
            endpoint: endpoint, limits: limits, heartbeatEnabled: false, reconnectPolicy: nil)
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
    let session = try WebSocketSession(endpoint: endpoint, heartbeatEnabled: false, reconnectPolicy: nil)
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

@Test(.enabled(if: socketLoopbackURL != nil), .timeLimit(.minutes(1)))
func webSocketFoundationHeartbeatsAndAutomaticRecoveryUseActualTransport() async throws {
    let url = try #require(socketLoopbackURL)
    let endpoint = try #require(URL(string: url))
    let clock = SocketTestClock()
    let session = try WebSocketSession(
        endpoint: endpoint, clock: clock, heartbeatInterval: .seconds(2), heartbeatTimeout: .seconds(6))
    let lifecycle = try await session.lifecycleEvents()
    try await session.connect()
    try await session.setSubscribed(.events, enabled: true)
    await clock.waiting(at: .seconds(2))
    await clock.advance(to: .seconds(2))
    try await socketEventually { await session.pendingRequestCount == 0 }
    // The probe and query use one writer, so the server sees the probe first.
    await clock.waiting(at: .seconds(4))
    let firstState = try #require(await session.request(action: "testMaintenanceState").result)
    #expect(try #require(firstState.objectValue?["heartbeats"]).integer(Int.self) == 1)
    await #expect(throws: (any Error).self) { try await session.request(action: "testClose") }
    await clock.waiting(at: .seconds(3))
    await clock.advance(to: .seconds(3))
    var iterator = lifecycle.makeAsyncIterator()
    while let event = try await iterator.next() {
        if case .subscriptionsRestored = event { break }
    }
    let restored = try #require(await session.request(action: "testMaintenanceState").result)
    #expect(try #require(restored.objectValue?["subscriptionCount"]).integer(Int.self) == 1)
    #expect(try #require(restored.objectValue?["heartbeats"]).integer(Int.self) == 0)
    #expect(restored.objectValue?["snapshot"]?.objectValue?["SubscribeEvent"] == .boolean(true))
    await session.close()
    try await socketEventually { await clock.pending == 0 }
}

@Test(.enabled(if: socketLoopbackURL != nil), .timeLimit(.minutes(1)))
func webSocketFoundationIdleTimeoutDisconnectsSilentServer() async throws {
    let url = try #require(socketLoopbackURL)
    let endpoint = try #require(URL(string: url))
    let clock = SocketTestClock()
    let session = try WebSocketSession(
        endpoint: endpoint, clock: clock, heartbeatInterval: .seconds(2), heartbeatTimeout: .seconds(5),
        reconnectPolicy: nil)
    try await session.connect()
    _ = try await session.request(action: "testSilence")
    await clock.waiting(at: .seconds(2))
    await clock.advance(to: .seconds(2))
    try await socketEventually { await session.pendingRequestCount == 1 }
    try await socketEventually { await session.bufferedRequestBytes == 0 }
    await clock.waiting(at: .seconds(5))
    await clock.advance(to: .seconds(5))
    try await socketEventually { await session.state == .disconnected }
    #expect(await session.pendingRequestCount == 0)
    await session.close()
    try await socketEventually { await clock.pending == 0 }
}

@Test(.enabled(if: socketLoopbackURL != nil), .timeLimit(.minutes(1)))
func webSocketFoundationLowLevelConnectionStatusSendReceiveAndCloseArePublic() async throws {
    let url = try #require(socketLoopbackURL)
    let endpoint = try #require(URL(string: url))
    let connector = try URLSessionWebSocketConnector()
    let connection = try await connector.connect(to: endpoint, maximumMessageBytes: 4096)
    #expect(await connection.isConnected)
    for index in 0..<8 {
        let request = try WebSocketRequest(id: String(index), action: WebSocketMethod.version.rawValue)
        try await connection.send(request.encoded())
        let response = try WebSocketResponse(json: await connection.receive())
        #expect(response.id == String(index))
        #expect(response.result?.objectValue?["integer"] == .number(try JSONNumber("9007199254740993")))
    }
    // Invalid local input does not tear down a usable transport.
    await #expect(throws: EncodingError.invalidUTF8) { try await connection.send(Data([0xff])) }
    #expect(await connection.isConnected)
    try await connection.send(WebSocketRequest(id: "close", action: "testClose").encoded())
    await #expect(throws: (any Error).self) { try await connection.receive() }
    #expect(await connection.isConnected == false)
    await connection.close()
    await connection.close()
    await #expect(throws: WebSocketError.closed) { try await connection.send(Data("{}".utf8)) }
    await #expect(throws: WebSocketError.closed) { try await connection.receive() }
}

@Test(.enabled(if: socketLoopbackURL != nil), .timeLimit(.minutes(1)))
func webSocketFoundationLowLevelCancelledCallAndExplicitCloseAreSafe() async throws {
    let url = try #require(socketLoopbackURL)
    let endpoint = try #require(URL(string: url))
    let connection = try await URLSessionWebSocketConnector().connect(to: endpoint, maximumMessageBytes: 4096)
    let receiving = Task { try await connection.receive() }
    // A normal round trip proves that receive is active before cancelling the next read.
    try await connection.send(WebSocketRequest(id: "ready", action: "getversion").encoded())
    #expect(try WebSocketResponse(json: await receiving.value).id == "ready")
    let cancelled = Task { try await connection.receive() }
    cancelled.cancel()
    _ = try? await cancelled.value
    // Pre-cancelled calls need not start I/O; an explicit close always ends ownership.
    await connection.close()
    #expect(await connection.isConnected == false)
}
