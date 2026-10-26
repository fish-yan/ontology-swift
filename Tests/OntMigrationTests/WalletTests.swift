import Foundation
import OntCore
import OntCrypto
import OntWallet
import Testing

@Test func nativeWalletRoundTripsMatchGo() async throws {
    try await WalletVectors.load().verify(context: CryptoContext(), group: "native")
}

private func walletAccount(_ scalar: UInt8, label: String = "", parameters: ScryptParameters) throws -> AccountData {
    let account = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([scalar]))
    return try AccountData(protecting: account, password: Data([1]), label: label, parameters: parameters)
}

@Test func walletDocumentDefaultsLabelsAndMetadataStayConsistent() throws {
    let parameters = try ScryptParameters(n: 16, r: 8, p: 1)
    let first = try walletAccount(1, label: "first", parameters: parameters)
    let second = try walletAccount(2, label: "second", parameters: parameters)
    #expect(WalletDocument.defaultName == "MyWallet" && WalletDocument.defaultVersion == "1.1")
    #expect(try WalletDocument(version: "future", parameters: parameters).version == "future")
    let original = try WalletDocument(parameters: parameters).adding(first).adding(second)
    #expect(original.defaultAccount?.address == first.address)
    #expect(try original.account(goIndex: 1).isDefault)
    #expect(throws: WalletError.cannotDeleteDefault) { try original.removingAccount(address: first.address) }
    let renamed = try original.updatingAccount(address: first.address, label: "renamed", scheme: .sha3With256BitsECDSA)
    #expect(try renamed.account(label: "renamed").scheme == .sha3With256BitsECDSA)
    #expect(throws: WalletError.accountNotFound) { try renamed.account(label: "first") }
    #expect(throws: WalletError.duplicateAccountLabel) {
        try original.updatingAccount(address: first.address, label: "second")
    }
    #expect(throws: CryptoError.incompatibleScheme) {
        try original.updatingAccount(address: first.address, scheme: .ed25519)
    }
    let swapped = try renamed.settingDefaultAccount(address: second.address)
    #expect(try swapped.removingAccount(address: first.address).accounts.count == 1)
    #expect(try original.account(label: "first").scheme == .sha256ECDSA)
    #expect(try original.adding(first).jsonValue == original.jsonValue)
    var fields = try #require(original.jsonValue.objectValue)
    fields["accounts"] = .array([first.jsonValue, first.jsonValue])
    #expect(throws: WalletError.duplicateAccount) { try WalletDocument(jsonValue: .object(fields)) }
    fields["accounts"] = .array([
        try first.updating(isDefault: true).jsonValue, try second.updating(isDefault: true).jsonValue,
    ])
    #expect(throws: WalletError.multipleDefaultAccounts) { try WalletDocument(jsonValue: .object(fields)) }
    fields["accounts"] = .array([first.jsonValue, second.jsonValue])
    fields["vendor"] = .number(try JSONNumber("9007199254740993"))
    let imported = try WalletDocument(jsonValue: .object(fields))
    #expect(!imported.accounts[0].isDefault && imported.defaultAccount?.address == first.address)
    #expect(throws: WalletError.cannotDeleteDefault) { try imported.removingAccount(address: first.address) }
    #expect(try imported.updating(name: "copy").jsonValue.objectValue?["vendor"] == fields["vendor"])
    fields["Scrypt"] = fields["scrypt"]
    #expect(throws: WalletError.invalidMetadata) { try WalletDocument(jsonValue: .object(fields)) }
    #expect(throws: WalletError.invalidMetadata) { try WalletDocument(json: Data("{}".utf8)) }
    for index in [Int.min, 0, 3, Int.max] {
        #expect(throws: WalletError.indexOutOfRange) { try original.account(goIndex: index) }
    }
}

@Test func walletIdentityDefaultsAndLabelsAreValidated() throws {
    let parameters = try ScryptParameters(n: 16, r: 8, p: 1)
    let first = try Identity(id: IdentityID(nonce: Data([1])), parameters: parameters).updating(label: "first")
    let second = try Identity(id: IdentityID(nonce: Data([2])), parameters: parameters).updating(label: "second")
    let original = try WalletDocument(parameters: parameters).adding(first).adding(second)
    #expect(try original.identity(goIndex: 1).isDefault)
    #expect(throws: WalletError.cannotDeleteDefault) { try original.removingIdentity(id: first.id) }
    #expect(throws: WalletError.duplicateIdentity) { try original.adding(first) }
    #expect(throws: WalletError.duplicateIdentityLabel) { try original.updatingIdentity(id: first.id, label: "second") }
    let renamed = try original.updatingIdentity(id: first.id, label: "renamed")
    #expect(try renamed.identity(label: "renamed").id == first.id)
    #expect(throws: WalletError.identityNotFound) { try renamed.identity(label: "first") }
    let swapped = try renamed.settingDefaultIdentity(id: second.id)
    #expect(try swapped.removingIdentity(id: first.id).identities.count == 1)
    #expect(original.defaultIdentity?.id == first.id)
}

