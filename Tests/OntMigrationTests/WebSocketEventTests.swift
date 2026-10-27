import Foundation
import OntClient
import OntCore
import Testing

func socketPush(_ action: WebSocketPushAction, result: JSONValue) -> JSONValue {
    .object(["Action": .string(action.rawValue), "Result": result, "Error": .number(JSONNumber(integer: 0))])
}

@Test(.timeLimit(.minutes(1))) func webSocketEventObserversMulticastFilterAndCancelIndependently() async throws {
    let peer = SocketTestPeer { socketReply($0, result: .string("healthy")) }
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, heartbeatEnabled: false, reconnectPolicy: nil)
    let all = try await session.events(bufferCapacity: 4)
    let logs = try await session.events(actions: [.log], bufferCapacity: 2)
    try await session.connect()
    try await peer.inject(
        socketPush(
            .notify,
            result: .object(["Notify": .array([.object(["States": .number(try JSONNumber("9007199254740993"))])])])))
    try await peer.inject(socketPush(.log, result: .object(["Message": .string("Go log")])))
    var iterator = all.makeAsyncIterator()
    let notification = try #require(await iterator.next())
    #expect(notification.action == .notify && notification.category == .notify)
    if case .notify(let event) = notification.payload {
        let value = try #require(event)
        #expect(value.notifications.first??.states == .number(try JSONNumber("9007199254740993")))
    } else {
        Issue.record("Expected typed notification")
    }
    let log = try #require(await iterator.next())
    #expect(log.action == .log)
    var logIterator = logs.makeAsyncIterator()
    #expect(try await logIterator.next() == log)
    let cancelled = Task { try await logIterator.next() }
    cancelled.cancel()
    _ = try? await cancelled.value
    try await socketEventually { await session.eventObserverCount == 1 }
    #expect(try await session.call(.version) == .string("healthy"))
    await session.close()
    #expect(try await iterator.next() == nil)
    #expect(await session.eventObserverCount == 0)
    await #expect(throws: WebSocketError.closed) { try await session.events() }
}

@Test(.timeLimit(.minutes(1))) func webSocketSlowObserverFailsOnOverflowWithoutBlockingOtherConsumers() async throws {
    let peer = SocketTestPeer { socketReply($0, result: .string("healthy")) }
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, heartbeatEnabled: false, reconnectPolicy: nil)
    let slow = try await session.events(bufferCapacity: 1)
    let fast = try await session.events(bufferCapacity: 4)
    try await session.connect()
    try await peer.inject(socketPush(.log, result: .object(["Message": .string("one")])))
    try await peer.inject(socketPush(.log, result: .object(["Message": .string("two")])))
    #expect(try await session.call(.version) == .string("healthy"))
    #expect(await session.eventObserverCount == 1)
    var slowIterator = slow.makeAsyncIterator()
    #expect(try await slowIterator.next()?.action == .log)
    await #expect(throws: WebSocketError.streamOverflow) { try await slowIterator.next() }
    var fastIterator = fast.makeAsyncIterator()
    for message in ["one", "two"] {
        let value = try #require(await fastIterator.next())
        if case .log(let log) = value.payload { #expect(log?.message == message) } else { Issue.record("Expected log") }
    }
    await session.close()
    #expect(try await fastIterator.next() == nil)
}

@Test(.timeLimit(.minutes(1))) func webSocketInvalidPushIsReportedWithoutDisconnectingOrPoisoningEvents() async throws {
    let peer = SocketTestPeer { socketReply($0) }
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, heartbeatEnabled: false, reconnectPolicy: nil)
    let events = try await session.events()
    let lifecycle = try await session.lifecycleEvents()
    var states = lifecycle.makeAsyncIterator()
    if case .stateChanged(.disconnected) = try await states.next() {} else { Issue.record("Missing initial state") }
    try await session.connect()
    if case .stateChanged(.connecting) = try await states.next() {} else { Issue.record("Missing connecting state") }
    if case .stateChanged(.connected) = try await states.next() {} else { Issue.record("Missing connected state") }
    try await peer.inject(.object(["Action": .string("unknown"), "Result": .null]))
    if case .failure(let error) = try await states.next() {
        #expect(error as? WebSocketError == .unknownPushAction("unknown"))
    } else {
        Issue.record("Missing unknown-action failure")
    }
    try await peer.inject(socketPush(.notify, result: .object(["State": .number(JSONNumber(integer: 256))])))
    if case .failure = try await states.next() {} else { Issue.record("Missing malformed-payload failure") }
    try await peer.inject(socketPush(.notify, result: .null))
    var iterator = events.makeAsyncIterator()
    let event = try #require(await iterator.next())
    #expect(event.payload == .notify(nil))
    #expect(try await session.call(.version) == .null)
    #expect(await session.state == .connected)
    await session.close()
    if case .stateChanged(.closed) = try await states.next() {} else { Issue.record("Missing closed state") }
    #expect(try await states.next() == nil)
}

