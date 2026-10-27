import Foundation
import OntClient
import OntCore
import Testing

actor SocketTestPeer: WebSocketConnection, WebSocketConnector {
    private(set) var messages: [JSONValue] = []
    private(set) var closeCount = 0
    private(set) var maximumConcurrentWrites = 0
    private var activeWrites = 0
    private var closed = false
    var isConnected: Bool { !closed }
    private var incoming: [Data] = []
    private var receiver: (UUID, CheckedContinuation<Data, any Error>)?
    private var sendWaiters: [UUID: CheckedContinuation<Void, any Error>] = [:]
    private var observers: [(Int, CheckedContinuation<Void, Never>)] = []
    private let blockWrites: Bool
    private let responder: (@Sendable (JSONValue) throws -> JSONValue?)?

    init(blockWrites: Bool = false, responder: (@Sendable (JSONValue) throws -> JSONValue?)? = nil) {
        self.blockWrites = blockWrites
        self.responder = responder
    }
    func connect(to endpoint: URL, maximumMessageBytes: Int) throws -> any WebSocketConnection {
        try Task.checkCancellation()
        guard !closed else { throw WebSocketError.closed }
        return self
    }
    func send(_ data: Data) async throws {
        try Task.checkCancellation()
        guard !closed else { throw WebSocketError.closed }
        let value = try JSONValue(json: data)
        messages.append(value)
        activeWrites += 1
        maximumConcurrentWrites = max(maximumConcurrentWrites, activeWrites)
        defer { activeWrites -= 1 }
        let ready = observers.filter { $0.0 <= messages.count }
        observers.removeAll { $0.0 <= messages.count }
        for observer in ready { observer.1.resume() }
        if let response = try responder?(value) { try inject(response) }
        if blockWrites {
            let id = UUID()
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                    if Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        sendWaiters[id] = continuation
                    }
                }
            } onCancel: {
                Task { await self.cancelSend(id) }
            }
        }
        try Task.checkCancellation()
        guard !closed else { throw WebSocketError.closed }
    }
    private func cancelSend(_ id: UUID) {
        sendWaiters.removeValue(forKey: id)?.resume(throwing: CancellationError())
    }
    func releaseWrites() {
        let waiters = Array(sendWaiters.values)
        sendWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }
    func receive() async throws -> Data {
        try Task.checkCancellation()
        guard !closed else { throw WebSocketError.closed }
        if !incoming.isEmpty { return incoming.removeFirst() }
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                precondition(receiver == nil)
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    receiver = (id, continuation)
                }
            }
        } onCancel: {
            Task { await self.cancelReceive(id) }
        }
    }
    private func cancelReceive(_ id: UUID) {
        guard receiver?.0 == id else { return }
        let continuation = receiver?.1
        receiver = nil
        continuation?.resume(throwing: CancellationError())
    }
    func inject(_ value: JSONValue) throws { inject(data: try value.encoded()) }
    func inject(data: Data) {
        if let receiver {
            self.receiver = nil
            receiver.1.resume(returning: data)
        } else {
            incoming.append(data)
        }
    }
    func close() {
        guard !closed else { return }
        closed = true
        closeCount += 1
        let continuation = receiver?.1
        receiver = nil
        continuation?.resume(throwing: WebSocketError.closed)
        let waiters = Array(sendWaiters.values)
        sendWaiters.removeAll()
        for waiter in waiters { waiter.resume(throwing: WebSocketError.closed) }
    }
    func waitingForMessages(_ count: Int) async {
        if messages.count >= count { return }
        await withCheckedContinuation { observers.append((count, $0)) }
    }
}

func socketReply(_ request: JSONValue, result: JSONValue = .null, action: String? = nil, code: Int64 = 0) -> JSONValue {
    .object([
        "Id": request.objectValue?["Id"] ?? .string(""),
        "Action": action.map(JSONValue.string) ?? request.objectValue?["Action"] ?? .string(""),
        "Error": .number(JSONNumber(integer: .init(code))), "Desc": .string("capture"),
        "Version": .string(WebSocketProtocol.version), "Result": result,
    ])
}

func socketEndpoint() throws -> URL { try #require(URL(string: "ws://127.0.0.1:12345/")) }

func socketEventually(_ condition: @Sendable () async -> Bool) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: .seconds(3))
    while !(await condition()) {
        guard clock.now < deadline else {
            Issue.record("WebSocket state did not settle")
            return
        }
        try await Task.sleep(for: .milliseconds(1))
    }
}

actor SocketTestClock: NodeClock {
    private var time: Duration = .zero
    private var sleepers: [UUID: (Duration, CheckedContinuation<Void, any Error>)] = [:]
    private var observers: [(Duration, CheckedContinuation<Void, Never>)] = []
    func now() -> Duration { time }
    func sleep(until deadline: Duration) async throws {
        try Task.checkCancellation()
        if deadline <= time { return }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                sleepers[id] = (deadline, continuation)
                let ready = observers.filter { $0.0 == deadline }
                observers.removeAll { $0.0 == deadline }
                for observer in ready { observer.1.resume() }
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }
    private func cancel(_ id: UUID) { sleepers.removeValue(forKey: id)?.1.resume(throwing: CancellationError()) }
    func waiting(at deadline: Duration) async {
        if sleepers.values.contains(where: { $0.0 == deadline }) { return }
        await withCheckedContinuation { observers.append((deadline, $0)) }
    }
    func advance(to value: Duration) {
        precondition(value >= time)
        time = value
        let due = sleepers.filter { $0.value.0 <= time }
        for (id, value) in due {
            sleepers.removeValue(forKey: id)
            value.1.resume()
        }
    }
    var pending: Int { sleepers.count }
}
