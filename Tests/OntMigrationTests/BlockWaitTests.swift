import Foundation
import OntClient
import OntCore
import Testing

private actor ManualNodeClock: NodeClock {
    private var time: Duration = .zero
    private var sleepers: [UUID: (Duration, CheckedContinuation<Void, any Error>)] = [:]
    private var observers: [(Duration, CheckedContinuation<Void, Never>)] = []
    func now() -> Duration { time }
    func sleep(until deadline: Duration) async throws {
        try Task.checkCancellation()
        if deadline <= time { return }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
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
    func advance(to deadline: Duration) {
        precondition(deadline >= time)
        time = deadline
        let due = sleepers.filter { $0.value.0 <= time }
        for (id, value) in due {
            sleepers.removeValue(forKey: id)
            value.1.resume()
        }
    }
    var pending: Int { sleepers.count }
}

private actor HeightSequence: NodeQueryClient {
    enum Failure: Error { case temporary }
    private var values: [UInt32?]
    private(set) var calls = 0
    init(_ values: [UInt32?]) { self.values = values }
    func query(_ query: NodeQuery) throws -> JSONValue {
        calls += 1
        guard !values.isEmpty, let next = values.removeFirst() else { throw Failure.temporary }
        return .number(JSONNumber(integer: .init(next)))
    }
    func submit(serializedTransaction: Data, preExecute: Bool) throws -> JSONValue { throw Failure.temporary }
}

@Test(.timeLimit(.minutes(1))) func blockWaitUsesMonotonicClockIgnoresTransientFailureAndRollback() async throws {
    let clock = ManualNodeClock()
    let backend = HeightSequence([10, 9, nil, 12])
    let client = try NodeClient(backend: backend)
    let options = try BlockWaitOptions(timeout: .seconds(10))
    let task = Task { try await client.waitForBlocks(options, clock: clock) }
    for value in 1...3 {
        await clock.waiting(at: .seconds(value))
        await clock.advance(to: .seconds(value))
    }
    #expect(try await task.value == 12)
    #expect(await backend.calls == 4)
    #expect(await clock.pending == 0)
}

@Test(.timeLimit(.minutes(1))) func blockWaitTimeoutAndCancellationReleaseClockSleepers() async throws {
    let clock = ManualNodeClock()
    let backend = HeightSequence([UInt32.max, UInt32.max, UInt32.max])
    let client = try NodeClient(backend: backend)
    let task = Task {
        try await client.waitForBlocks(BlockWaitOptions(timeout: .seconds(3), blockCount: 1), clock: clock)
    }
    for value in 1...3 {
        await clock.waiting(at: .seconds(value))
        await clock.advance(to: .seconds(value))
    }
    await #expect(throws: BlockWaitError.timedOut(lastHeight: .max)) { try await task.value }
    #expect(await clock.pending == 0)
    let cancelledClock = ManualNodeClock()
    let unavailable = try NodeClient(backend: HeightSequence([]))
    let other = Task {
        try await unavailable.waitForBlocks(BlockWaitOptions(timeout: .seconds(10)), clock: cancelledClock)
    }
    // An initial query failure must propagate immediately.
    await #expect(throws: HeightSequence.Failure.temporary) { try await other.value }
    #expect(await cancelledClock.pending == 0)
    let fresh = try NodeClient(backend: HeightSequence([1]))
    let cancelled = Task {
        try await fresh.waitForBlocks(BlockWaitOptions(timeout: .seconds(10)), clock: cancelledClock)
    }
    await cancelledClock.waiting(at: .seconds(1))
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(await cancelledClock.pending == 0)
    #expect(throws: BlockWaitError.invalidConfiguration) { try BlockWaitOptions(timeout: .zero) }
    #expect(throws: BlockWaitError.invalidConfiguration) {
        try BlockWaitOptions(timeout: .seconds(1), pollInterval: .zero)
    }
    #expect(try BlockWaitOptions(timeout: .seconds(1), blockCount: 0).blockCount == 2)
}

private actor SuspendedHeight: NodeQueryClient {
    private var started = false
    private var observers: [CheckedContinuation<Void, Never>] = []
    private(set) var cancellations = 0
    func query(_ query: NodeQuery) async throws -> JSONValue {
        started = true
        for observer in observers { observer.resume() }
        observers.removeAll()
        do {
            try await Task.sleep(for: .seconds(3600))
            return .number(JSONNumber(integer: 1))
        } catch {
            cancellations += 1
            throw error
        }
    }
    func waitUntilStarted() async {
        if started { return }
        await withCheckedContinuation { observers.append($0) }
    }
    func submit(serializedTransaction: Data, preExecute: Bool) throws -> JSONValue {
        throw NodeClientError.invalidResult
    }
}

@Test(.timeLimit(.minutes(1))) func blockWaitDeadlineCancelsInFlightInitialQuery() async throws {
    let backend = SuspendedHeight()
    let client = try NodeClient(backend: backend)
    let clock = ManualNodeClock()
    let task = Task {
        try await client.waitForBlocks(BlockWaitOptions(timeout: .seconds(2)), clock: clock)
    }
    await backend.waitUntilStarted()
    await clock.waiting(at: .seconds(2))
    await clock.advance(to: .seconds(2))
    await #expect(throws: BlockWaitError.timedOut(lastHeight: nil)) { try await task.value }
    #expect(await backend.cancellations == 1)
    #expect(await clock.pending == 0)

    let cancelledBackend = SuspendedHeight()
    let cancelledClock = ManualNodeClock()
    let cancelledClient = try NodeClient(backend: cancelledBackend)
    let cancelled = Task {
        try await cancelledClient.waitForBlocks(BlockWaitOptions(timeout: .seconds(2)), clock: cancelledClock)
    }
    await cancelledBackend.waitUntilStarted()
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(await cancelledBackend.cancellations == 1)
    #expect(await cancelledClock.pending == 0)
}
