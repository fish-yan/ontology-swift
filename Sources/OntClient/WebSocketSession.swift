import Foundation
import OntCore
import OntCrypto

public struct WebSocketLimits: Sendable {
    public let requestTimeout: Duration
    public let maximumPendingRequests: Int
    public let maximumRequestBytes: Int
    public let maximumResponseBytes: Int
    public let maximumQueuedBytes: Int
    public let maximumStreams: Int
    public let maximumStreamBufferCapacity: Int
    public init(
        requestTimeout: Duration = WebSocketProtocol.requestTimeout, maximumPendingRequests: Int = 1024,
        maximumRequestBytes: Int = 4 * 1024 * 1024, maximumResponseBytes: Int = 40 * 1024 * 1024,
        maximumQueuedBytes: Int = 8 * 1024 * 1024, maximumStreams: Int = 32, maximumStreamBufferCapacity: Int = 1024
    ) throws {
        guard requestTimeout > .zero, requestTimeout <= .seconds(Int64.max), maximumPendingRequests > 0,
            maximumRequestBytes > 0, maximumResponseBytes > 0, maximumQueuedBytes > 0, maximumStreams > 0,
            maximumStreamBufferCapacity > 0
        else { throw WebSocketError.invalidConfiguration }
        self.requestTimeout = requestTimeout
        self.maximumPendingRequests = maximumPendingRequests
        self.maximumRequestBytes = maximumRequestBytes
        self.maximumResponseBytes = maximumResponseBytes
        self.maximumQueuedBytes = maximumQueuedBytes
        self.maximumStreams = maximumStreams
        self.maximumStreamBufferCapacity = maximumStreamBufferCapacity
    }
}

public enum WebSocketConnectionState: Sendable, Equatable { case disconnected, connecting, connected, closed }

