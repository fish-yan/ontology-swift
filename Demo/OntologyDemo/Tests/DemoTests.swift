import Foundation
import OntSDK
import Testing

@testable import OntologyDemo

actor DemoMemoryStorage: WalletStorage {
    private var values: [String: Data] = [:]
    func load(walletID: String) -> Data? { values[walletID] }
    func create(walletID: String, snapshot: Data) throws {
        guard values[walletID] == nil else { throw WalletStorageError.alreadyExists }
        values[walletID] = snapshot
    }
    func replace(walletID: String, snapshot: Data) throws {
        guard values[walletID] != nil else { throw WalletStorageError.notFound }
        values[walletID] = snapshot
    }
    func remove(walletID: String) { values.removeValue(forKey: walletID) }
}

actor DemoTestTransport: HTTPTransport {
    var submissions = 0
    var failSubmission = false
    var lastQueryEndpoint: URL?
    private var raw: Data?
    private var holdPreExecution = false
    private var suspended = false
    private var resumeRequest: CheckedContinuation<Void, Never>?
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func failAfterReceiving() { failSubmission = true }
    func holdNextPreExecution() { holdPreExecution = true }
    func waitUntilSuspended() async {
        if suspended { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func release() {
        resumeRequest?.resume()
        resumeRequest = nil
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let input = try JSONValue(json: request.body ?? Data())
        let object = try #require(input.objectValue)
        let method = try #require(object["method"]?.stringValue)
        let parameters = object["params"]?.arrayValue ?? []
        let result: JSONValue
        switch method {
        case "sendrawtransaction" where parameters.count == 1:
            submissions += 1
            let data = try Hex.decode(#require(parameters.first?.stringValue))
            let signed = try SignedTransaction(serialized: data)
            raw = data
            if failSubmission { throw URLError(.timedOut) }
            result = .string(signed.hash.hex)
        case "sendrawtransaction":
            if holdPreExecution {
                await withCheckedContinuation { continuation in
                    resumeRequest = continuation
                    suspended = true
                    for waiter in waiters { waiter.resume() }
                    waiters.removeAll()
                }
            }
            result = .object([
                "State": .number(JSONNumber(integer: 1)), "Gas": .number(JSONNumber(integer: 1)),
                "Result": .string("01"),
            ])
        case "getrawtransaction":
            lastQueryEndpoint = request.url
            result = .string(Hex.encode(try #require(raw)))
        default: throw HTTPClientError.unsupportedOperation
        }
        let body = try JSONValue.object([
            "jsonrpc": .string("2.0"), "id": try #require(object["id"]), "error": .number(JSONNumber(integer: 0)),
            "desc": .string(""), "result": result,
        ]).encoded()
        return HTTPResponse(statusCode: 200, body: body)
    }
}

@MainActor
private func testModel() async throws -> (
    DemoModel, DemoTestTransport, UserDefaults, DemoWalletService, DemoMemoryStorage
) {
    let preferences = try #require(UserDefaults(suiteName: "org.ontsdk.demo.unit." + UUID().uuidString))
    let storage = DemoMemoryStorage()
    let transport = DemoTestTransport()
    let service = try DemoWalletService(
        configuration: KeychainWalletConfiguration(service: "org.ontsdk.demo.unit"), storage: storage,
        parameters: ScryptParameters(n: 16, r: 8, p: 1), transport: transport)
    let model = DemoModel(service: service, preferences: preferences, initialEndpoint: "https://unit.invalid")
    await model.generate()
    await model.save(password: Data("public-test-password".utf8))
    model.recipientText = try #require(model.wallet).address.base58
    model.amountText = "1000"
    return (model, transport, preferences, service, storage)
}

@Test @MainActor
func demoWalletRestoreAndWrongPasswordPreserveSnapshot() async throws {
    let (model, transport, _, _, storage) = try await testModel()
    let original = await storage.load(walletID: "primary")
    let fresh = try DemoWalletService(configuration: KeychainWalletConfiguration(service: "unit"), storage: storage)
    let restored = try await fresh.restore()
    #expect(restored == model.wallet)
    let review = try #require(await model.prepare())
    await model.sign(review, password: Data("wrong".utf8))
    #expect(model.signed == nil)
    #expect(model.error?.contains("密码") == true)
    #expect(await storage.load(walletID: "primary") == original)
    await model.sign(review, password: Data("public-test-password".utf8))
    #expect(model.signed?.draft == review.draft)
    #expect(await transport.submissions == 0)
}

@Test @MainActor
func demoChangingEveryTransactionFieldInvalidatesSignatures() async throws {
    let (model, _, _, _, _) = try await testModel()
    let changes: [@MainActor () -> Void] = [
        { model.endpointText = "https://different.invalid" },
        { model.recipientText += " " }, { model.amountText = "2000" },
        { model.gasPriceText = "501" }, { model.gasLimitText = "21000" }, { model.asset = .ont },
    ]
    for change in changes {
        let review = try #require(await model.prepare())
        await model.sign(review, password: Data("public-test-password".utf8))
        #expect(model.signed != nil)
        change()
        #expect(model.reviewed == nil)
        #expect(model.signed == nil)
        #expect(!model.canBroadcast(review))
    }
}

@Test @MainActor
func demoBroadcastIsExplicitOnceAndQueryUsesOriginalEndpoint() async throws {
    let (model, transport, preferences, service, _) = try await testModel()
    let review = try #require(await model.prepare())
    await model.sign(review, password: Data("public-test-password".utf8))
    #expect(await transport.submissions == 0)
    await model.broadcast(review)
    await model.broadcast(review)
    #expect(await transport.submissions == 1)
    #expect(model.receipt?.outcome == .accepted)
    let reloaded = DemoModel(service: service, preferences: preferences)
    #expect(reloaded.receipt?.hash == review.draft.hash.hex)
    reloaded.endpointText = "https://new-node.invalid"
    await reloaded.queryReceipt()
    #expect(await transport.lastQueryEndpoint == review.input.endpoint)
    #expect(reloaded.receiptQuery?.contains("已在节点") == true)
}

@Test @MainActor
func demoUncertainBroadcastRetainsHashAndDoesNotRetry() async throws {
    let (model, transport, preferences, service, _) = try await testModel()
    let review = try #require(await model.prepare())
    await model.sign(review, password: Data("public-test-password".utf8))
    await transport.failAfterReceiving()
    await model.broadcast(review)
    await model.broadcast(review)
    #expect(model.receipt?.outcome == .uncertain)
    #expect(await transport.submissions == 1)
    let reloaded = DemoModel(service: service, preferences: preferences)
    #expect(reloaded.receipt?.hash == review.draft.hash.hex)
    #expect(reloaded.receipt?.outcome == .uncertain)
    await reloaded.queryReceipt()
    #expect(reloaded.receiptQuery?.contains("已在节点") == true)
}

@Test @MainActor
func demoInFlightPreExecutionCannotRestoreInvalidatedDraft() async throws {
    let (model, transport, _, _, _) = try await testModel()
    let review = try #require(await model.prepare())
    await transport.holdNextPreExecution()
    let operation = Task { await model.preExecute(review) }
    await transport.waitUntilSuspended()
    model.gasLimitText = "22000"
    await transport.release()
    await operation.value
    #expect(model.reviewed == nil)
    #expect(model.simulation == nil)
    #expect(model.error?.contains("已改变") == true)
}

@Test
func demoMnemonicGeneratedAndImportedRoundTrip() async throws {
    let storage = DemoMemoryStorage()
    let configuration = try KeychainWalletConfiguration(service: "unit.mnemonic")
    let parameters = try ScryptParameters(n: 16, r: 8, p: 1)
    let service = try DemoWalletService(configuration: configuration, storage: storage, parameters: parameters)
    let password = Data("public-test-password".utf8)
    let generated = try await service.generate()
    _ = try await service.save(password: password)
    let fresh = try DemoWalletService(configuration: configuration, storage: storage)
    let phrase = try await fresh.exportMnemonic(password: password)
    let mnemonic = try Mnemonic(phrase: phrase)
    let derived = try Account(privateKey: HDPrivateKey.ontology(mnemonic: mnemonic).exportPrivateKey())
    #expect(derived.address == generated.address)
    let snapshot = try #require(await storage.load(walletID: "primary"))
    #expect(!snapshot.contains(Data(phrase.utf8)))
    await #expect(throws: (any Error).self) { try await fresh.exportMnemonic(password: Data("wrong".utf8)) }
    #expect(await storage.load(walletID: "primary") == snapshot)
    await #expect(throws: WalletStorageError.alreadyExists) { try await fresh.importMnemonic(phrase) }
    #expect(await storage.load(walletID: "primary") == snapshot)

    let other = try DemoWalletService(
        configuration: configuration, storage: DemoMemoryStorage(), parameters: parameters)
    let imported = try await other.importMnemonic(" \n" + phrase.replacingOccurrences(of: " ", with: "  ") + "\n")
    #expect(imported.address == generated.address)
    await #expect(throws: CryptoError.invalidMnemonic) { try await other.importMnemonic("abandon invalid") }
    let saved = try await other.save(password: password)
    #expect(saved.address == generated.address)
    #expect(try await other.exportMnemonic(password: password) == phrase)
}

@Test
func demoLegacyAndTamperedMnemonicFailWithoutChangingWallet() async throws {
    let storage = DemoMemoryStorage()
    let configuration = try KeychainWalletConfiguration(service: "unit.legacy")
    let password = Data("public-test-password".utf8)
    let parameters = try ScryptParameters(n: 16, r: 8, p: 1)
    let legacy = try WalletDocument(parameters: parameters).adding(
        AccountData(protecting: Account.generate(), password: password, parameters: parameters))
    let envelope = try WalletSnapshotEnvelope(walletID: "primary", wallet: legacy.jsonValue)
    try await storage.create(walletID: "primary", snapshot: envelope.serialized())
    let service = try DemoWalletService(configuration: configuration, storage: storage)
    _ = try await service.restore()
    await #expect(throws: DemoFailure.mnemonicUnavailable) { try await service.exportMnemonic(password: password) }
    #expect(await storage.load(walletID: "primary") == (try envelope.serialized()))

    let generatedStorage = DemoMemoryStorage()
    let generated = try DemoWalletService(
        configuration: configuration, storage: generatedStorage, parameters: parameters)
    _ = try await generated.generate()
    _ = try await generated.save(password: password)
    let raw = try #require(await generatedStorage.load(walletID: "primary"))
    let snapshot = try WalletSnapshotEnvelope(serialized: raw)
    var fields = try #require(snapshot.wallet.objectValue)
    var metadata = try #require(fields["demoMnemonic"]?.objectValue)
    let encoded = try #require(metadata["ciphertext"]?.stringValue)
    var ciphertext = try #require(Data(base64Encoded: encoded))
    ciphertext[ciphertext.count - 1] ^= 1
    metadata["ciphertext"] = .string(ciphertext.base64EncodedString())
    fields["demoMnemonic"] = .object(metadata)
    let changed = try snapshot.replacingWallet(.object(fields)).serialized()
    try await generatedStorage.replace(walletID: "primary", snapshot: changed)
    let reopened = try DemoWalletService(configuration: configuration, storage: generatedStorage)
    await #expect(throws: (any Error).self) { try await reopened.exportMnemonic(password: password) }
    #expect(await generatedStorage.load(walletID: "primary") == changed)
}
