import Foundation
import OntClient
import OntCore
import OntSDK
import Testing

@Test(.timeLimit(.minutes(1))) func webSocketConcurrentResponsesAreCorrelatedWithoutConcurrentWrites() async throws {
    let peer = SocketTestPeer()
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, heartbeatEnabled: false, reconnectPolicy: nil)
    try await session.connect()
    try await withThrowingTaskGroup(of: Int.self) { group in
        for index in 0..<64 {
            group.addTask {
                let value = try await session.call(
                    .version, parameters: ["Index": .number(JSONNumber(integer: .init(index)))])
                return try value.integer(Int.self)
            }
        }
        await peer.waitingForMessages(64)
        let requests = await peer.messages
        for request in requests.reversed() {
            try await peer.inject(socketReply(request, result: #require(request.objectValue?["Index"])))
        }
        var values: Set<Int> = []
        for try await value in group { values.insert(value) }
        #expect(values == Set(0..<64))
    }
    #expect(await peer.maximumConcurrentWrites == 1)
    #expect(await session.pendingRequestCount == 0)
    try await socketEventually { await session.bufferedRequestBytes == 0 }
    await session.close()
    await session.close()
    #expect(await peer.closeCount == 1)
    #expect(await session.state == .closed)
    await #expect(throws: WebSocketError.closed) { try await session.connect() }
    await #expect(throws: WebSocketError.closed) { try await session.call(.version) }
}

@Test(.timeLimit(.minutes(1))) func webSocketSentCancellationAndTimeoutRemovePendingRequests() async throws {
    let clock = SocketTestClock()
    let peer = SocketTestPeer()
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, clock: clock, heartbeatEnabled: false, reconnectPolicy: nil)
    try await session.connect()
    let cancelled = Task { try await session.call(.version) }
    await peer.waitingForMessages(1)
    try await socketEventually { await session.bufferedRequestBytes == 0 }
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(await session.state == .connected)
    #expect(await session.pendingRequestCount == 0)
    // An old response must not complete the next request.
    try await peer.inject(socketReply(#require(await peer.messages.first), result: .string("late")))
    let timed = Task { try await session.call(.networkID) }
    await peer.waitingForMessages(2)
    try await socketEventually { await session.bufferedRequestBytes == 0 }
    await clock.waiting(at: .seconds(10))
    await clock.advance(to: .seconds(10))
    await #expect(throws: WebSocketError.timedOut) { try await timed.value }
    #expect(await session.pendingRequestCount == 0)
    #expect(await session.state == .connected)
    await session.close()
    try await socketEventually { await clock.pending == 0 }
}

@Test(.timeLimit(.minutes(1))) func webSocketQueuedCancellationAndCapacityAreBounded() async throws {
    let peer = SocketTestPeer(blockWrites: true)
    let limits = try WebSocketLimits(maximumPendingRequests: 2)
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, limits: limits, heartbeatEnabled: false, reconnectPolicy: nil)
    try await session.connect()
    let first = Task { try await session.call(.version) }
    await peer.waitingForMessages(1)
    let second = Task { try await session.call(.networkID) }
    try await socketEventually { await session.pendingRequestCount == 2 }
    await #expect(throws: WebSocketError.overloaded) { try await session.call(.blockHeight) }
    let before = await session.bufferedRequestBytes
    second.cancel()
    await #expect(throws: CancellationError.self) { try await second.value }
    #expect(await session.pendingRequestCount == 1)
    #expect(await session.bufferedRequestBytes < before)
    #expect(await peer.messages.count == 1)
    #expect(await session.state == .connected)
    first.cancel()
    await #expect(throws: CancellationError.self) { try await first.value }
    try await socketEventually { await session.state == .disconnected }
    #expect(await session.bufferedRequestBytes == 0)
    await session.close()
    #expect(await peer.maximumConcurrentWrites == 1)
}

@Test(.timeLimit(.minutes(1))) func webSocketDeadlineInterruptsWedgedWriteEvenAfterResponse() async throws {
    let clock = SocketTestClock()
    let peer = SocketTestPeer(blockWrites: true) { request in socketReply(request, result: .string("early")) }
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, clock: clock, heartbeatEnabled: false, reconnectPolicy: nil)
    try await session.connect()
    #expect(try await session.call(.version) == .string("early"))
    #expect(await session.pendingRequestCount == 0)
    #expect(await session.bufferedRequestBytes > 0)
    await clock.waiting(at: .seconds(10))
    await clock.advance(to: .seconds(10))
    try await socketEventually { await session.state == .disconnected }
    #expect(await session.bufferedRequestBytes == 0)
    #expect(await peer.closeCount == 1)
    await session.close()
}