@Test(.timeLimit(.minutes(1))) func webSocketObserversRemainOpenAcrossManualReconnect() async throws {
    let first = SocketTestPeer()
    let second = SocketTestPeer()
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: SocketSequenceConnector([first, second]), heartbeatEnabled: false,
        reconnectPolicy: nil)
    let events = try await session.events()
    try await session.connect()
    await first.close()
    try await socketEventually { await session.state == .disconnected }
    #expect(await session.eventObserverCount == 1)
    try await session.connect()
    try await second.inject(socketPush(.log, result: .object(["Message": .string("reconnected")])))
    var iterator = events.makeAsyncIterator()
    let event = try #require(await iterator.next())
    if case .log(let log) = event.payload {
        #expect(log?.message == "reconnected")
    } else {
        Issue.record("Expected log from replacement connection")
    }
    await session.close()
    #expect(try await iterator.next() == nil)
}

@Test(.timeLimit(.minutes(1))) func webSocketObserverLimitsLifecycleOverflowAndIdleReleaseAreBounded() async throws {
    let peer = SocketTestPeer()
    let limits = try WebSocketLimits(maximumStreams: 2, maximumStreamBufferCapacity: 4)
    weak var released: WebSocketSession?
    let events: AsyncThrowingStream<WebSocketEvent, any Error>
    let states: AsyncThrowingStream<WebSocketLifecycleEvent, any Error>
    do {
        let session = try WebSocketSession(
            endpoint: socketEndpoint(), connector: peer, limits: limits, heartbeatEnabled: false, reconnectPolicy: nil)
        released = session
        await #expect(throws: WebSocketError.invalidConfiguration) { try await session.events(bufferCapacity: 0) }
        await #expect(throws: WebSocketError.invalidConfiguration) { try await session.events(bufferCapacity: 5) }
        events = try await session.events(bufferCapacity: 2)
        states = try await session.lifecycleEvents(bufferCapacity: 1)
        await #expect(throws: WebSocketError.overloaded) { try await session.events(bufferCapacity: 1) }
        try await session.connect()
        #expect(await session.lifecycleObserverCount == 0)
    }
    try await socketEventually { await peer.closeCount == 1 }
    #expect(released == nil)
    var eventIterator = events.makeAsyncIterator()
    #expect(try await eventIterator.next() == nil)
    var stateIterator = states.makeAsyncIterator()
    if case .stateChanged(.disconnected) = try await stateIterator.next() {} else { Issue.record("Initial state lost") }
    await #expect(throws: WebSocketError.streamOverflow) { try await stateIterator.next() }
}

@Test func webSocketPushEnvelopesRejectRequestIDsMissingResultsAndRemoteErrors() throws {
    #expect(throws: WebSocketError.invalidEnvelope) {
        try WebSocketEvent(
            response: WebSocketResponse(
                jsonValue: socketReply(.object(["Id": .string("request"), "Action": .string("Log")]))))
    }
    #expect(throws: WebSocketError.missingResult) {
        try WebSocketEvent(response: WebSocketResponse(jsonValue: .object(["Action": .string("Log")])))
    }
    #expect(throws: WebSocketError.remote(code: 9, description: "denied", result: .null)) {
        try WebSocketEvent(
            response: WebSocketResponse(
                jsonValue: .object([
                    "Action": .string("Log"), "Error": .number(JSONNumber(integer: 9)), "Desc": .string("denied"),
                    "Result": .null,
                ])))
    }
}

@Test(.timeLimit(.minutes(1))) func webSocketLifecycleObserversRegisterCancelAndReceiveErrorsIndependently()
    async throws
{
    let peer = SocketTestPeer()
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, heartbeatEnabled: false, reconnectPolicy: nil)
    let first = try await session.lifecycleEvents()
    let second = try await session.lifecycleEvents()
    var firstIterator = first.makeAsyncIterator()
    var secondIterator = second.makeAsyncIterator()
    if case .stateChanged(.disconnected) = try await firstIterator.next() {
    } else {
        Issue.record("Missing first initial state")
    }
    if case .stateChanged(.disconnected) = try await secondIterator.next() {
    } else {
        Issue.record("Missing second initial state")
    }
    let cancelled = Task { try await firstIterator.next() }
    cancelled.cancel()
    _ = try? await cancelled.value
    try await socketEventually { await session.lifecycleObserverCount == 1 }
    try await session.connect()
    if case .stateChanged(.connecting) = try await secondIterator.next() {
    } else {
        Issue.record("Missing connecting event")
    }
    if case .stateChanged(.connected) = try await secondIterator.next() {
    } else {
        Issue.record("Missing connect event")
    }
    try await peer.inject(.object(["Action": .string("unknown"), "Result": .null]))
    if case .failure(let error) = try await secondIterator.next() {
        #expect(error as? WebSocketError == .unknownPushAction("unknown"))
    } else {
        Issue.record("Missing error callback replacement")
    }
    await session.close()
    if case .stateChanged(.closed) = try await secondIterator.next() {} else { Issue.record("Missing close event") }
    #expect(try await secondIterator.next() == nil)
}
