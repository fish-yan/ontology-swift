import Foundation
import OntClient
import OntCore
import Testing

private actor MaintenanceOpening: WebSocketConnector {
    private var continuation: CheckedContinuation<any WebSocketConnection, any Error>?
    private var observers: [CheckedContinuation<Void, Never>] = []
    private(set) var started = false
    private(set) var cancellations = 0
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
        cancellations += 1
        let continuation = continuation
        self.continuation = nil
        continuation?.resume(throwing: CancellationError())
    }
    func waiting() async {
        if started { return }
        await withCheckedContinuation { observers.append($0) }
    }
}

private actor MaintenanceConnector: WebSocketConnector {
    enum Failure: Error { case offline }
    enum Step: Sendable {
        case fail
        case peer(SocketTestPeer)
        case opening(MaintenanceOpening)
    }
    private var steps: [Step]
    private(set) var calls = 0
    init(_ steps: [Step]) { self.steps = steps }
    func connect(to endpoint: URL, maximumMessageBytes: Int) async throws -> any WebSocketConnection {
        try Task.checkCancellation()
        calls += 1
        guard !steps.isEmpty else { throw Failure.offline }
        switch steps.removeFirst() {
        case .fail: throw Failure.offline
        case .peer(let peer): return peer
        case .opening(let gate): return try await gate.connect(to: endpoint, maximumMessageBytes: maximumMessageBytes)
        }
    }
}

@Test(.timeLimit(.minutes(1))) func webSocketHeartbeatUsesNormalSerializedWireAndResetsOnReplies() async throws {
    let clock = SocketTestClock()
    let peer = SocketTestPeer { socketReply($0) }
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, clock: clock, heartbeatInterval: .seconds(2),
        heartbeatTimeout: .seconds(6), reconnectPolicy: nil)
    try await session.connect()
    await clock.waiting(at: .seconds(2))
    await clock.advance(to: .seconds(2))
    await peer.waitingForMessages(1)
    await clock.waiting(at: .seconds(4))
    #expect(await session.pendingRequestCount == 0)
    await clock.advance(to: .seconds(4))
    await peer.waitingForMessages(2)
    await clock.waiting(at: .seconds(6))
    let messages = await peer.messages
    #expect(messages.count == 2)
    for message in messages {
        #expect(message.objectValue?["Action"] == .string("heartbeat"))
        #expect(message.objectValue?["Version"] == .string(WebSocketProtocol.version))
        #expect(message.objectValue?.count == 3)
    }
    #expect(messages.first?.objectValue?["Id"] != messages.last?.objectValue?["Id"])
    #expect(await peer.maximumConcurrentWrites == 1)
    await session.close()
    try await socketEventually { await clock.pending == 0 }
}

@Test(.timeLimit(.minutes(1))) func webSocketIncomingTrafficDefersHeartbeatAndCancelsStaleTimer() async throws {
    let clock = SocketTestClock()
    let peer = SocketTestPeer { socketReply($0) }
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, clock: clock, heartbeatInterval: .seconds(2),
        heartbeatTimeout: .seconds(6), reconnectPolicy: nil)
    try await session.connect()
    await clock.waiting(at: .seconds(2))
    await clock.advance(to: .seconds(1))
    try await peer.inject(socketPush(.notify, result: .null))
    await clock.waiting(at: .seconds(3))
    await clock.advance(to: .seconds(2))
    #expect(await peer.messages.isEmpty)
    await clock.advance(to: .seconds(3))
    await peer.waitingForMessages(1)
    await clock.waiting(at: .seconds(5))
    #expect(await peer.messages.count == 1)
    await session.close()
}

