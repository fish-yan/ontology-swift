import Dispatch
import Foundation
import OntCore
import OntWallet
import Security
import Testing

@Test func walletSnapshotPreservesExtensionsAndRevision() throws {
    let payload = try JSONValue(
        json: Data(#"{"name":"测试钱包","version":"1.1","vendor":{"integer":9007199254740993,"decimal":1.2300e+100}}"#.utf8)
    )
    let initial = try WalletSnapshotEnvelope(walletID: "stable-id", wallet: payload)
    var fields = try #require(initial.jsonValue.objectValue)
    fields["futureEnvelopeField"] = .array([.string("retained")])
    let imported = try WalletSnapshotEnvelope(
        serialized: JSONValue.object(fields).encoded(), expectedWalletID: "stable-id")
    let replacement = try JSONValue(json: Data(#"{"name":"renamed","future":18446744073709551616}"#.utf8))
    let updated = try imported.replacingWallet(replacement)
    #expect(imported.revision == 0 && imported.wallet == payload)
    #expect(updated.revision == 1 && updated.wallet == replacement)
    #expect(updated.jsonValue.objectValue?["futureEnvelopeField"] == fields["futureEnvelopeField"])
    #expect(try JSONValue(json: imported.exportedWalletJSON()) == payload)
    #expect(try WalletSnapshotEnvelope(serialized: updated.serialized()) == updated)
    #expect(throws: WalletStorageError.walletIDMismatch) {
        try WalletSnapshotEnvelope(serialized: initial.serialized(), expectedWalletID: "other-wallet")
    }
    let exhausted = try WalletSnapshotEnvelope(walletID: "stable-id", revision: .max, wallet: payload)
    #expect(throws: WalletStorageError.revisionOverflow) { try exhausted.replacingWallet(replacement) }
}

@Test func walletSnapshotRejectsInvalidEnvelopes() throws {
    #expect(throws: WalletStorageError.invalidIdentifier) {
        try WalletSnapshotEnvelope(walletID: "", wallet: .object([:]))
    }
    #expect(throws: WalletStorageError.invalidSnapshot) {
        try WalletSnapshotEnvelope(walletID: "wallet", wallet: .array([]))
    }
    for input in ["null", "{}", #"{"schemaVersion":1,"walletID":"wallet","revision":0,"wallet":[]}"#] {
        #expect(throws: WalletStorageError.invalidSnapshot) {
            try WalletSnapshotEnvelope(serialized: Data(input.utf8))
        }
    }
    #expect(throws: WalletStorageError.unsupportedSnapshotVersion) {
        try WalletSnapshotEnvelope(
            serialized: Data(#"{"schemaVersion":2,"walletID":"wallet","revision":0,"wallet":{}}"#.utf8))
    }
    #expect(throws: JSONValueError.duplicateKey("walletID")) {
        try WalletSnapshotEnvelope(
            serialized: Data(#"{"schemaVersion":1,"walletID":"a","walletID":"b","revision":0,"wallet":{}}"#.utf8))
    }
}

@Test func keychainConfigurationRejectsInputBeforeAccess() async throws {
    #expect(throws: WalletStorageError.invalidIdentifier) { try KeychainWalletConfiguration(service: "") }
    #expect(throws: WalletStorageError.invalidIdentifier) { try KeychainWalletConfiguration(service: "a\0b") }
    #expect(throws: WalletStorageError.invalidIdentifier) { try KeychainWalletConfiguration(maximumSnapshotBytes: 0) }
    let configuration = try KeychainWalletConfiguration(
        service: "org.ont-sdk.tests.\(UUID().uuidString)", maximumSnapshotBytes: 2)
    let storage = KeychainWalletStorage(configuration: configuration)
    await #expect(throws: WalletStorageError.invalidIdentifier) { try await storage.load(walletID: "") }
    await #expect(throws: WalletStorageError.invalidIdentifier) { try await storage.remove(walletID: "a\0b") }
    await #expect(throws: WalletStorageError.snapshotTooLarge(maximum: 2, actual: 3)) {
        try await storage.create(walletID: "test", snapshot: Data([1, 2, 3]))
    }
    await #expect(throws: WalletStorageError.snapshotTooLarge(maximum: 2, actual: 3)) {
        try await storage.replace(walletID: "test", snapshot: Data([1, 2, 3]))
    }
}