/// One reader and one serialized writer. Pending continuations, deadlines and
/// connection generations are actor-owned; no request is implicitly resent.
public actor WebSocketSession {
    public let endpoint: URL
    public let limits: WebSocketLimits
    public private(set) var state: WebSocketConnectionState = .disconnected
    public private(set) var requestTimeout: Duration
    public var pendingRequestCount: Int { pending.count }
    public var bufferedRequestBytes: Int { queuedBytes }
    private let connector: any WebSocketConnector
    private let clock: any NodeClock
    private let identifierPrefix = UUID().uuidString
    private var identifier: UInt64 = 0
    private var generation = UUID()
    private var connection: (any WebSocketConnection)?
    private var connecting: Task<any WebSocketConnection, any Error>?
    private var reader: Task<Void, Never>?
    private var writer: Task<Void, Never>?
    private struct Packet: Sendable {
        let id: String
        let token: UUID
        let bytes: Data
        let deadline: Duration
    }
    private enum ReplyRecipient: Sendable {
        case caller(CheckedContinuation<WebSocketResponse, any Error>)
        case heartbeat
        case restoration(UUID)
    }
    private struct Pending: Sendable {
        let action: String
        let token: UUID
        let recipient: ReplyRecipient
        let timer: Task<Void, Never>
    }
    private struct Writing: Sendable {
        let packet: Packet
        let timer: Task<Void, Never>
    }
    private var pending: [String: Pending] = [:]
    private var queue: [Packet] = []
    private var writing: Writing?
    private var queuedBytes = 0
    public let heartbeatEnabled: Bool
    public private(set) var heartbeatInterval: Duration
    public private(set) var heartbeatTimeout: Duration
    public private(set) var reconnectPolicy: WebSocketReconnectPolicy?
    public private(set) var reconnectAttempts = 0
    private var connectionRequested = false
    private var connectionIntent = UUID()
    private var lastReceived: Duration = .zero
    private var lastHeartbeat: Duration = .zero
    private var heartbeatTimer: Task<Void, Never>?
    private var heartbeatTimerToken: UUID?
    private var heartbeatID: String?
    private var reconnectTask: Task<Void, Never>?
    private var reconnectToken: UUID?
    private var restoring = false
    private var automaticRestoring = false
    public private(set) var subscriptions = WebSocketSubscriptions()
    public var eventObserverCount: Int { eventStreams.count }
    public var lifecycleObserverCount: Int { lifecycleStreams.count }
    public var pendingSubscriptionUpdateCount: Int { subscriptionWaiters.count + (subscriptionOwner == nil ? 0 : 1) }
    private let context: CryptoContext
    private let eventDecodingLimits: DecodingLimits
    private var eventStreams = WebSocketStreams<WebSocketEvent>()
    private var lifecycleStreams = WebSocketStreams<WebSocketLifecycleEvent>()
    private var hasSubscriptionSnapshot = false
    private var subscriptionOwner: UUID?
    private struct SubscriptionWaiter: Sendable {
        let id: UUID
        let continuation: CheckedContinuation<Void, any Error>
    }
    private var subscriptionWaiters: [SubscriptionWaiter] = []

    public init(
        endpoint: URL, connector: (any WebSocketConnector)? = nil, limits: WebSocketLimits? = nil,
        clock: any NodeClock = ContinuousNodeClock(), context: CryptoContext = CryptoContext(),
        eventDecodingLimits: DecodingLimits? = nil, heartbeatEnabled: Bool = true,
        heartbeatInterval: Duration = WebSocketProtocol.heartbeatInterval,
        heartbeatTimeout: Duration = WebSocketProtocol.heartbeatTimeout,
        reconnectPolicy: WebSocketReconnectPolicy? = .standard
    ) throws {
        try validateWebSocketEndpoint(endpoint)
        guard heartbeatInterval > .zero, heartbeatInterval <= .seconds(Int64.max), heartbeatTimeout > .zero,
            heartbeatTimeout <= .seconds(Int64.max)
        else { throw WebSocketError.invalidConfiguration }
        let limits = try limits ?? WebSocketLimits()
        self.endpoint = endpoint
        self.connector = try connector ?? URLSessionWebSocketConnector()
        self.limits = limits
        requestTimeout = limits.requestTimeout
        self.clock = clock
        self.context = context
        self.eventDecodingLimits = try eventDecodingLimits ?? DecodingLimits()
        self.heartbeatEnabled = heartbeatEnabled
        self.heartbeatInterval = heartbeatInterval
        self.heartbeatTimeout = heartbeatTimeout
        self.reconnectPolicy = reconnectPolicy
    }
    deinit {
        heartbeatTimer?.cancel()
        reconnectTask?.cancel()
        eventStreams.finish()
        lifecycleStreams.finish()
        for waiter in subscriptionWaiters { waiter.continuation.resume(throwing: WebSocketError.closed) }
        connecting?.cancel()
        reader?.cancel()
        writer?.cancel()
        writing?.timer.cancel()
        for request in pending.values {
            request.timer.cancel()
            if case .caller(let continuation) = request.recipient {
                continuation.resume(throwing: WebSocketError.closed)
            }
        }
        if let connection { Task { await connection.close() } }
    }
    public func setRequestTimeout(_ timeout: Duration) throws {
        guard timeout > .zero, timeout <= .seconds(Int64.max) else { throw WebSocketError.invalidConfiguration }
        requestTimeout = timeout
    }
    public func connect() async throws {
        try Task.checkCancellation()
        guard state != .closed else { throw WebSocketError.closed }
        guard state == .disconnected else { throw WebSocketError.alreadyConnected }
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectToken = nil
        reconnectAttempts = 0
        connectionRequested = true
        let intent = UUID()
        connectionIntent = intent
        state = .connecting
        lifecycleStreams.yield(.stateChanged(.connecting))
        let epoch = UUID()
        generation = epoch
        let endpoint = endpoint
        let connector = connector
        let maximum = limits.maximumResponseBytes
        let task = Task {
            let connection = try await connector.connect(to: endpoint, maximumMessageBytes: maximum)
            do {
                try Task.checkCancellation()
                return connection
            } catch {
                await connection.close()
                throw error
            }
        }
        connecting = task
        do {
            let opened = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            guard generation == epoch, state == .connecting else {
                await opened.close()
                throw WebSocketError.closed
            }
            let now = await clock.now()
            guard generation == epoch, state == .connecting, !Task.isCancelled else {
                await opened.close()
                if Task.isCancelled { throw CancellationError() }
                throw WebSocketError.closed
            }
            do { try install(opened, now: now, epoch: epoch, restore: hasSubscriptionSnapshot) } catch {
                await opened.close()
                throw error
            }
            if hasSubscriptionSnapshot {
                try await restoreSubscriptions(epoch: epoch)
                restoring = false
            }
            reconnectAttempts = 0
            try Task.checkCancellation()
            try scheduleHeartbeat(epoch: epoch)
        } catch {
            let cancelled = Task.isCancelled || error is CancellationError
            if cancelled, connectionIntent == intent {
                // A reader failure can change the transport generation before
                // this caller observes cancellation. Stop retries for its intent.
                connectionRequested = false
                await disconnect(CancellationError(), terminal: false, retry: false)
                throw CancellationError()
            }
            if generation == epoch {
                await disconnect(
                    error, terminal: false, retry: !cancelled && (error as? WebSocketError) != .invalidConfiguration)
            }
            throw error
        }
    }
    public func close() async { await disconnect(WebSocketError.closed, terminal: true) }

    public func request(_ method: WebSocketMethod, parameters: [String: JSONValue] = [:]) async throws
        -> WebSocketResponse
    {
        try await request(action: method.rawValue, parameters: parameters)
    }
    public func request(action: String, parameters: [String: JSONValue] = [:]) async throws -> WebSocketResponse {
        try Task.checkCancellation()
        guard state == .connected else { throw state == .closed ? WebSocketError.closed : WebSocketError.notConnected }
        let epoch = generation
        let timeout = requestTimeout
        let now = await clock.now()
        try Task.checkCancellation()
        guard generation == epoch, state == .connected else { throw WebSocketError.notConnected }
        let packet = try makePacket(action: action, parameters: parameters, now: now, timeout: timeout)
        let id = packet.id
        let token = packet.token
        let result: WebSocketResponse = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                register(packet, action: action, recipient: .caller(continuation), epoch: epoch)
            }
        } onCancel: {
            Task { await self.cancelled(id, token: token, epoch: epoch) }
        }
        try Task.checkCancellation()
        return result
    }
    public func call(_ method: WebSocketMethod, parameters: [String: JSONValue] = [:]) async throws -> JSONValue {
        let response = try await request(method, parameters: parameters)
        guard let result = response.result else { throw WebSocketError.missingResult }
        return result
    }

    private func startWriter(epoch: UUID) {
        guard writer == nil, let connection else { return }
        let clock = clock
        writer = Task { [weak self, connection, clock] in
            while !Task.isCancelled {
                guard let packet = await self?.takePacket(epoch: epoch) else { return }
                if await clock.now() >= packet.deadline {
                    await self?.expired(packet.id, token: packet.token, epoch: epoch)
                    return
                }
                guard await self?.canWrite(packet, epoch: epoch) == true else { return }
                do {
                    try await connection.send(packet.bytes)
                    await self?.sent(packet, epoch: epoch)
                } catch {
                    await self?.connectionFailed(error, epoch: epoch)
                    return
                }
            }
        }
    }
    private func takePacket(epoch: UUID) -> Packet? {
        guard generation == epoch, state == .connected else { return nil }
        while !queue.isEmpty {
            let packet = queue.removeFirst()
            guard let request = pending[packet.id], request.token == packet.token else { continue }
            writing = Writing(packet: packet, timer: request.timer)
            return packet
        }
        writer = nil
        return nil
    }
    private func canWrite(_ packet: Packet, epoch: UUID) -> Bool {
        generation == epoch && state == .connected && writing?.packet.token == packet.token
            && pending[packet.id]?.token == packet.token
    }
    private func sent(_ packet: Packet, epoch: UUID) {
        guard generation == epoch, writing?.packet.token == packet.token else { return }
        queuedBytes -= packet.bytes.count
        if pending[packet.id] == nil { writing?.timer.cancel() }
        writing = nil
    }
    private func finish(_ id: String, token: UUID, result: Result<WebSocketResponse, any Error>) async {
        guard let request = pending[id], request.token == token else { return }
        pending.removeValue(forKey: id)
        if writing?.packet.token != token { request.timer.cancel() }
        if let index = queue.firstIndex(where: { $0.token == token }) {
            queuedBytes -= queue.remove(at: index).bytes.count
        }
        switch request.recipient {
        case .caller(let continuation): continuation.resume(with: result)
        case .heartbeat:
            heartbeatID = nil
            if case .failure(let error) = result { lifecycleStreams.yield(.failure(error)) }
            do { try scheduleHeartbeat(epoch: generation) } catch {
                await disconnect(error, terminal: false, retry: false)
            }
        case .restoration(let owner):
            releaseSubscription(owner)
            switch result {
            case .success:
                restoring = false
                automaticRestoring = false
                reconnectAttempts = 0
                lifecycleStreams.yield(.subscriptionsRestored)
                do { try scheduleHeartbeat(epoch: generation) } catch {
                    await disconnect(error, terminal: false, retry: false)
                }
            case .failure(let error): await disconnect(error, terminal: false)
            }
        }
    }
    private func received(_ data: Data, epoch: UUID) async -> Bool {
        guard generation == epoch, state == .connected else { return false }
        do {
            let now = await clock.now()
            guard generation == epoch, state == .connected else { return false }
            guard now >= lastReceived else { throw WebSocketError.invalidConfiguration }
            lastReceived = now
            lastHeartbeat = now
            try scheduleHeartbeat(epoch: epoch)
            guard data.count <= limits.maximumResponseBytes else { throw WebSocketError.responseTooLarge }
            let json = try JSONValue(
                json: data,
                limits: JSONLimits(
                    maximumBytes: limits.maximumResponseBytes, maximumStringBytes: limits.maximumResponseBytes))
            guard json.objectValue != nil else { throw WebSocketError.invalidEnvelope }
            let response = try WebSocketResponse(jsonValue: json)
            if response.id.isEmpty {
                do {
                    eventStreams.yield(
                        try WebSocketEvent(response: response, context: context, limits: eventDecodingLimits))
                } catch { lifecycleStreams.yield(.failure(error)) }
                return true
            }
            guard let request = pending[response.id] else { return true }
            let result: Result<WebSocketResponse, any Error>
            if !response.action.isEmpty, response.action != request.action {
                result = .failure(WebSocketError.mismatchedAction(expected: request.action, actual: response.action))
            } else if response.errorCode != WebSocketProtocol.successCode {
                result = .failure(
                    WebSocketError.remote(
                        code: response.errorCode, description: response.description, result: response.result))
            } else {
                result = .success(response)
            }
            await finish(response.id, token: request.token, result: result)
            return true
        } catch {
            await connectionFailed(error, epoch: epoch)
            return false
        }
    }
    private func expired(_ id: String, token: UUID, epoch: UUID) async {
        guard generation == epoch else { return }
        await finish(id, token: token, result: .failure(WebSocketError.timedOut))
        if writing?.packet.token == token { await disconnect(WebSocketError.writeInterrupted, terminal: false) }
    }
    private func deadlineFailed(_ id: String, token: UUID, epoch: UUID, error: any Error) async {
        guard generation == epoch else { return }
        await finish(id, token: token, result: .failure(error))
        if writing?.packet.token == token { await disconnect(error, terminal: false) }
    }
    private func cancelled(_ id: String, token: UUID, epoch: UUID) async {
        guard generation == epoch, pending[id]?.token == token else { return }
        await finish(id, token: token, result: .failure(CancellationError()))
        if writing?.packet.token == token { await disconnect(WebSocketError.writeInterrupted, terminal: false) }
    }
    private func connectionFailed(_ error: any Error, epoch: UUID) async {
        guard generation == epoch else { return }
        await disconnect(error, terminal: false)
    }
    private func disconnect(_ error: any Error, terminal: Bool, retry: Bool = true) async {
        if state == .closed { return }
        generation = UUID()
        let closedEpoch = generation
        heartbeatTimer?.cancel()
        heartbeatTimer = nil
        heartbeatTimerToken = nil
        heartbeatID = nil
        restoring = false
        automaticRestoring = false
        let retrying = reconnectTask
        reconnectTask = nil
        reconnectToken = nil
        retrying?.cancel()
        if terminal { connectionRequested = false }
        state = terminal ? .closed : .disconnected
        if !terminal { lifecycleStreams.yield(.failure(error)) }
        lifecycleStreams.yield(.stateChanged(state))
        if terminal {
            eventStreams.finish()
            lifecycleStreams.finish()
        }
        subscriptionOwner = nil
        let waiting = subscriptionWaiters
        subscriptionWaiters.removeAll()
        for waiter in waiting { waiter.continuation.resume(throwing: error) }
        let old = connection
        connection = nil
        let opening = connecting
        connecting = nil
        opening?.cancel()
        reader?.cancel()
        reader = nil
        writer?.cancel()
        writer = nil
        writing?.timer.cancel()
        writing = nil
        queue.removeAll()
        queuedBytes = 0
        let requests = Array(pending.values)
        pending.removeAll()
        for request in requests {
            request.timer.cancel()
            if case .caller(let continuation) = request.recipient { continuation.resume(throwing: error) }
        }
        if let old { await old.close() }
        if let opening, case .success(let opened) = await opening.result { await opened.close() }
        if let retrying { await retrying.value }
        if !terminal, retry, generation == closedEpoch, state == .disconnected { scheduleReconnect() }
    }
}