@Test(.timeLimit(.minutes(1))) func webSocketHeartbeatIdleDeadlineClosesSilentPeerWithoutProbeFlood() async throws {
    let clock = SocketTestClock()
    let peer = SocketTestPeer()
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, clock: clock, heartbeatInterval: .seconds(2),
        heartbeatTimeout: .seconds(5), reconnectPolicy: nil)
    try await session.connect()
    await clock.waiting(at: .seconds(2))
    await clock.advance(to: .seconds(2))
    await peer.waitingForMessages(1)
    await clock.waiting(at: .seconds(5))
    #expect(await session.pendingRequestCount == 1)
    await clock.advance(to: .seconds(5))
    try await socketEventually { await session.state == .disconnected }
    #expect(await session.pendingRequestCount == 0)
    #expect(await peer.messages.count == 1)
    #expect(await peer.closeCount == 1)
    await session.close()
    try await socketEventually { await clock.pending == 0 }
}

@Test(.timeLimit(.minutes(1))) func webSocketHeartbeatReplyTimeoutAllowsNextProbeBeforeIdleDeadline() async throws {
    let clock = SocketTestClock()
    let peer = SocketTestPeer()
    let limits = try WebSocketLimits(requestTimeout: .seconds(1))
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, limits: limits, clock: clock, heartbeatInterval: .seconds(2),
        heartbeatTimeout: .seconds(8), reconnectPolicy: nil)
    try await session.connect()
    await clock.waiting(at: .seconds(2))
    await clock.advance(to: .seconds(2))
    await peer.waitingForMessages(1)
    try await socketEventually { await session.bufferedRequestBytes == 0 }
    await clock.waiting(at: .seconds(3))
    await clock.advance(to: .seconds(3))
    await clock.waiting(at: .seconds(4))
    #expect(await session.state == .connected)
    #expect(await session.pendingRequestCount == 0)
    await clock.advance(to: .seconds(4))
    await peer.waitingForMessages(2)
    #expect(await peer.messages.count == 2)
    await session.close()
}

@Test(.timeLimit(.minutes(1))) func webSocketHeartbeatSettersRescheduleActiveTimerAndRejectInvalidValues() async throws
{
    let clock = SocketTestClock()
    let peer = SocketTestPeer()
    let session = try WebSocketSession(endpoint: socketEndpoint(), connector: peer, clock: clock, reconnectPolicy: nil)
    #expect(await session.heartbeatInterval == .seconds(60))
    #expect(await session.heartbeatTimeout == .seconds(300))
    try await session.connect()
    await clock.waiting(at: .seconds(60))
    try await session.setHeartbeatInterval(.seconds(2))
    try await session.setHeartbeatTimeout(.seconds(1))
    await clock.waiting(at: .seconds(1))
    #expect(await session.heartbeatInterval == .seconds(2))
    #expect(await session.heartbeatTimeout == .seconds(1))
    await #expect(throws: WebSocketError.invalidConfiguration) { try await session.setHeartbeatInterval(.zero) }
    await #expect(throws: WebSocketError.invalidConfiguration) { try await session.setHeartbeatTimeout(.seconds(-1)) }
    await clock.advance(to: .seconds(1))
    try await socketEventually { await session.state == .disconnected }
    #expect(await peer.messages.isEmpty)
    await session.close()
}

@Test(.timeLimit(.minutes(1))) func webSocketPendingHeartbeatDoesNotKeepAbandonedSessionAlive() async throws {
    let clock = SocketTestClock()
    let peer = SocketTestPeer()
    weak var released: WebSocketSession?
    do {
        let session = try WebSocketSession(
            endpoint: socketEndpoint(), connector: peer, clock: clock, heartbeatInterval: .seconds(2),
            heartbeatTimeout: .seconds(5), reconnectPolicy: nil)
        released = session
        try await session.connect()
        await clock.waiting(at: .seconds(2))
        await clock.advance(to: .seconds(2))
        await peer.waitingForMessages(1)
    }
    try await socketEventually { await peer.closeCount == 1 }
    try await socketEventually { await clock.pending == 0 }
    #expect(released == nil)
}

