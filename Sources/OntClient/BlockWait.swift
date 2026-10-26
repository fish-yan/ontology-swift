import Foundation

/// One monotonic origin shared by now() and sleep(until:). Cancellation must
/// interrupt sleep; custom query backends must also honor task cancellation.
public protocol NodeClock: Sendable {
    func now() async -> Duration
    func sleep(until deadline: Duration) async throws
}

public struct ContinuousNodeClock: NodeClock {
    private let clock = ContinuousClock()
    private let origin: ContinuousClock.Instant
    public init() { origin = clock.now }
    public func now() -> Duration { origin.duration(to: clock.now) }
    public func sleep(until deadline: Duration) async throws {
        try await clock.sleep(until: origin.advanced(by: deadline))
    }
}

public struct BlockWaitOptions: Sendable {
    public let timeout: Duration
    public let pollInterval: Duration
    public let blockCount: UInt32
    public init(timeout: Duration, blockCount: UInt32 = 2, pollInterval: Duration = .seconds(1)) throws {
        guard timeout > .zero, pollInterval > .zero else { throw BlockWaitError.invalidConfiguration }
        self.timeout = timeout
        self.pollInterval = pollInterval
        self.blockCount = blockCount == 0 ? 2 : blockCount
    }
}
public enum BlockWaitError: Error, Sendable, Equatable {
    case invalidConfiguration
    case timedOut(lastHeight: UInt32?)
}

extension NodeClient {
    public func waitForBlocks(_ options: BlockWaitOptions, clock: any NodeClock = ContinuousNodeClock()) async throws
        -> UInt32
    {
        try Task.checkCancellation()
        let start = await clock.now()
        guard start >= .zero, start <= Duration.seconds(Int64.max) - options.timeout else {
            throw BlockWaitError.invalidConfiguration
        }
        let deadline = start + options.timeout
        let initial = try await height(before: deadline, clock: clock)
        var last = initial
        while true {
            try Task.checkCancellation()
            let now = await clock.now()
            guard now < deadline else { throw BlockWaitError.timedOut(lastHeight: last) }
            let remaining = deadline - now
            try await clock.sleep(until: now + min(options.pollInterval, remaining))
            guard await clock.now() < deadline else { throw BlockWaitError.timedOut(lastHeight: last) }
            do {
                let current = try await height(before: deadline, clock: clock)
                last = current
                if current >= initial, UInt64(current) - UInt64(initial) >= UInt64(options.blockCount) {
                    return current
                }
            } catch is CancellationError { throw CancellationError() } catch let error as BlockWaitError {
                if case .timedOut = error { throw BlockWaitError.timedOut(lastHeight: last) }
                throw error
            } catch {
                try Task.checkCancellation()
                // Go ignores polling failures; the deadline still bounds them.
            }
        }
    }
    private func height(before deadline: Duration, clock: any NodeClock) async throws -> UInt32 {
        try await withThrowingTaskGroup(of: HeightWaitEvent.self) { group in
            group.addTask { .height(try await currentBlockHeight()) }
            group.addTask {
                try await clock.sleep(until: deadline)
                return .deadline
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw CancellationError() }
            switch first {
            case .height(let value):
                try Task.checkCancellation()
                guard await clock.now() < deadline else { throw BlockWaitError.timedOut(lastHeight: nil) }
                return value
            case .deadline: throw BlockWaitError.timedOut(lastHeight: nil)
            }
        }
    }
}
private enum HeightWaitEvent: Sendable {
    case height(UInt32)
    case deadline
}