// MARK: - Bounded event and lifecycle observers

extension WebSocketSession {
    /// Observing does not change the session's explicit node subscription.
    /// Use one consumer per returned stream; create another stream to multicast.
    public func events(
        actions: Set<WebSocketPushAction> = Set(WebSocketPushAction.allCases),
        bufferCapacity: Int = WebSocketProtocol.bufferCapacity
    ) throws -> AsyncThrowingStream<WebSocketEvent, any Error> {
        try validateObserver(capacity: bufferCapacity)
        guard !actions.isEmpty else { throw WebSocketError.invalidConfiguration }
        return eventStreams.make(
            capacity: bufferCapacity, accepts: { actions.contains($0.action) },
            terminated: { [weak self] id in
                Task { await self?.removeEventObserver(id) }
            })
    }
    public func lifecycleEvents(bufferCapacity: Int = 64) throws -> AsyncThrowingStream<
        WebSocketLifecycleEvent, any Error
    > {
        try validateObserver(capacity: bufferCapacity)
        return lifecycleStreams.make(
            capacity: bufferCapacity, initial: .stateChanged(state),
            terminated: { [weak self] id in
                Task { await self?.removeLifecycleObserver(id) }
            })
    }
    private func validateObserver(capacity: Int) throws {
        guard state != .closed else { throw WebSocketError.closed }
        guard capacity > 0, capacity <= limits.maximumStreamBufferCapacity else {
            throw WebSocketError.invalidConfiguration
        }
        guard eventStreams.count + lifecycleStreams.count < limits.maximumStreams else {
            throw WebSocketError.overloaded
        }
    }
    private func removeEventObserver(_ id: UUID) { eventStreams.remove(id) }
    private func removeLifecycleObserver(_ id: UUID) { lifecycleStreams.remove(id) }
}