@Test(.timeLimit(.minutes(1))) func webSocketAutomaticReconnectBackoffIsCappedAndResetsAfterSuccess() async throws {
    let clock = SocketTestClock()
    let peer = SocketTestPeer()
    let connector = MaintenanceConnector([.fail, .fail, .fail, .peer(peer)])
    let policy = try WebSocketReconnectPolicy(initialDelay: .seconds(1), maximumDelay: .seconds(2))
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: connector, clock: clock, heartbeatEnabled: false, reconnectPolicy: policy
    )
    let lifecycle = try await session.lifecycleEvents()
    await #expect(throws: MaintenanceConnector.Failure.offline) { try await session.connect() }
    for time in [1, 3, 5] {
        await clock.waiting(at: .seconds(time))
        await clock.advance(to: .seconds(time))
    }
    try await socketEventually { await session.state == .connected }
    #expect(await connector.calls == 4)
    #expect(await session.reconnectAttempts == 0)
    var iterator = lifecycle.makeAsyncIterator()
    var attempts: [Int] = []
    var delays: [Duration] = []
    while let event = try await iterator.next() {
        if case .reconnectScheduled(let attempt, let delay) = event {
            attempts.append(attempt)
            delays.append(delay)
        }
        if case .stateChanged(.connected) = event { break }
    }
    #expect(attempts == [1, 2, 3] && delays == [.seconds(1), .seconds(2), .seconds(2)])
    await session.close()
    try await socketEventually { await clock.pending == 0 }
}

@Test(.timeLimit(.minutes(1))) func webSocketAutomaticReconnectStopsAtConfiguredAttemptLimit() async throws {
    let clock = SocketTestClock()
    let connector = MaintenanceConnector([.fail, .fail, .fail])
    let policy = try WebSocketReconnectPolicy(initialDelay: .seconds(1), maximumDelay: .seconds(1), maximumAttempts: 2)
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: connector, clock: clock, heartbeatEnabled: false, reconnectPolicy: policy
    )
    let events = try await session.lifecycleEvents()
    await #expect(throws: MaintenanceConnector.Failure.offline) { try await session.connect() }
    for time in 1...2 {
        await clock.waiting(at: .seconds(time))
        await clock.advance(to: .seconds(time))
    }
    var iterator = events.makeAsyncIterator()
    while let event = try await iterator.next() {
        if case .reconnectExhausted(let count) = event {
            #expect(count == 2)
            break
        }
    }
    #expect(await connector.calls == 3)
    #expect(await session.state == .disconnected)
    try await socketEventually { await clock.pending == 0 }
    await clock.advance(to: .seconds(100))
    #expect(await connector.calls == 3)
    await session.close()
}

@Test(.timeLimit(.minutes(1))) func webSocketAutomaticReconnectRestoresSubscriptionsButNeverResendsTransaction()
    async throws
{
    let clock = SocketTestClock()
    let first = SocketTestPeer { request in
        request.objectValue?["Action"] == .string("subscribe") ? socketReply(request) : nil
    }
    let next = SocketTestPeer { socketReply($0) }
    let connector = MaintenanceConnector([.peer(first), .peer(next)])
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: connector, clock: clock, heartbeatEnabled: false)
    try await session.connect()
    try await session.replaceSubscriptions(WebSocketSubscriptions(contracts: ["A"], events: true))
    let transaction = Task { try await session.submit(serializedTransaction: Data([1, 2]), preExecute: false) }
    await first.waitingForMessages(2)
    await first.close()
    await #expect(throws: WebSocketError.closed) { try await transaction.value }
    await clock.waiting(at: .seconds(1))
    await clock.advance(to: .seconds(1))
    await next.waitingForMessages(1)
    try await socketEventually { await session.pendingSubscriptionUpdateCount == 0 }
    let messages = await next.messages
    #expect(messages.count == 1 && messages[0].objectValue?["Action"] == .string("subscribe"))
    #expect(messages[0].objectValue?["ContractsFilter"] == .array([.string("A")]))
    #expect(await session.subscriptions.events)
    #expect(await session.state == .connected)
    #expect(await connector.calls == 2)
    #expect(await session.reconnectAttempts == 0)
    await session.close()
}

