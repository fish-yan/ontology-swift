import Dispatch
import Foundation

/// Serial execution for synchronous Keychain calls and expensive KDF work.
/// Once dispatched, an operation returns its actual result even if the caller
/// is cancelled; a successful commit must not be mistaken for a failed write.
public final class WalletWorkQueue: Sendable {
    private let queue: DispatchQueue

    public init(label: String = "org.ont-sdk.wallet.work") {
        queue = DispatchQueue(label: label, qos: .userInitiated)
    }

    public func run<Value: Sendable>(_ operation: @escaping @Sendable () throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result(catching: operation))
            }
        }
    }

    /// Read-only/derivation callers may discard a result after cancellation.
    /// Do not use this method for operations that commit state.
    public func compute<Value: Sendable>(_ operation: @escaping @Sendable () throws -> Value) async throws -> Value {
        let value = try await run(operation)
        try Task.checkCancellation()
        return value
    }
}