// MARK: - Transactional subscription snapshots

extension WebSocketSession {
    public func replaceSubscriptions(_ snapshot: WebSocketSubscriptions) async throws {
        try await modifySubscriptions { $0 = snapshot }
    }
    public func setSubscribed(_ topic: WebSocketSubscriptionTopic, enabled: Bool) async throws {
        try await modifySubscriptions { next in
            switch topic {
            case .events: next.events = enabled
            case .rawBlocks: next.rawBlocks = enabled
            case .jsonBlocks: next.jsonBlocks = enabled
            case .blockTransactions: next.blockTransactions = enabled
            }
        }
    }
    public func addContractFilter(_ address: String) async throws {
        try await modifySubscriptions { $0.addContract(address) }
    }
    public func removeContractFilter(_ address: String) async throws {
        try await modifySubscriptions { $0.removeContract(address) }
    }
    private func modifySubscriptions(_ update: @Sendable (inout WebSocketSubscriptions) -> Void) async throws {
        let owner = UUID()
        try await acquireSubscription(owner)
        defer { releaseSubscription(owner) }
        try Task.checkCancellation()
        guard state == .connected else { throw state == .closed ? WebSocketError.closed : WebSocketError.notConnected }
        let epoch = generation
        var next = subscriptions
        update(&next)
        guard !next.hasSameRequest(as: subscriptions) else {
            // Go status JSON distinguishes nil and [], although both produce the
            // same ContractsFilter wire value. Keep explicit local metadata.
            subscriptions = next
            return
        }
        do {
            _ = try await request(.subscribe, parameters: next.requestParameters)
            try Task.checkCancellation()
            guard generation == epoch, state == .connected else { throw WebSocketError.notConnected }
            subscriptions = next
            hasSubscriptionSnapshot = true
        } catch {
            // A timeout/cancellation may follow server application of the snapshot.
            // Reconnect from the last acknowledged state instead of guessing.
            if generation == epoch {
                if case WebSocketError.remote = error {} else { await disconnect(error, terminal: false) }
            }
            throw error
        }
    }
    private func acquireSubscription(_ id: UUID) async throws {
        try Task.checkCancellation()
        guard state != .closed else { throw WebSocketError.closed }
        if subscriptionOwner == nil {
            subscriptionOwner = id
            return
        }
        guard subscriptionWaiters.count < limits.maximumPendingRequests else { throw WebSocketError.overloaded }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    subscriptionWaiters.append(SubscriptionWaiter(id: id, continuation: continuation))
                }
            }
        } onCancel: {
            Task { await self.cancelSubscriptionWaiter(id) }
        }
    }
    private func releaseSubscription(_ id: UUID) {
        guard subscriptionOwner == id else { return }
        subscriptionOwner = nil
        guard !subscriptionWaiters.isEmpty else { return }
        let next = subscriptionWaiters.removeFirst()
        subscriptionOwner = next.id
        next.continuation.resume()
    }
    private func cancelSubscriptionWaiter(_ id: UUID) {
        guard let index = subscriptionWaiters.firstIndex(where: { $0.id == id }) else { return }
        subscriptionWaiters.remove(at: index).continuation.resume(throwing: CancellationError())
    }
    private func restoreSubscriptions(epoch: UUID) async throws {
        let owner = UUID()
        try await acquireSubscription(owner)
        defer { releaseSubscription(owner) }
        try Task.checkCancellation()
        guard generation == epoch, state == .connected else { throw WebSocketError.notConnected }
        _ = try await request(.subscribe, parameters: subscriptions.requestParameters)
        try Task.checkCancellation()
        guard generation == epoch, state == .connected else { throw WebSocketError.notConnected }
        lifecycleStreams.yield(.subscriptionsRestored)
    }
}