@Test(.timeLimit(.minutes(1))) func webSocketCloseCancelsPendingRetryAndAutomaticHandshake() async throws {
    for handshake in [false, true] {
        let clock = SocketTestClock()
        let gate = MaintenanceOpening()
        let connector = MaintenanceConnector([.fail, .opening(gate)])
        let session = try WebSocketSession(
            endpoint: socketEndpoint(), connector: connector, clock: clock, heartbeatEnabled: false)
        await #expect(throws: MaintenanceConnector.Failure.offline) { try await session.connect() }
        await clock.waiting(at: .seconds(1))
        if handshake {
            await clock.advance(to: .seconds(1))
            await gate.waiting()
        }
        await session.close()
        try await socketEventually { await clock.pending == 0 }
        await clock.advance(to: .seconds(100))
        #expect(await connector.calls == (handshake ? 2 : 1))
        #expect(await gate.cancellations == (handshake ? 1 : 0))
        #expect(await session.state == .closed)
    }
}

@Test(.timeLimit(.minutes(1))) func webSocketPolicyCanDisableWaitingRetryAndResumeExplicitly() async throws {
    let clock = SocketTestClock()
    let connector = MaintenanceConnector([.fail, .peer(SocketTestPeer())])
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: connector, clock: clock, heartbeatEnabled: false)
    await #expect(throws: MaintenanceConnector.Failure.offline) { try await session.connect() }
    await clock.waiting(at: .seconds(1))
    await session.setReconnectPolicy(nil)
    try await socketEventually { await clock.pending == 0 }
    await clock.advance(to: .seconds(5))
    #expect(await connector.calls == 1)
    await session.setReconnectPolicy(.standard)
    await clock.waiting(at: .seconds(6))
    await clock.advance(to: .seconds(6))
    try await socketEventually { await session.state == .connected }
    #expect(await connector.calls == 2)
    await session.close()
}

@Test(.timeLimit(.minutes(1))) func webSocketCallerCancelledConnectDoesNotStartRetries() async throws {
    let clock = SocketTestClock()
    let gate = MaintenanceOpening()
    let connector = MaintenanceConnector([.opening(gate), .fail])
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: connector, clock: clock, heartbeatEnabled: false)
    let opening = Task { try await session.connect() }
    await gate.waiting()
    opening.cancel()
    await #expect(throws: CancellationError.self) { try await opening.value }
    await clock.advance(to: .seconds(100))
    #expect(await connector.calls == 1)
    #expect(await clock.pending == 0)
    #expect(await session.state == .disconnected)
    await session.close()
}

@Test(.timeLimit(.minutes(1))) func webSocketRetryTimerDoesNotKeepAbandonedSessionAlive() async throws {
    let clock = SocketTestClock()
    let connector = MaintenanceConnector([.fail, .fail])
    weak var released: WebSocketSession?
    do {
        let session = try WebSocketSession(
            endpoint: socketEndpoint(), connector: connector, clock: clock, heartbeatEnabled: false)
        released = session
        await #expect(throws: MaintenanceConnector.Failure.offline) { try await session.connect() }
        await clock.waiting(at: .seconds(1))
    }
    try await socketEventually { await clock.pending == 0 }
    #expect(released == nil)
    await clock.advance(to: .seconds(100))
    #expect(await connector.calls == 1)
}

@Test func webSocketMaintenanceDefaultsAndInvalidPoliciesAreExplicit() throws {
    #expect(WebSocketReconnectPolicy.standard.initialDelay == .seconds(1))
    #expect(WebSocketReconnectPolicy.standard.maximumDelay == .seconds(30))
    #expect(WebSocketReconnectPolicy.standard.maximumAttempts == nil)
    #expect(throws: WebSocketError.invalidConfiguration) { try WebSocketReconnectPolicy(initialDelay: .zero) }
    #expect(throws: WebSocketError.invalidConfiguration) {
        try WebSocketReconnectPolicy(initialDelay: .seconds(2), maximumDelay: .seconds(1))
    }
    #expect(throws: WebSocketError.invalidConfiguration) { try WebSocketReconnectPolicy(maximumAttempts: 0) }
    #expect(throws: WebSocketError.invalidConfiguration) {
        try WebSocketSession(endpoint: socketEndpoint(), heartbeatInterval: .zero)
    }
    #expect(throws: WebSocketError.invalidConfiguration) {
        try WebSocketSession(endpoint: socketEndpoint(), heartbeatTimeout: .zero)
    }
}

