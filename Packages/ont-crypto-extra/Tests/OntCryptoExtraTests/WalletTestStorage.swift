import Foundation
import OntWallet

enum WalletTestError: Error { case injected }

/// In-memory fault injection, never a substitute for actual Keychain evidence.
actor WalletTestStorage: WalletStorage {
    private var items: [String: Data] = [:]
    private var failWrite = false
    private var replacementStarted: AsyncStream<Void>.Continuation?
    private var releaseReplacement: CheckedContinuation<Void, Never>?
    private(set) var writes = 0

    func load(walletID: String) -> Data? { items[walletID] }

    func create(walletID: String, snapshot: Data) throws {
        guard items[walletID] == nil else { throw WalletStorageError.alreadyExists }
        try checkFailure()
        items[walletID] = snapshot
        writes += 1
    }

    func replace(walletID: String, snapshot: Data) async throws {
        guard items[walletID] != nil else { throw WalletStorageError.notFound }
        if let started = replacementStarted {
            replacementStarted = nil
            await withCheckedContinuation { continuation in
                releaseReplacement = continuation
                started.yield(())
                started.finish()
            }
        }
        try checkFailure()
        items[walletID] = snapshot
        writes += 1
    }

    func remove(walletID: String) throws {
        guard items[walletID] != nil else { throw WalletStorageError.notFound }
        try checkFailure()
        items.removeValue(forKey: walletID)
    }

    func failNextWrite() { failWrite = true }

    func pauseNextReplacement() -> AsyncStream<Void> {
        let signal = AsyncStream<Void>.makeStream()
        replacementStarted = signal.continuation
        return signal.stream
    }

    func resumeReplacement() {
        releaseReplacement?.resume()
        releaseReplacement = nil
    }

    private func checkFailure() throws {
        guard failWrite else { return }
        failWrite = false
        throw WalletTestError.injected
    }
}
