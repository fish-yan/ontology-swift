import Foundation
import OntClient
import OntCore
import Testing

actor SocketSequenceConnector: WebSocketConnector {
    private var peers: [SocketTestPeer]
    private(set) var connectionCount = 0
    init(_ peers: [SocketTestPeer]) { self.peers = peers }
    func connect(to endpoint: URL, maximumMessageBytes: Int) throws -> any WebSocketConnection {
        try Task.checkCancellation()
        guard !peers.isEmpty else { throw WebSocketError.notConnected }
        connectionCount += 1
        return peers.removeFirst()
    }
}

@Test(.timeLimit(.minutes(1))) func webSocketConcurrentSubscriptionUpdatesPreserveAllAcknowledgedChanges() async throws
{
    let peer = SocketTestPeer { socketReply($0) }
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, heartbeatEnabled: false, reconnectPolicy: nil)
    try await session.connect()
    try await withThrowingTaskGroup(of: Void.self) { group in
        group.addTask { try await session.setSubscribed(.events, enabled: true) }
        group.addTask { try await session.setSubscribed(.rawBlocks, enabled: true) }
        group.addTask { try await session.setSubscribed(.jsonBlocks, enabled: true) }
        group.addTask { try await session.setSubscribed(.blockTransactions, enabled: true) }
        for address in ["A", "B", "e\u{301}", "é"] { group.addTask { try await session.addContractFilter(address) } }
        try await group.waitForAll()
    }
    let snapshot = await session.subscriptions
    #expect(snapshot.events && snapshot.rawBlocks && snapshot.jsonBlocks && snapshot.blockTransactions)
    #expect(snapshot.contracts.count == 4)
    #expect(snapshot.containsContract("A") && snapshot.containsContract("B"))
    #expect(snapshot.containsContract("e\u{301}") && snapshot.containsContract("é"))
    let frames = await peer.messages
    #expect(frames.count == 8)
    #expect(frames.last?.objectValue?["ContractsFilter"] == .array(snapshot.contracts.map(JSONValue.string)))
    try await session.addContractFilter("A")
    try await session.removeContractFilter("missing")
    try await session.setSubscribed(.events, enabled: true)
    #expect(await peer.messages.count == 8)
    try await session.setSubscribed(.events, enabled: false)
    try await session.setSubscribed(.rawBlocks, enabled: false)
    try await session.setSubscribed(.jsonBlocks, enabled: false)
    try await session.setSubscribed(.blockTransactions, enabled: false)
    #expect(await session.subscriptions.events == false)
    #expect(await session.pendingSubscriptionUpdateCount == 0)
    await session.close()
}

@Test(.timeLimit(.minutes(1))) func webSocketRejectedSubscriptionPreservesSnapshotAndFilterOrder() async throws {
    let peer = SocketTestPeer { request in
        let contracts = request.objectValue?["ContractsFilter"]?.arrayValue ?? []
        return socketReply(request, code: contracts == [.string("B")] ? 9 : 0)
    }
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, heartbeatEnabled: false, reconnectPolicy: nil)
    try await session.connect()
    try await session.replaceSubscriptions(WebSocketSubscriptions(contracts: ["A", "B"], events: true))
    await #expect(throws: WebSocketError.remote(code: 9, description: "capture", result: .null)) {
        try await session.removeContractFilter("A")
    }
    #expect(await session.subscriptions.contracts == ["A", "B"])
    #expect(await session.subscriptions.events)
    #expect(await session.state == .connected)
    #expect(await session.pendingSubscriptionUpdateCount == 0)
    await session.close()
}