// MARK: - Shared transport and pending-reply ownership

extension WebSocketSession {
    private func install(_ opened: any WebSocketConnection, now: Duration, epoch: UUID, restore: Bool) throws {
        guard now >= .zero, now <= .seconds(Int64.max) - max(heartbeatInterval, heartbeatTimeout) else {
            throw WebSocketError.invalidConfiguration
        }
        connecting = nil
        connection = opened
        lastReceived = now
        lastHeartbeat = now
        restoring = restore
        state = .connected
        lifecycleStreams.yield(.stateChanged(.connected))
        reader = Task { [weak self, opened] in
            do {
                while !Task.isCancelled {
                    let data = try await opened.receive()
                    guard let self else {
                        await opened.close()
                        return
                    }
                    if !(await self.received(data, epoch: epoch)) { return }
                }
            } catch { await self?.connectionFailed(error, epoch: epoch) }
        }
    }
    private func makePacket(action: String, parameters: [String: JSONValue], now: Duration, timeout: Duration) throws
        -> Packet
    {
        guard now >= .zero, now <= .seconds(Int64.max) - timeout else { throw WebSocketError.invalidConfiguration }
        guard pending.count < limits.maximumPendingRequests else { throw WebSocketError.overloaded }
        let next = identifier.addingReportingOverflow(1)
        guard !next.overflow else { throw WebSocketError.requestIDExhausted }
        identifier = next.partialValue
        let id = identifierPrefix + "-" + String(identifier)
        let bytes = try WebSocketRequest(id: id, action: action, parameters: parameters).encoded(
            maximumBytes: limits.maximumRequestBytes)
        guard bytes.count <= limits.maximumQueuedBytes - queuedBytes else { throw WebSocketError.overloaded }
        return Packet(id: id, token: UUID(), bytes: bytes, deadline: now + timeout)
    }
    private func register(_ packet: Packet, action: String, recipient: ReplyRecipient, epoch: UUID) {
        let clock = clock
        let timer = Task { [weak self, clock] in
            do {
                try await clock.sleep(until: packet.deadline)
                await self?.expired(packet.id, token: packet.token, epoch: epoch)
            } catch is CancellationError {} catch {
                await self?.deadlineFailed(packet.id, token: packet.token, epoch: epoch, error: error)
            }
        }
        pending[packet.id] = Pending(action: action, token: packet.token, recipient: recipient, timer: timer)
        queue.append(packet)
        queuedBytes += packet.bytes.count
        startWriter(epoch: epoch)
    }
}