@Test func walletActorSerializesMutationsAndSharesSessions() async throws {
    let storage = WalletTestStorage()
    let repository = WalletRepository(storage: storage)
    let document = try WalletDocument(parameters: ScryptParameters(n: 16, r: 8, p: 1))
    let wallet = try await repository.create(walletID: "one", document: document)
    async let first = repository.open(walletID: "one")
    async let second = repository.open(walletID: "one")
    #expect(try await first === second)
    try await withThrowingTaskGroup(of: Void.self) { group in
        for index in 0..<50 { group.addTask { try await wallet.update(extra: "update-\(index)") } }
        try await group.waitForAll()
    }
    #expect(try await wallet.revision() == 50)
    #expect(await storage.writes == 51)
    let bytes = try #require(await storage.load(walletID: "one"))
    let persisted = try WalletSnapshotEnvelope(serialized: bytes, expectedWalletID: "one")
    #expect(try await persisted.wallet == wallet.snapshot().jsonValue)
    let reopened = try await WalletRepository(storage: storage).open(walletID: "one")
    #expect(try await reopened.revision() == 50)
    #expect(try await reopened.exportJSON() == wallet.exportJSON())
}

@Test func walletFailedWritesAndPasswordsPreserveCommittedSnapshot() async throws {
    let storage = WalletTestStorage()
    let parameters = try ScryptParameters(n: 16, r: 8, p: 1)
    let data = try walletAccount(1, parameters: parameters)
    let wallet = try await WalletRepository(storage: storage).create(
        walletID: "one", document: WalletDocument(parameters: parameters).adding(data))
    let before = try await wallet.exportJSON()
    await storage.failNextWrite()
    await #expect(throws: WalletTestError.injected) {
        try await wallet.changeAccountPassword(address: data.address, oldPassword: Data([1]), newPassword: Data([2]))
    }
    #expect(try await wallet.exportJSON() == before)
    #expect(try await wallet.revision() == 0)
    #expect(try await wallet.account(address: data.address, password: Data([1])).publicKey == data.publicKey)
    await #expect(throws: CryptoError.decryptionFailed) {
        try await wallet.changeAccountPassword(address: data.address, oldPassword: Data([3]), newPassword: Data([2]))
    }
    #expect(try await wallet.exportJSON() == before)
    try await wallet.changeAccountPassword(address: data.address, oldPassword: Data([1]), newPassword: Data([2]))
    #expect(try await wallet.revision() == 1)
    await #expect(throws: CryptoError.decryptionFailed) {
        try await wallet.account(address: data.address, password: Data([1]))
    }
    let signature = try await wallet.sign(address: data.address, input: .message(Data([1])), password: Data([2]))
    #expect(try data.publicKey.verify(signature, for: .message(Data([1]))))
}

@Test func walletCancellationAfterCommitKeepsMemoryAndQueuedChangesConsistent() async throws {
    let storage = WalletTestStorage()
    let wallet = try await WalletRepository(storage: storage).create(walletID: "one", document: WalletDocument())
    let started = await storage.pauseNextReplacement()
    let committing = Task { try await wallet.update(name: "committed") }
    var iterator = started.makeAsyncIterator()
    _ = await iterator.next()
    #expect(try await wallet.snapshot().name == "MyWallet")
    let gate = AsyncStream<Void>.makeStream()
    let cancelled = Task {
        for await _ in gate.stream { break }
        try await wallet.update(extra: "must not commit")
    }
    cancelled.cancel()
    gate.continuation.finish()
    committing.cancel()
    await storage.resumeReplacement()
    try await committing.value
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(try await wallet.snapshot().name == "committed")
    #expect(try await wallet.snapshot().extra.isEmpty)
    #expect(try await wallet.revision() == 1)
    #expect(await storage.writes == 2)
}

@Test func walletRepositoryValidatesImportAndRemovalDoesNotExposeStaleSession() async throws {
    let storage = WalletTestStorage()
    let repository = WalletRepository(storage: storage)
    await #expect(throws: WalletError.invalidMetadata) {
        try await repository.importWallet(walletID: "one", json: Data("{}".utf8))
    }
    #expect(await storage.writes == 0)
    let wallet = try await repository.create(walletID: "one", document: WalletDocument())
    await #expect(throws: WalletStorageError.alreadyExists) {
        try await repository.create(walletID: "one", document: WalletDocument())
    }
    await storage.failNextWrite()
    await #expect(throws: WalletTestError.injected) { try await repository.remove(walletID: "one") }
    #expect(try await repository.open(walletID: "one") === wallet)
    try await repository.remove(walletID: "one")
    await #expect(throws: WalletError.walletClosed) { try await wallet.snapshot() }
    await #expect(throws: WalletError.walletClosed) { try await wallet.update(name: "stale") }
    await #expect(throws: WalletStorageError.notFound) { try await repository.open(walletID: "one") }
    let replacement = try await repository.create(walletID: "one", document: WalletDocument(name: "replacement"))
    #expect(replacement !== wallet)
    #expect(try await replacement.snapshot().name == "replacement")
}