@Test(.timeLimit(.minutes(1))) func webSocketCloseCompletesAllPendingAndNeverResendsTransaction() async throws {
    let peer = SocketTestPeer()
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, heartbeatEnabled: false, reconnectPolicy: nil)
    try await session.connect()
    let transaction = Task { try await session.submit(serializedTransaction: Data([1, 2]), preExecute: false) }
    let query = Task { try await session.call(.version) }
    await peer.waitingForMessages(2)
    await session.close()
    await #expect(throws: WebSocketError.closed) { try await transaction.value }
    await #expect(throws: WebSocketError.closed) { try await query.value }
    #expect(await session.pendingRequestCount == 0)
    #expect(await session.bufferedRequestBytes == 0)
    #expect(await peer.messages.count == 2)
    #expect(await peer.closeCount == 1)
}

@Test(.timeLimit(.minutes(1))) func webSocketMalformedFrameFailsAllRequestsAndMismatchIsRequestLocal() async throws {
    let peer = SocketTestPeer()
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, heartbeatEnabled: false, reconnectPolicy: nil)
    try await session.connect()
    let mismatch = Task { try await session.call(.version) }
    await peer.waitingForMessages(1)
    try await peer.inject(socketReply(#require(await peer.messages.first), action: "getnetworkid"))
    await #expect(throws: WebSocketError.mismatchedAction(expected: "getversion", actual: "getnetworkid")) {
        try await mismatch.value
    }
    #expect(await session.state == .connected)
    let malformed = Task { try await session.call(.networkID) }
    await peer.waitingForMessages(2)
    await peer.inject(data: Data("[]".utf8))
    await #expect(throws: WebSocketError.invalidEnvelope) { try await malformed.value }
    try await socketEventually { await session.state == .disconnected }
    #expect(await session.pendingRequestCount == 0)
    await session.close()
}

private actor SocketOpeningGate: WebSocketConnector {
    private var continuation: CheckedContinuation<any WebSocketConnection, any Error>?
    private var observers: [CheckedContinuation<Void, Never>] = []
    private(set) var started = false
    let peer = SocketTestPeer()
    func connect(to endpoint: URL, maximumMessageBytes: Int) async throws -> any WebSocketConnection {
        started = true
        for observer in observers { observer.resume() }
        observers.removeAll()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    self.continuation = continuation
                }
            }
        } onCancel: {
            Task { await self.cancel() }
        }
    }
    private func cancel() {
        let continuation = continuation
        self.continuation = nil
        continuation?.resume(throwing: CancellationError())
    }
    func waiting() async {
        if started { return }
        await withCheckedContinuation { observers.append($0) }
    }
}

@Test(.timeLimit(.minutes(1))) func webSocketCloseAndCallerCancellationInterruptHandshake() async throws {
    let gate = SocketOpeningGate()
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: gate, heartbeatEnabled: false, reconnectPolicy: nil)
    let opening = Task { try await session.connect() }
    await gate.waiting()
    await #expect(throws: WebSocketError.alreadyConnected) { try await session.connect() }
    await session.close()
    await #expect(throws: CancellationError.self) { try await opening.value }
    #expect(await session.state == .closed)
    let otherGate = SocketOpeningGate()
    let other = try WebSocketSession(
        endpoint: socketEndpoint(), connector: otherGate, heartbeatEnabled: false, reconnectPolicy: nil)
    let cancelled = Task { try await other.connect() }
    await otherGate.waiting()
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(await other.state == .disconnected)
    await other.close()
}

@Test func webSocketLimitsAndEndpointRejectInvalidConfiguration() throws {
    for value in ["http://localhost/", "ws://user:password@localhost/", "wss://localhost/#fragment"] {
        #expect(throws: WebSocketError.invalidEndpoint) {
            try WebSocketSession(endpoint: #require(URL(string: value)), heartbeatEnabled: false, reconnectPolicy: nil)
        }
    }
    #expect(throws: WebSocketError.invalidConfiguration) { try WebSocketLimits(requestTimeout: .zero) }
    #expect(throws: WebSocketError.invalidConfiguration) { try WebSocketLimits(maximumPendingRequests: 0) }
    #expect(throws: WebSocketError.invalidConfiguration) { try WebSocketLimits(maximumQueuedBytes: 0) }
    #expect(throws: WebSocketError.invalidConfiguration) {
        try URLSessionWebSocketConnector(connectionTimeout: .infinity)
    }
}

@Test(.timeLimit(.minutes(1))) func webSocketSDKCompositionSharesActorAndKeepsBroadcastExplicit() async throws {
    let peer = SocketTestPeer { request in socketReply(request, result: .string("go-peer")) }
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, heartbeatEnabled: false, reconnectPolicy: nil)
    let sdk = try OntologySDK(node: NodeClient(backend: session))
    #expect(sdk.webSocketClient === session)
    #expect(sdk.rpcClient == nil && sdk.restClient == nil)
    #expect(await peer.messages.isEmpty)
    await #expect(throws: WebSocketError.notConnected) { try await sdk.node.version() }
    try await session.connect()
    #expect(try await sdk.node.version() == "go-peer")
    #expect(await peer.messages.count == 1)
    #expect(sdk.using(sdk.node).webSocketClient === session)
    await session.close()
}