@Test(.timeLimit(.minutes(1))) func webSocketQueuedSubscriptionCancellationDoesNotMutateOrSend() async throws {
    let peer = SocketTestPeer()
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, heartbeatEnabled: false, reconnectPolicy: nil)
    try await session.connect()
    let first = Task { try await session.setSubscribed(.events, enabled: true) }
    await peer.waitingForMessages(1)
    let queued = Task { try await session.addContractFilter("cancelled") }
    try await socketEventually { await session.pendingSubscriptionUpdateCount == 2 }
    queued.cancel()
    await #expect(throws: CancellationError.self) { try await queued.value }
    #expect(await session.pendingSubscriptionUpdateCount == 1)
    #expect(await peer.messages.count == 1)
    try await peer.inject(socketReply(#require(await peer.messages.first)))
    try await first.value
    #expect(await session.subscriptions.events)
    #expect(await session.subscriptions.contracts.isEmpty)
    #expect(await session.pendingSubscriptionUpdateCount == 0)
    await session.close()
}

@Test(.timeLimit(.minutes(1))) func webSocketSubscriptionTimeoutDisconnectsWithoutCommittingUncertainState()
    async throws
{
    let peer = SocketTestPeer()
    let clock = SocketTestClock()
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, clock: clock, heartbeatEnabled: false, reconnectPolicy: nil)
    try await session.connect()
    let first = Task { try await session.setSubscribed(.events, enabled: true) }
    await peer.waitingForMessages(1)
    try await socketEventually { await session.bufferedRequestBytes == 0 }
    let second = Task { try await session.addContractFilter("queued") }
    try await socketEventually { await session.pendingSubscriptionUpdateCount == 2 }
    await clock.waiting(at: .seconds(10))
    await clock.advance(to: .seconds(10))
    await #expect(throws: WebSocketError.timedOut) { try await first.value }
    await #expect(throws: WebSocketError.timedOut) { try await second.value }
    #expect(await session.subscriptions == WebSocketSubscriptions())
    #expect(await session.pendingSubscriptionUpdateCount == 0)
    #expect(await session.state == .disconnected)
    #expect(await peer.messages.count == 1)
    await session.close()
}

@Test(.timeLimit(.minutes(1))) func webSocketReconnectRestoresOneSnapshotBeforeQueuedUpdates() async throws {
    let firstPeer = SocketTestPeer { socketReply($0) }
    let secondPeer = SocketTestPeer()
    let connector = SocketSequenceConnector([firstPeer, secondPeer])
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: connector, heartbeatEnabled: false, reconnectPolicy: nil)
    try await session.connect()
    let snapshot = WebSocketSubscriptions(contracts: ["A"], events: true, rawBlocks: true)
    try await session.replaceSubscriptions(snapshot)
    await firstPeer.close()
    try await socketEventually { await session.state == .disconnected }
    let reconnect = Task { try await session.connect() }
    await secondPeer.waitingForMessages(1)
    let restore = try #require(await secondPeer.messages.first)
    #expect(restore.objectValue?["Action"] == .string("subscribe"))
    #expect(restore.objectValue?["ContractsFilter"] == .array([.string("A")]))
    let update = Task { try await session.setSubscribed(.blockTransactions, enabled: true) }
    try await socketEventually { await session.pendingSubscriptionUpdateCount == 2 }
    #expect(await secondPeer.messages.count == 1)
    try await secondPeer.inject(socketReply(restore))
    try await reconnect.value
    await secondPeer.waitingForMessages(2)
    let changed = try #require(await secondPeer.messages.last)
    #expect(changed.objectValue?["SubscribeRawBlock"] == .boolean(true))
    #expect(changed.objectValue?["SubscribeEvent"] == .boolean(true))
    #expect(changed.objectValue?["SubscribeBlockTxHashs"] == .boolean(true))
    try await secondPeer.inject(socketReply(changed))
    try await update.value
    #expect(await secondPeer.messages.count == 2)
    #expect(await connector.connectionCount == 2)
    #expect(await session.subscriptions.blockTransactions)
    await session.close()
}