@Test(.timeLimit(.minutes(1))) func webSocketFailedAutomaticRestoreBacksOffUntilSnapshotIsAcknowledged() async throws {
    let clock = SocketTestClock()
    let first = SocketTestPeer { socketReply($0) }
    let rejected = SocketTestPeer { socketReply($0, code: 9) }
    let accepted = SocketTestPeer { socketReply($0) }
    let connector = MaintenanceConnector([.peer(first), .peer(rejected), .peer(accepted)])
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: connector, clock: clock, heartbeatEnabled: false)
    try await session.connect()
    try await session.setSubscribed(.events, enabled: true)
    await first.close()
    await clock.waiting(at: .seconds(1))
    await clock.advance(to: .seconds(1))
    await rejected.waitingForMessages(1)
    await clock.waiting(at: .seconds(3))
    #expect(await session.reconnectAttempts == 2)
    #expect(await session.subscriptions.events)
    await clock.advance(to: .seconds(3))
    await accepted.waitingForMessages(1)
    try await socketEventually { await session.pendingSubscriptionUpdateCount == 0 }
    #expect(await session.state == .connected)
    #expect(await session.reconnectAttempts == 0)
    #expect(await connector.calls == 3)
    await session.close()
}

@Test(.timeLimit(.minutes(1))) func webSocketAbandonedAutomaticHandshakeAndRestoreReleaseAllOwnedTasks() async throws {
    for restoring in [false, true] {
        let clock = SocketTestClock()
        let gate = MaintenanceOpening()
        let first = SocketTestPeer { socketReply($0) }
        let next = SocketTestPeer()
        let steps: [MaintenanceConnector.Step] = restoring ? [.peer(first), .peer(next)] : [.fail, .opening(gate)]
        let connector = MaintenanceConnector(steps)
        weak var released: WebSocketSession?
        do {
            let session = try WebSocketSession(
                endpoint: socketEndpoint(), connector: connector, clock: clock, heartbeatEnabled: false)
            released = session
            if restoring {
                try await session.connect()
                try await session.setSubscribed(.events, enabled: true)
                await first.close()
            } else {
                await #expect(throws: MaintenanceConnector.Failure.offline) { try await session.connect() }
            }
            await clock.waiting(at: .seconds(1))
            await clock.advance(to: .seconds(1))
            if restoring { await next.waitingForMessages(1) } else { await gate.waiting() }
        }
        if restoring {
            try await socketEventually { await next.closeCount == 1 }
        } else {
            try await socketEventually { await gate.cancellations == 1 }
        }
        try await socketEventually { await clock.pending == 0 }
        #expect(released == nil)
        #expect(await connector.calls == 2)
    }
}

@Test(.timeLimit(.minutes(1))) func webSocketDisablingReconnectInterruptsAutomaticHandshakeAndRestore() async throws {
    for restoring in [false, true] {
        let clock = SocketTestClock()
        let gate = MaintenanceOpening()
        let first = SocketTestPeer { socketReply($0) }
        let next = SocketTestPeer()
        let steps: [MaintenanceConnector.Step] = restoring ? [.peer(first), .peer(next)] : [.fail, .opening(gate)]
        let connector = MaintenanceConnector(steps)
        let session = try WebSocketSession(
            endpoint: socketEndpoint(), connector: connector, clock: clock, heartbeatEnabled: false)
        if restoring {
            try await session.connect()
            try await session.setSubscribed(.events, enabled: true)
            await first.close()
        } else {
            await #expect(throws: MaintenanceConnector.Failure.offline) { try await session.connect() }
        }
        await clock.waiting(at: .seconds(1))
        await clock.advance(to: .seconds(1))
        if restoring { await next.waitingForMessages(1) } else { await gate.waiting() }
        await session.setReconnectPolicy(nil)
        #expect(await session.state == .disconnected)
        #expect(await session.pendingSubscriptionUpdateCount == 0)
        try await socketEventually { await clock.pending == 0 }
        await clock.advance(to: .seconds(100))
        #expect(await connector.calls == 2)
        await session.close()
    }
}