@Test(.timeLimit(.minutes(1))) func webSocketWriteDeadlineFailsQueuedRequestsWithoutSendingThem() async throws {
    let peer = SocketTestPeer(blockWrites: true)
    let clock = SocketTestClock()
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, clock: clock, heartbeatEnabled: false, reconnectPolicy: nil)
    try await session.connect()
    try await session.setRequestTimeout(.seconds(2))
    #expect(await session.requestTimeout == .seconds(2))
    await #expect(throws: WebSocketError.invalidConfiguration) { try await session.setRequestTimeout(.zero) }
    let first = Task { try await session.call(.version) }
    await peer.waitingForMessages(1)
    await clock.waiting(at: .seconds(2))
    // The next timeout setting only applies to future requests.
    try await session.setRequestTimeout(.seconds(20))
    let second = Task { try await session.call(.networkID) }
    try await socketEventually { await session.pendingRequestCount == 2 }
    await clock.advance(to: .seconds(2))
    await #expect(throws: WebSocketError.timedOut) { try await first.value }
    await #expect(throws: WebSocketError.writeInterrupted) { try await second.value }
    #expect(await peer.messages.count == 1)
    #expect(await session.pendingRequestCount == 0)
    #expect(await session.bufferedRequestBytes == 0)
    await session.close()
}

@Test(.timeLimit(.minutes(1))) func webSocketQueueByteLimitAndResponseLimitAreEnforced() async throws {
    let peer = SocketTestPeer()
    let limits = try WebSocketLimits(maximumResponseBytes: 64, maximumQueuedBytes: 1)
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, limits: limits, heartbeatEnabled: false, reconnectPolicy: nil)
    try await session.connect()
    await #expect(throws: WebSocketError.overloaded) { try await session.call(.version) }
    #expect(await peer.messages.isEmpty)
    await session.close()
    let otherPeer = SocketTestPeer()
    let other = try WebSocketSession(
        endpoint: socketEndpoint(), connector: otherPeer, limits: WebSocketLimits(maximumResponseBytes: 64),
        heartbeatEnabled: false, reconnectPolicy: nil)
    try await other.connect()
    let pending = Task { try await other.call(.version) }
    await otherPeer.waitingForMessages(1)
    await otherPeer.inject(data: Data(repeating: 32, count: 65))
    await #expect(throws: WebSocketError.responseTooLarge) { try await pending.value }
    try await socketEventually { await other.state == .disconnected }
    await other.close()
}

@Test(.timeLimit(.minutes(1))) func webSocketMissingResultIsDistinctFromExplicitNull() async throws {
    let peer = SocketTestPeer { request in
        var fields = socketReply(request).objectValue ?? [:]
        if request.objectValue?["Action"] == .string("getversion") { fields.removeValue(forKey: "Result") }
        return .object(fields)
    }
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, heartbeatEnabled: false, reconnectPolicy: nil)
    try await session.connect()
    #expect(try await session.request(.version).result == nil)
    await #expect(throws: WebSocketError.missingResult) { try await session.call(.version) }
    #expect(try await session.call(.networkID) == .null)
    #expect(await session.state == .connected)
    await session.close()
}

@Test(.timeLimit(.minutes(1))) func webSocketIdleSessionDoesNotRetainItselfThroughReader() async throws {
    let peer = SocketTestPeer()
    weak var released: WebSocketSession?
    do {
        let session = try WebSocketSession(
            endpoint: socketEndpoint(), connector: peer, heartbeatEnabled: false, reconnectPolicy: nil)
        released = session
        try await session.connect()
    }
    try await socketEventually { await peer.closeCount == 1 }
    #expect(released == nil)
}

@Test(.timeLimit(.minutes(1))) func webSocketSDKFactoryConstructsDefaultClientWithoutNetworkSideEffects() async throws {
    let peer = SocketTestPeer { socketReply($0, result: .string("factory")) }
    let sdk = try OntologySDK(webSocketEndpoint: socketEndpoint(), connector: peer)
    let session = try #require(sdk.webSocketClient)
    #expect(await session.state == .disconnected)
    #expect(await session.heartbeatEnabled)
    #expect(await session.reconnectPolicy == .standard)
    #expect(await peer.messages.isEmpty)
    try await session.connect()
    #expect(try await sdk.node.version() == "factory")
    #expect(sdk.using(sdk.node).webSocketClient === session)
    await session.close()
    #expect(await session.state == .closed)
}
