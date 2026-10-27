import Foundation

public struct WebSocketReconnectPolicy: Sendable, Equatable {
    public let initialDelay: Duration
    public let maximumDelay: Duration
    public let maximumAttempts: Int?
    public static let standard = Self()
    private init() {
        initialDelay = .seconds(1)
        maximumDelay = .seconds(30)
        maximumAttempts = nil
    }
    public init(
        initialDelay: Duration = .seconds(1), maximumDelay: Duration = .seconds(30), maximumAttempts: Int? = nil
    ) throws {
        guard initialDelay > .zero, maximumDelay >= initialDelay, maximumDelay <= .seconds(Int64.max),
            maximumAttempts.map({ $0 > 0 }) ?? true
        else { throw WebSocketError.invalidConfiguration }
        self.initialDelay = initialDelay
        self.maximumDelay = maximumDelay
        self.maximumAttempts = maximumAttempts
    }
    func delay(attempt: Int) -> Duration {
        var delay = initialDelay
        var remaining = max(attempt - 1, 0)
        while remaining > 0, delay < maximumDelay {
            if delay >= maximumDelay - delay { return maximumDelay }
            delay += delay
            remaining -= 1
        }
        return delay
    }
}