private actor MaintenanceFaultClock: NodeClock {
    enum Failure: Error { case sleepFailed }
    private(set) var sleeps = 0
    let time: Duration
    init(time: Duration = .zero) { self.time = time }
    func now() -> Duration { time }
    func sleep(until deadline: Duration) throws {
        sleeps += 1
        throw Failure.sleepFailed
    }
}

@Test(.timeLimit(.minutes(1))) func webSocketFaultyMaintenanceClockStopsInsteadOfSpinningRetries() async throws {
    for connected in [false, true] {
        let clock = MaintenanceFaultClock()
        let peer = SocketTestPeer()
        let connector = MaintenanceConnector(connected ? [.peer(peer), .fail] : [.fail, .fail])
        let session = try WebSocketSession(endpoint: socketEndpoint(), connector: connector, clock: clock)
        let lifecycle = try await session.lifecycleEvents()
        if connected {
            try await session.connect()
        } else {
            await #expect(throws: MaintenanceConnector.Failure.offline) { try await session.connect() }
        }
        var iterator = lifecycle.makeAsyncIterator()
        while let event = try await iterator.next() {
            if case .failure(let error) = event, error is MaintenanceFaultClock.Failure { break }
        }
        try await socketEventually { await session.state == .disconnected }
        #expect(await connector.calls == 1)
        #expect(await clock.sleeps == 1)
        await session.close()
    }
}

@Test(.timeLimit(.minutes(1))) func webSocketMaintenanceRejectsDeadlineOverflowWithoutOpeningRetryLoop() async throws {
    let clock = MaintenanceFaultClock(time: .seconds(Int64.max))
    let peer = SocketTestPeer()
    let connector = MaintenanceConnector([.peer(peer), .fail])
    let session = try WebSocketSession(endpoint: socketEndpoint(), connector: connector, clock: clock)
    await #expect(throws: WebSocketError.invalidConfiguration) { try await session.connect() }
    #expect(await connector.calls == 1)
    #expect(await clock.sleeps == 0)
    #expect(await peer.closeCount == 1)
    #expect(await session.state == .disconnected)
    await session.close()
}

@Test func webSocketDefaultMaintenanceDoesNotConnectDuringConstruction() async throws {
    let connector = MaintenanceConnector([.fail])
    let session = try WebSocketSession(endpoint: socketEndpoint(), connector: connector)
    #expect(await session.heartbeatEnabled)
    #expect(await session.heartbeatInterval == WebSocketProtocol.heartbeatInterval)
    #expect(await session.heartbeatTimeout == WebSocketProtocol.heartbeatTimeout)
    #expect(await session.reconnectPolicy == .standard)
    #expect(await session.state == .disconnected)
    #expect(await connector.calls == 0)
    await session.close()
}

@Test(.timeLimit(.minutes(1))) func webSocketCancelledManualRestoreStopsDefaultAutomaticRetryIntent() async throws {
    let clock = SocketTestClock()
    let first = SocketTestPeer { socketReply($0) }
    let restoring = SocketTestPeer()
    let connector = MaintenanceConnector([.peer(first), .peer(restoring), .fail])
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: connector, clock: clock, heartbeatEnabled: false)
    try await session.connect()
    try await session.setSubscribed(.events, enabled: true)
    await first.close()
    await clock.waiting(at: .seconds(1))
    let manual = Task { try await session.connect() }
    await restoring.waitingForMessages(1)
    manual.cancel()
    await #expect(throws: CancellationError.self) { try await manual.value }
    try await socketEventually { await clock.pending == 0 }
    await clock.advance(to: .seconds(100))
    #expect(await connector.calls == 2)
    #expect(await session.state == .disconnected)
    #expect(await session.subscriptions.events)
    #expect(await session.pendingSubscriptionUpdateCount == 0)
    await session.close()
}