@Test func walletImportAuthenticatesBeforeWritingAndBulkChangesAreAtomic() async throws {
    let storage = WalletTestStorage()
    let repository = WalletRepository(storage: storage)
    let parameters = try ScryptParameters(n: 16, r: 8, p: 1)
    let sourceParameters = try ScryptParameters(n: 32, r: 8, p: 1)
    let first = try walletAccount(1, label: "name", parameters: parameters)
    let second = try walletAccount(2, label: "name", parameters: sourceParameters)
    let third = try walletAccount(3, label: "name", parameters: sourceParameters)
    let original = try WalletDocument(parameters: parameters).adding(first)
    await #expect(throws: WalletError.passwordCountMismatch) {
        try await repository.importWallet(walletID: "one", json: original.encoded(), passwords: WalletImportPasswords())
    }
    await #expect(throws: CryptoError.decryptionFailed) {
        try await repository.importWallet(
            walletID: "one", json: original.encoded(),
            passwords: WalletImportPasswords(accounts: [first.address: Data([2])]))
    }
    #expect(await storage.writes == 0)
    let wallet = try await repository.importWallet(
        walletID: "one", json: original.encoded(),
        passwords: WalletImportPasswords(accounts: [first.address: Data([1])]))
    await #expect(throws: CryptoError.decryptionFailed) {
        try await wallet.importAccounts([second, third], passwords: [Data([1]), Data([2])])
    }
    #expect(try await wallet.snapshot().accounts.count == 1)
    #expect(try await wallet.revision() == 0)
    try await wallet.importAccounts([second, third], passwords: [Data([1]), Data([1])])
    let imported = try await wallet.snapshot()
    #expect(imported.accounts.map(\.label) == ["name", "name_1", "name_2"])
    #expect(imported.accounts.allSatisfy { $0.scryptParameters == parameters })
    #expect(try imported.account(address: third.address).account(password: Data([1])).publicKey == third.publicKey)
    #expect(try await wallet.revision() == 1)
    #expect(await storage.writes == 2)
    let exported = try await wallet.exportAccounts(
        addresses: [second.address, third.address], passwords: [Data([1]), Data([1])], parameters: sourceParameters)
    let exportedDocument = try WalletDocument(json: exported)
    #expect(exportedDocument.accounts.count == 2 && exportedDocument.identities.isEmpty)
    #expect(exportedDocument.scryptParameters == sourceParameters)
    #expect(exportedDocument.defaultAccount?.address == second.address)
    #expect(
        try exportedDocument.account(address: second.address).account(password: Data([1])).publicKey == second.publicKey
    )
    await #expect(throws: WalletError.passwordCountMismatch) {
        try await wallet.exportAccounts(addresses: [first.address], passwords: [])
    }
    #expect(try await wallet.revision() == 1)
}

@Test func walletFactoriesAndIdentityChangesPersistEncryptedValues() async throws {
    let storage = WalletTestStorage()
    let repository = WalletRepository(storage: storage)
    let parameters = try ScryptParameters(n: 16, r: 8, p: 1)
    let wallet = try await repository.create(walletID: "one", document: WalletDocument(parameters: parameters))
    let first = try await wallet.newAccount(password: Data([1]), label: "first")
    let wif = try PrivateKey(rawRepresentation: Data(repeating: 0, count: 31) + Data([2])).exportWIF()
    let second = try await wallet.newAccount(wif: wif, password: Data([1]), label: "second")
    try await wallet.updateAccount(
        address: first.address, label: "renamed", isLocked: true, scheme: .sha3With256BitsECDSA)
    try await wallet.setDefaultAccount(address: second.address)
    try await wallet.removeAccount(address: first.address)
    #expect(try await wallet.snapshot().accounts.count == 1)
    let identity = try await wallet.newIdentity(password: Data([1]), descriptor: .ed25519, scheme: .ed25519)
    let controller = try await wallet.controller(identityID: identity.id, controllerID: "1", password: Data([1]))
    #expect(controller.scheme == .ed25519 && identity.isDefault)
    let other = try Identity.generate(parameters: parameters)
    try await wallet.addIdentity(other)
    try await wallet.updateIdentity(id: other.id, label: "label", isLocked: true)
    try await wallet.setDefaultIdentity(id: other.id)
    try await wallet.removeIdentity(id: identity.id)
    let replacement = try await wallet.snapshot().identity(id: other.id).updating(extra: .array([.string("retained")]))
    try await wallet.replaceIdentity(replacement)
    #expect(try await wallet.snapshot().identity(label: "label").extra == replacement.extra)
    let reopened = try await WalletRepository(storage: storage).open(walletID: "one")
    #expect(try await reopened.exportJSON() == wallet.exportJSON())
}
