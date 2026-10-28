import CryptoKit
import Foundation
import OntSDK

/// One owner per Keychain service. Plaintext generated accounts live here only
/// until explicitly saved; decrypted signing accounts never become actor state.
actor DemoWalletService {
    private var repository: WalletRepository
    private let storage: any WalletStorage
    private let serviceName: String
    private let worker = WalletWorkQueue(label: "org.ontsdk.demo.crypto")
    private let parameters: ScryptParameters
    private let transport: (any HTTPTransport)?
    private var pendingAccount: Account?
    private var pendingMnemonic: Mnemonic?
    private var isMutating = false
    private let walletID = "primary"

    init(
        configuration: KeychainWalletConfiguration, storage: (any WalletStorage)? = nil,
        parameters: ScryptParameters? = nil, transport: (any HTTPTransport)? = nil
    ) throws {
        let storage = storage ?? KeychainWalletStorage(configuration: configuration)
        self.storage = storage
        repository = WalletRepository(storage: storage)
        serviceName = configuration.service
        self.parameters = try parameters ?? ScryptParameters()
        self.transport = transport
    }

    func generate() async throws -> DemoWalletInfo {
        try await create(phrase: nil)
    }

    func importMnemonic(_ phrase: String) async throws -> DemoWalletInfo {
        try await create(phrase: phrase)
    }

    private func create(phrase: String?) async throws -> DemoWalletInfo {
        guard !isMutating else { throw DemoFailure.operationInProgress }
        isMutating = true
        defer { isMutating = false }
        do {
            _ = try await repository.open(walletID: walletID)
            throw WalletStorageError.alreadyExists
        } catch WalletStorageError.notFound {}
        let (account, mnemonic) = try await worker.compute {
            let mnemonic: Mnemonic
            if let phrase {
                guard phrase.utf8.count <= 1024 else { throw CryptoError.invalidMnemonic }
                let canonical = phrase.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                mnemonic = try Mnemonic(phrase: canonical)
            } else {
                mnemonic = try Mnemonic.generate()
            }
            let key = try HDPrivateKey.ontology(mnemonic: mnemonic).exportPrivateKey()
            return (try Account(privateKey: key), mnemonic)
        }
        pendingAccount = account
        pendingMnemonic = mnemonic
        return DemoWalletInfo(address: account.address, isStored: false)
    }

    func save(password: Data) async throws -> DemoWalletInfo {
        guard !isMutating else { throw DemoFailure.operationInProgress }
        guard !password.isEmpty else { throw DemoFailure.emptyPassword }
        guard let account = pendingAccount else { throw DemoFailure.missingAccount }
        isMutating = true
        defer { isMutating = false }
        let parameters = parameters
        let mnemonic = pendingMnemonic
        let document = try await worker.compute {
            let document = try WalletDocument(name: "Ontology Demo", parameters: parameters)
            let encrypted = try AccountData(
                protecting: account, password: password, label: "Primary", parameters: parameters)
            let result = try document.adding(encrypted)
            guard let mnemonic else { return result }
            // Wrap the mnemonic with a domain-separated key derived from the
            // password-protected account key; only ciphertext enters the snapshot.
            let key = Self.mnemonicKey(account)
            let sealed = try AES.GCM.seal(
                Data(mnemonic.exportPhrase().utf8), using: key,
                authenticating: Data(account.address.base58.utf8))
            guard let combined = sealed.combined else { throw CryptoError.backendFailure }
            var fields = result.jsonValue.objectValue ?? [:]
            fields["demoMnemonic"] = .object([
                "version": .number(JSONNumber(integer: 1)),
                "path": .string("m/44'/1024'/0'/0/0"),
                "ciphertext": .string(combined.base64EncodedString()),
            ])
            return try WalletDocument(jsonValue: .object(fields))
        }
        _ = try await repository.create(walletID: walletID, document: document)
        pendingAccount = nil
        pendingMnemonic = nil
        return DemoWalletInfo(address: account.address, isStored: true)
    }

    func restore() async throws -> DemoWalletInfo {
        guard !isMutating else { throw DemoFailure.operationInProgress }
        isMutating = true
        defer { isMutating = false }
        let wallet = try await repository.open(walletID: walletID)
        let document = try await wallet.snapshot()
        guard let account = document.defaultAccount else { throw WalletError.accountNotFound }
        pendingAccount = nil
        pendingMnemonic = nil
        return DemoWalletInfo(address: account.address, isStored: true)
    }

    func deleteWallet() async throws {
        guard !isMutating else { throw DemoFailure.operationInProgress }
        isMutating = true
        defer { isMutating = false }
        // Delete the precise storage item even if its snapshot cannot be decoded.
        // Missing data is already deleted; other failures preserve cached state.
        do { try await storage.remove(walletID: walletID) } catch WalletStorageError.notFound {}
        repository = WalletRepository(storage: storage)
        pendingAccount = nil
        pendingMnemonic = nil
    }

    private static func mnemonicKey(_ account: Account) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: account.exportPrivateKey().exportRawRepresentation()),
            salt: Data(account.address.base58.utf8), info: Data("org.ontsdk.demo.mnemonic.v1".utf8),
            outputByteCount: 32)
    }

    func exportMnemonic(password: Data) async throws -> String {
        guard !password.isEmpty else { throw DemoFailure.emptyPassword }
        let wallet = try await repository.open(walletID: walletID)
        let document = try await wallet.snapshot()
        guard let metadata = document.defaultAccount else { throw DemoFailure.missingAccount }
        let account = try await wallet.account(address: metadata.address, password: password)
        return try await worker.compute {
            guard let fields = document.jsonValue.objectValue?["demoMnemonic"]?.objectValue else {
                throw DemoFailure.mnemonicUnavailable
            }
            guard fields["version"] == .number(JSONNumber(integer: 1)),
                fields["path"]?.stringValue == "m/44'/1024'/0'/0/0",
                let encoded = fields["ciphertext"]?.stringValue,
                let combined = Data(base64Encoded: encoded)
            else { throw CryptoError.invalidAccountMetadata }
            let bytes = try AES.GCM.open(
                AES.GCM.SealedBox(combined: combined), using: Self.mnemonicKey(account),
                authenticating: Data(account.address.base58.utf8))
            guard let phrase = String(data: bytes, encoding: .utf8) else { throw CryptoError.invalidMnemonic }
            let mnemonic = try Mnemonic(phrase: phrase)
            let derived = try Account(privateKey: HDPrivateKey.ontology(mnemonic: mnemonic).exportPrivateKey())
            guard derived.address == account.address else { throw CryptoError.invalidAccountMetadata }
            return mnemonic.exportPhrase()
        }
    }

    private func sdk(at endpoint: URL) throws -> OntologySDK {
        try OntologySDK(rpcEndpoint: endpoint, transport: transport, limits: HTTPClientLimits(timeout: 30))
    }

    func nodeDescription(endpoint: URL) async throws -> String {
        let node = try sdk(at: endpoint).node
        async let version = node.version()
        async let network = node.networkID()
        let (versionValue, networkValue) = try await (version, network)
        return "\(versionValue) · 网络 ID \(networkValue)"
    }

    func balances(endpoint: URL) async throws -> (ont: DemoBalance, ong: DemoBalance) {
        let sdk = try sdk(at: endpoint)
        // Resolve public metadata once; concurrent queries do not mutate the wallet.
        let owner = try await restore().address
        let ont = sdk.ont
        let ong = sdk.ong
        async let ontAmount = ont.balance(of: owner)
        async let ongAmount = ong.balance(of: owner)
        async let ontDecimals = ont.decimals()
        async let ongDecimals = ong.decimals()
        let (a, b, c, d) = try await (ontAmount, ongAmount, ontDecimals, ongDecimals)
        guard a >= 0, b >= 0 else { throw NativeTokenError.invalidAmount }
        return (DemoBalance(baseUnits: String(a), decimals: c), DemoBalance(baseUnits: String(b), decimals: d))
    }

    func prepare(input: DemoTransferInput, owner: Address) throws -> DemoReviewedTransaction {
        let amount = try JSONNumber(input.amountInBaseUnits).integer()
        let draft = try sdk(at: input.endpoint).nativeToken(input.asset.native).transferDraft(
            from: owner, to: input.recipient, amount: amount,
            gasPrice: input.gasPrice, gasLimit: input.gasLimit
        ).settingSignerAddresses([owner])
        return DemoReviewedTransaction(purpose: .transfer(input), endpoint: input.endpoint, draft: draft)
    }

    func generateONTID() async throws -> IdentityID {
        try await worker.compute { try IdentityID.generate() }
    }

    func ontIDStatus(identity: IdentityID, endpoint: URL) async throws -> DemoONTIDStatus {
        let bytes = try await sdk(at: endpoint).ontID.query(.document(identity: Data(identity.rawValue.utf8)))
        guard !bytes.isEmpty else { return .noActiveDocument }
        let json = try JSONValue(json: bytes)
        guard let fields = json.objectValue, fields["id"]?.stringValue == identity.rawValue else {
            throw DemoFailure.invalidIdentityDocument
        }
        return .registered
    }

    func prepareONTID(identity: IdentityID, endpoint: URL, gasPrice: UInt64, gasLimit: UInt64) async throws
        -> DemoReviewedTransaction
    {
        let wallet = try await repository.open(walletID: walletID)
        let document = try await wallet.snapshot()
        guard let account = document.defaultAccount else { throw DemoFailure.missingAccount }
        let operation = ONTIDOperation.register(identity: Data(identity.rawValue.utf8), publicKey: account.publicKey)
        let draft = try sdk(at: endpoint).ontID.transactionDraft(for: operation, gasPrice: gasPrice, gasLimit: gasLimit)
            .settingPayer(account.address).settingSignerAddresses([account.address])
        return DemoReviewedTransaction(
            purpose: .registerONTID(identity: identity, publicKey: account.publicKey),
            endpoint: endpoint, draft: draft)
    }

    func preExecute(_ reviewed: DemoReviewedTransaction) async throws -> UInt64 {
        let result = try await sdk(at: reviewed.endpoint).preExecute(reviewed.draft)
        guard result.state == 1 else { throw NativeTokenError.executionFailed(state: result.state) }
        return result.gas
    }

    func sign(_ reviewed: DemoReviewedTransaction, password: Data) async throws -> SignedTransaction {
        guard !password.isEmpty else { throw DemoFailure.emptyPassword }
        let wallet = try await repository.open(walletID: walletID)
        let account = try await wallet.account(address: reviewed.draft.payer, password: password)
        let partial = try PartiallySignedTransaction(draft: reviewed.draft, domain: .ontology)
        return try await partial.addingSignature(using: account).finalized()
    }

    func broadcast(_ transaction: SignedTransaction, endpoint: URL) async throws -> Hash256 {
        try await sdk(at: endpoint).broadcast(transaction)
    }

    func query(_ record: DemoBroadcastRecord) async throws -> String {
        let hash = try Hash256(hex: record.hash)
        let transaction = try await sdk(at: record.endpoint).node.transaction(hash)
        guard transaction.hash == hash else { throw DemoFailure.queryMismatch }
        return "已在节点查询到交易；不代表链上执行成功。"
    }
    #if DEBUG && targetEnvironment(simulator)
        func removeUITestWallet(namespace: String) async throws {
            guard UUID(uuidString: namespace) != nil, serviceName.hasSuffix(".tests." + namespace) else {
                throw WalletStorageError.invalidIdentifier
            }
            do { try await repository.remove(walletID: walletID) } catch WalletStorageError.notFound {}
            pendingAccount = nil
            pendingMnemonic = nil
        }
    #endif

}