@Test func walletWorkerReportsActualCommitAfterCancellation() async throws {
    let worker = WalletWorkQueue()
    let started = AsyncStream<Void>.makeStream()
    let release = DispatchSemaphore(value: 0)
    defer {
        release.signal()
        started.continuation.finish()
    }
    let task = Task {
        try await worker.run {
            #expect(!Thread.isMainThread)
            started.continuation.yield(())
            release.wait()
            return 42
        }
    }
    var iterator = started.stream.makeAsyncIterator()
    _ = await iterator.next()
    task.cancel()
    release.signal()
    #expect(try await task.value == 42)
}

@Test func walletWorkerDiscardsCancelledComputation() async throws {
    let worker = WalletWorkQueue()
    let started = AsyncStream<Void>.makeStream()
    let release = DispatchSemaphore(value: 0)
    defer {
        release.signal()
        started.continuation.finish()
    }
    let task = Task {
        try await worker.compute {
            started.continuation.yield(())
            release.wait()
            return 42
        }
    }
    var iterator = started.stream.makeAsyncIterator()
    _ = await iterator.next()
    task.cancel()
    release.signal()
    await #expect(throws: CancellationError.self) { try await task.value }
}

@Test func walletWorkerRejectsCancellationBeforeDispatch() async throws {
    let gate = AsyncStream<Void>.makeStream()
    let worker = WalletWorkQueue()
    let task = Task {
        for await _ in gate.stream { break }
        return try await worker.run { throw WalletStorageError.invalidSnapshot }
    }
    task.cancel()
    gate.continuation.finish()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(try await worker.compute { 7 } == 7)
    await #expect(throws: WalletStorageError.invalidSnapshot) {
        try await worker.run { throw WalletStorageError.invalidSnapshot }
    }
}

/// Explicitly opt in from an entitled host. Uses only a unique test service and
/// nonsecret bytes; absence of host entitlements is a failure, never a fake pass.
@Test(.enabled(if: ProcessInfo.processInfo.environment["ONT_KEYCHAIN_INTEGRATION"] == "1"))
func keychainWalletRoundTripAndAttributes() async throws {
    let configuration = try KeychainWalletConfiguration(service: "org.ont-sdk.tests.\(UUID().uuidString)")
    let storage = KeychainWalletStorage(configuration: configuration)
    let walletID = UUID().uuidString
    let first = Data("nonsecret test snapshot".utf8)
    #expect(try await storage.load(walletID: walletID) == nil)
    await #expect(throws: WalletStorageError.notFound) {
        try await storage.replace(walletID: walletID, snapshot: first)
    }
    try await storage.create(walletID: walletID, snapshot: first)
    do {
        #expect(try await storage.load(walletID: walletID) == first)
        await #expect(throws: WalletStorageError.alreadyExists) {
            try await storage.create(walletID: walletID, snapshot: first)
        }
        let attributes = try await WalletWorkQueue().run {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: configuration.service,
                kSecAttrAccount as String: walletID,
                kSecUseDataProtectionKeychain as String: true,
                kSecReturnAttributes as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
            ]
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            guard status == errSecSuccess, let values = result as? [String: Any] else {
                throw WalletStorageError.keychainStatus(status)
            }
            return (
                values[kSecAttrAccessible as String] as? String,
                values[kSecAttrSynchronizable as String] as? Bool
            )
        }
        #expect(attributes.0 == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        #expect(attributes.1 == false)
        let second = Data("updated nonsecret snapshot".utf8)
        try await storage.replace(walletID: walletID, snapshot: second)
        #expect(try await storage.load(walletID: walletID) == second)
    } catch {
        try? await storage.remove(walletID: walletID)
        throw error
    }
    try await storage.remove(walletID: walletID)
    #expect(try await storage.load(walletID: walletID) == nil)
    await #expect(throws: WalletStorageError.notFound) { try await storage.remove(walletID: walletID) }
}
