import Foundation
import OntCore
import OntCrypto
import OntWallet
import Testing

struct WalletVectors: Decodable {
    struct Record: Decodable {
        let id: String
        let native: Bool
        let privateHex: String
        let passwordHex: String
        let walletJSON: String
    }
    struct OutputRecord: Encodable {
        let id: String
        let walletJSON: String
        let signatureHex: String
    }
    struct Output: Encodable {
        let group: String
        let records: [OutputRecord]
    }
    let goSDKRevision: String
    let source: String
    let records: [Record]

    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "wallet", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    func verify(context: CryptoContext, group: String) async throws {
        #expect(records.count == 19)
        #expect(goSDKRevision == "7be3a87f67896f1f18a0c404107896d244d00f4a")
        let storage = WalletTestStorage()
        let repository = WalletRepository(storage: storage, context: context)
        var output: [OutputRecord] = []
        for record in records where record.native == (group == "native") {
            let password = try Hex.decode(record.passwordHex)
            let document = try WalletDocument(json: Data(record.walletJSON.utf8), context: context)
            let account = try #require(document.accounts.first)
            let identity = try #require(document.identities.first)
            let controller = try #require(identity.controllers.first)
            let passwords = WalletImportPasswords(
                accounts: [account.address: password], controllers: [identity.id: [controller.id: password]])
            let wallet = try await repository.importWallet(
                walletID: record.id, json: Data(record.walletJSON.utf8), passwords: passwords)
            #expect(try await wallet.snapshot().defaultAccount?.address == account.address)
            #expect(try await wallet.snapshot().defaultIdentity?.id == identity.id)
            #expect(try await wallet.revision() == 0)
            #expect(
                try await wallet.account(address: account.address, password: password).exportPrivateKey()
                    .exportSerialized() == Hex.decode(record.privateHex))
            #expect(
                try await wallet.controller(identityID: identity.id, controllerID: controller.id, password: password)
                    .exportPrivateKey().exportSerialized() == Hex.decode(record.privateHex))
            #expect(try await wallet.defaultAccount(password: password).publicKey == account.publicKey)
            #expect(try await wallet.account(label: account.label, password: password).publicKey == account.publicKey)
            #expect(try await wallet.account(goIndex: 1, password: password).publicKey == account.publicKey)
            let signature = try await wallet.sign(
                address: account.address, input: .message(Data("wallet Go interop".utf8)), password: password)
            let exported = try await wallet.exportJSON()
            #expect(try JSONValue(json: exported) == document.jsonValue)
            #expect(
                document.jsonValue.objectValue?["vendor"]?.objectValue?["integer"]
                    == .number(try JSONNumber("9007199254740993")))
            let reopened = try await WalletRepository(storage: storage, context: context).open(walletID: record.id)
            #expect(try await reopened.exportJSON() == exported)
            output.append(
                OutputRecord(
                    id: record.id, walletJSON: String(decoding: exported, as: UTF8.self),
                    signatureHex: Hex.encode(signature.serialized)))
        }
        #expect(output.count == (group == "native" ? 13 : 6))
        if let path = ProcessInfo.processInfo.environment[
            group == "native" ? "ONT_WALLET_NATIVE_RECORDS" : "ONT_WALLET_EXTRA_RECORDS"]
        {
            try JSONEncoder().encode(Output(group: group, records: output)).write(
                to: URL(fileURLWithPath: path), options: .atomic)
        }
    }
}