// MARK: - Heartbeats

extension WebSocketSession {
    public func setHeartbeatInterval(_ interval: Duration) throws {
        guard interval > .zero, interval <= .seconds(Int64.max),
            max(lastReceived, lastHeartbeat) <= .seconds(Int64.max) - interval
        else { throw WebSocketError.invalidConfiguration }
        heartbeatInterval = interval
        try scheduleHeartbeat(epoch: generation)
    }
    public func setHeartbeatTimeout(_ timeout: Duration) throws {
        guard timeout > .zero, timeout <= .seconds(Int64.max), lastReceived <= .seconds(Int64.max) - timeout else {
            throw WebSocketError.invalidConfiguration
        }
        heartbeatTimeout = timeout
        try scheduleHeartbeat(epoch: generation)
    }
    private func scheduleHeartbeat(epoch: UUID) throws {
        guard generation == epoch, state == .connected, heartbeatEnabled, !restoring else { return }
        guard lastReceived <= .seconds(Int64.max) - heartbeatTimeout else { throw WebSocketError.invalidConfiguration }
        let idleDeadline = lastReceived + heartbeatTimeout
        var deadline = idleDeadline
        if heartbeatID == nil {
            let last = max(lastReceived, lastHeartbeat)
            guard last <= .seconds(Int64.max) - heartbeatInterval else { throw WebSocketError.invalidConfiguration }
            deadline = min(deadline, last + heartbeatInterval)
        }
        heartbeatTimer?.cancel()
        let token = UUID()
        heartbeatTimerToken = token
        let clock = clock
        heartbeatTimer = Task { [weak self, clock] in
            do {
                try await clock.sleep(until: deadline)
                let now = await clock.now()
                try Task.checkCancellation()
                await self?.heartbeatTick(now: now, token: token, epoch: epoch)
            } catch is CancellationError {} catch {
                await self?.heartbeatClockFailed(error, token: token, epoch: epoch)
            }
        }
    }
    private func heartbeatTick(now: Duration, token: UUID, epoch: UUID) async {
        guard generation == epoch, heartbeatTimerToken == token, state == .connected else { return }
        heartbeatTimer = nil
        heartbeatTimerToken = nil
        guard now >= lastReceived, now >= lastHeartbeat else {
            await disconnect(WebSocketError.invalidConfiguration, terminal: false, retry: false)
            return
        }
        if now - lastReceived >= heartbeatTimeout {
            await disconnect(WebSocketError.heartbeatTimedOut, terminal: false)
            return
        }
        if heartbeatID == nil, now - max(lastReceived, lastHeartbeat) >= heartbeatInterval {
            lastHeartbeat = now
            do {
                let packet = try makePacket(
                    action: WebSocketMethod.heartbeat.rawValue, parameters: [:], now: now, timeout: requestTimeout)
                heartbeatID = packet.id
                register(packet, action: WebSocketMethod.heartbeat.rawValue, recipient: .heartbeat, epoch: epoch)
            } catch { lifecycleStreams.yield(.failure(error)) }
        }
        do { try scheduleHeartbeat(epoch: epoch) } catch { await disconnect(error, terminal: false, retry: false) }
    }
    private func heartbeatClockFailed(_ error: any Error, token: UUID, epoch: UUID) async {
        guard generation == epoch, heartbeatTimerToken == token else { return }
        await disconnect(error, terminal: false, retry: false)
    }
}