@Test(.timeLimit(.minutes(1))) func webSocketCloseDuringSubscriptionRestoreReleasesOwnerAndWaiters() async throws {
    let firstPeer = SocketTestPeer { socketReply($0) }
    let nextPeer = SocketTestPeer()
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: SocketSequenceConnector([firstPeer, nextPeer]), heartbeatEnabled: false,
        reconnectPolicy: nil)
    try await session.connect()
    try await session.setSubscribed(.events, enabled: true)
    await firstPeer.close()
    try await socketEventually { await session.state == .disconnected }
    let reconnect = Task { try await session.connect() }
    await nextPeer.waitingForMessages(1)
    let waiting = Task { try await session.addContractFilter("new") }
    try await socketEventually { await session.pendingSubscriptionUpdateCount == 2 }
    await session.close()
    await #expect(throws: WebSocketError.closed) { try await reconnect.value }
    await #expect(throws: WebSocketError.closed) { try await waiting.value }
    #expect(await session.pendingSubscriptionUpdateCount == 0)
    #expect(await session.subscriptions.events)
    #expect(await session.subscriptions.contracts.isEmpty)
    #expect(await session.state == .closed)
}

@Test func webSocketSnapshotEqualityUsesGoUTF8RatherThanCanonicalEquivalence() {
    let composed = WebSocketSubscriptions(contracts: ["é"])
    let decomposed = WebSocketSubscriptions(contracts: ["e\u{301}"])
    #expect(composed != decomposed)
    #expect(WebSocketSubscriptions() != WebSocketSubscriptions(contracts: []))
}

@Test(.timeLimit(.minutes(1))) func webSocketActiveSubscriptionCancellationDisconnectsAndKeepsCommittedState()
    async throws
{
    let peer = SocketTestPeer()
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, heartbeatEnabled: false, reconnectPolicy: nil)
    try await session.connect()
    let active = Task { try await session.addContractFilter("uncertain") }
    await peer.waitingForMessages(1)
    try await socketEventually { await session.bufferedRequestBytes == 0 }
    let queued = Task { try await session.setSubscribed(.events, enabled: true) }
    try await socketEventually { await session.pendingSubscriptionUpdateCount == 2 }
    active.cancel()
    await #expect(throws: CancellationError.self) { try await active.value }
    await #expect(throws: CancellationError.self) { try await queued.value }
    #expect(await session.subscriptions == WebSocketSubscriptions())
    #expect(await session.state == .disconnected)
    #expect(await session.pendingSubscriptionUpdateCount == 0)
    #expect(await peer.messages.count == 1)
    await session.close()
}

@Test(.timeLimit(.minutes(1))) func webSocketSubscriptionQueueIsBoundedAndDisconnectedUpdatesDoNotCommit() async throws
{
    let peer = SocketTestPeer()
    let session = try WebSocketSession(
        endpoint: socketEndpoint(), connector: peer, limits: WebSocketLimits(maximumPendingRequests: 1),
        heartbeatEnabled: false, reconnectPolicy: nil)
    await #expect(throws: WebSocketError.notConnected) { try await session.addContractFilter("offline") }
    #expect(await session.pendingSubscriptionUpdateCount == 0)
    #expect(await session.subscriptions.contracts.isEmpty)
    try await session.connect()
    try await session.replaceSubscriptions(WebSocketSubscriptions(contracts: []))
    #expect(await session.subscriptions == WebSocketSubscriptions(contracts: []))
    #expect(await peer.messages.isEmpty)
    let first = Task { try await session.addContractFilter("A") }
    await peer.waitingForMessages(1)
    let queued = Task { try await session.addContractFilter("B") }
    try await socketEventually { await session.pendingSubscriptionUpdateCount == 2 }
    await #expect(throws: WebSocketError.overloaded) { try await session.addContractFilter("C") }
    queued.cancel()
    await #expect(throws: CancellationError.self) { try await queued.value }
    await session.close()
    await #expect(throws: WebSocketError.closed) { try await first.value }
    #expect(await session.subscriptions.contracts.isEmpty)
    #expect(await session.pendingSubscriptionUpdateCount == 0)
}
