import Foundation
import OntSDK

/// One owner per Keychain service. Plaintext generated accounts live here only
/// until explicitly saved; decrypted signing accounts never become actor state.
actor DemoWalletService {
    private let repository: WalletRepository
    private let serviceName: String
    private let worker = WalletWorkQueue(label: "org.ontsdk.demo.crypto")
    private let parameters: ScryptParameters
    private let transport: (any HTTPTransport)?
    private var pendingAccount: Account?
    private var isMutating = false
    private let walletID = "primary"

    init(
        configuration: KeychainWalletConfiguration, storage: (any WalletStorage)? = nil,
        parameters: ScryptParameters? = nil, transport: (any HTTPTransport)? = nil
    ) throws {
        if let storage {
            repository = WalletRepository(storage: storage)
        } else {
            repository = WalletRepository(configuration: configuration)
        }
        serviceName = configuration.service
        self.parameters = try parameters ?? ScryptParameters()
        self.transport = transport
    }

    func generate() async throws -> DemoWalletInfo {
        guard !isMutating else { throw DemoFailure.operationInProgress }
        isMutating = true
        defer { isMutating = false }
        do {
            _ = try await repository.open(walletID: walletID)
            throw WalletStorageError.alreadyExists
        } catch WalletStorageError.notFound {}
        let account = try await worker.compute { try Account.generate() }
        pendingAccount = account
        return DemoWalletInfo(address: account.address, isStored: false)
    }

    func save(password: Data) async throws -> DemoWalletInfo {
        guard !isMutating else { throw DemoFailure.operationInProgress }
        guard !password.isEmpty else { throw DemoFailure.emptyPassword }
        guard let account = pendingAccount else { throw DemoFailure.missingAccount }
        isMutating = true
        defer { isMutating = false }
        let parameters = parameters
        let document = try await worker.compute {
            let document = try WalletDocument(name: "Ontology Demo", parameters: parameters)
            let encrypted = try AccountData(
                protecting: account, password: password, label: "Primary", parameters: parameters)
            return try document.adding(encrypted)
        }
        _ = try await repository.create(walletID: walletID, document: document)
        pendingAccount = nil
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
        return DemoWalletInfo(address: account.address, isStored: true)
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

    func prepare(input: DemoTransferInput, owner: Address) throws -> DemoReviewedTransfer {
        let amount = try JSONNumber(input.amountInBaseUnits).integer()
        let draft = try sdk(at: input.endpoint).nativeToken(input.asset.native).transferDraft(
            from: owner, to: input.recipient, amount: amount,
            gasPrice: input.gasPrice, gasLimit: input.gasLimit
        ).settingSignerAddresses([owner])
        return DemoReviewedTransfer(input: input, draft: draft)
    }

    func preExecute(_ reviewed: DemoReviewedTransfer) async throws -> UInt64 {
        let result = try await sdk(at: reviewed.input.endpoint).preExecute(reviewed.draft)
        guard result.state == 1 else { throw NativeTokenError.executionFailed(state: result.state) }
        return result.gas
    }

    func sign(_ reviewed: DemoReviewedTransfer, password: Data) async throws -> SignedTransaction {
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
        }
    #endif

}