// MARK: - Automatic connection attempts

extension WebSocketSession {
    public func setReconnectPolicy(_ policy: WebSocketReconnectPolicy?) async {
        let active = reconnectToken != nil || automaticRestoring
        let task = reconnectTask
        reconnectTask = nil
        reconnectToken = nil
        reconnectPolicy = policy
        reconnectAttempts = 0
        task?.cancel()
        if active { await disconnect(CancellationError(), terminal: false, retry: false) }
        if let task { await task.value }
        if state == .disconnected { scheduleReconnect() }
    }
    private func scheduleReconnect() {
        guard state == .disconnected, connectionRequested, reconnectTask == nil, let policy = reconnectPolicy else {
            return
        }
        if let maximum = policy.maximumAttempts, reconnectAttempts >= maximum {
            lifecycleStreams.yield(.reconnectExhausted(attempts: reconnectAttempts))
            return
        }
        if reconnectAttempts < Int.max { reconnectAttempts += 1 }
        let delay = policy.delay(attempt: reconnectAttempts)
        let token = UUID()
        reconnectToken = token
        lifecycleStreams.yield(.reconnectScheduled(attempt: reconnectAttempts, delay: delay))
        let clock = clock
        let connector = connector
        let endpoint = endpoint
        let maximum = limits.maximumResponseBytes
        // The task owns only transport work. It never retains the session across
        // a sleep, handshake or subscription reply; those states are actor-owned.
        reconnectTask = Task { [weak self, clock, connector] in
            do {
                let now = await clock.now()
                guard now >= .zero, now <= .seconds(Int64.max) - delay else {
                    throw WebSocketError.invalidConfiguration
                }
                try await clock.sleep(until: now + delay)
                try Task.checkCancellation()
                guard let epoch = await self?.beginAutomaticAttempt(token) else { return }
                let opened = try await connector.connect(to: endpoint, maximumMessageBytes: maximum)
                do {
                    let connectedAt = await clock.now()
                    try Task.checkCancellation()
                    let adopted =
                        try await self?.adoptAutomaticConnection(opened, now: connectedAt, token: token, epoch: epoch)
                        ?? false
                    if !adopted { await opened.close() }
                } catch {
                    await opened.close()
                    throw error
                }
            } catch is CancellationError {
                if Task.isCancelled {
                    await self?.automaticAttemptCancelled(token)
                } else {
                    await self?.automaticAttemptFailed(CancellationError(), token: token)
                }
            } catch { await self?.automaticAttemptFailed(error, token: token) }
        }
    }
    private func beginAutomaticAttempt(_ token: UUID) -> UUID? {
        guard reconnectToken == token, state == .disconnected, connectionRequested, reconnectPolicy != nil else {
            return nil
        }
        let epoch = UUID()
        generation = epoch
        state = .connecting
        lifecycleStreams.yield(.stateChanged(.connecting))
        return epoch
    }
    private func adoptAutomaticConnection(_ opened: any WebSocketConnection, now: Duration, token: UUID, epoch: UUID)
        throws -> Bool
    {
        guard reconnectToken == token, generation == epoch, state == .connecting, connectionRequested else {
            return false
        }
        let restorePacket =
            try hasSubscriptionSnapshot
            ? makePacket(
                action: WebSocketMethod.subscribe.rawValue, parameters: subscriptions.requestParameters, now: now,
                timeout: requestTimeout) : nil
        try install(opened, now: now, epoch: epoch, restore: hasSubscriptionSnapshot)
        reconnectTask = nil
        reconnectToken = nil
        if let packet = restorePacket {
            automaticRestoring = true
            let owner = UUID()
            subscriptionOwner = owner
            register(packet, action: WebSocketMethod.subscribe.rawValue, recipient: .restoration(owner), epoch: epoch)
        } else {
            reconnectAttempts = 0
            try scheduleHeartbeat(epoch: epoch)
        }
        return true
    }
    private func automaticAttemptCancelled(_ token: UUID) {
        guard reconnectToken == token else { return }
        reconnectToken = nil
        reconnectTask = nil
        generation = UUID()
        state = .disconnected
        lifecycleStreams.yield(.stateChanged(.disconnected))
    }
    private func automaticAttemptFailed(_ error: any Error, token: UUID) {
        guard reconnectToken == token else { return }
        let wasConnecting = state == .connecting
        reconnectToken = nil
        reconnectTask = nil
        generation = UUID()
        state = .disconnected
        lifecycleStreams.yield(.failure(error))
        lifecycleStreams.yield(.stateChanged(.disconnected))
        if wasConnecting, (error as? WebSocketError) != .invalidConfiguration { scheduleReconnect() }
    }
}
