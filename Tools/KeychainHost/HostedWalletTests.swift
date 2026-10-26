import Foundation
import OntSDK
import Testing

/// Small, public test keys and passwords. No network or production assets.
@Test func hostedKeychainWalletLifecycle() async throws {
    let configuration = try KeychainWalletConfiguration(
        service: "org.ont-sdk.tests.hosted.\(UUID().uuidString)", maximumSnapshotBytes: 2048)
    let walletID = UUID().uuidString
    let fixture = try await writeAndCloseTestWallet(configuration: configuration, walletID: walletID)
    let repository = WalletRepository(configuration: configuration)
    do {
        let wallet = try await repository.open(walletID: walletID)
        #expect(try await wallet.revision() == 2)
        #expect(try await wallet.snapshot().name == "committed")
        let recovered = try await wallet.account(address: fixture.address, password: Data([2]))
        #expect(recovered.publicKey == fixture.publicKey)
        let input = SigningInput.message(Data("hosted Keychain signature".utf8))
        #expect(
            try await fixture.publicKey.verify(
                wallet.sign(address: fixture.address, input: input, password: Data([2])), for: input))
        try await repository.remove(walletID: walletID)
        #expect(try await KeychainWalletStorage(configuration: configuration).load(walletID: walletID) == nil)
    } catch {
        try? await repository.remove(walletID: walletID)
        throw error
    }
}

private struct PersistedTestWallet: Sendable {
    let address: Address
    let publicKey: PublicKey
}

/// Returning from this function releases the first repository/session owner.
private func writeAndCloseTestWallet(configuration: KeychainWalletConfiguration, walletID: String) async throws
    -> PersistedTestWallet
{
    let parameters = try ScryptParameters(n: 16, r: 8, p: 1)
    let account = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([1]))
    let data = try AccountData(protecting: account, password: Data([1]), parameters: parameters)
    let repository = WalletRepository(configuration: configuration)
    let wallet = try await repository.create(
        walletID: walletID, document: WalletDocument(parameters: parameters).adding(data))
    do {
        let original = try await wallet.exportJSON()
        await #expect(throws: CryptoError.decryptionFailed) {
            try await wallet.changeAccountPassword(
                address: account.address, oldPassword: Data([3]), newPassword: Data([2]))
        }
        #expect(try await wallet.exportJSON() == original)
        do {
            try await wallet.update(name: String(repeating: "x", count: 5000))
            Issue.record("Oversized Keychain snapshot unexpectedly committed")
        } catch WalletStorageError.snapshotTooLarge(let maximum, let actual) {
            #expect(maximum == configuration.maximumSnapshotBytes && actual > maximum)
        }
        #expect(try await wallet.exportJSON() == original)
        #expect(try await wallet.revision() == 0)
        try await wallet.changeAccountPassword(address: account.address, oldPassword: Data([1]), newPassword: Data([2]))
        try await wallet.update(name: "committed")
        #expect(try await wallet.revision() == 2)
        return PersistedTestWallet(address: account.address, publicKey: account.publicKey)
    } catch {
        try? await repository.remove(walletID: walletID)
        throw error
    }
}
