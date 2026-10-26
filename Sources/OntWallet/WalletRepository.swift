import Foundation
import OntCrypto

/// Own one repository per storage namespace/service. It shares one Wallet actor
/// for each ID and serializes opening/creating/removing sessions across awaits.
/// Independent repositories/processes require external exclusive ownership;
/// Keychain does not offer a cross-process compare-and-swap transaction here.
public actor WalletRepository {
    private let storage: any WalletStorage
    private let worker: WalletWorkQueue
    private let context: CryptoContext
    private var wallets: [String: Wallet] = [:]
    private var operationInProgress = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init(
        storage: any WalletStorage, worker: WalletWorkQueue = WalletWorkQueue(),
        context: CryptoContext = CryptoContext()
    ) {
        self.storage = storage
        self.worker = worker
        self.context = context
    }

    public init(configuration: KeychainWalletConfiguration, context: CryptoContext = CryptoContext()) {
        let worker = WalletWorkQueue()
        storage = KeychainWalletStorage(configuration: configuration, worker: worker)
        self.worker = worker
        self.context = context
    }

    public func create(walletID: String, document: WalletDocument) async throws -> Wallet {
        try validateWalletID(walletID)
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        guard wallets[walletID] == nil else { throw WalletStorageError.alreadyExists }
        let context = context
        let validated = try await worker.compute { try WalletDocument(jsonValue: document.jsonValue, context: context) }
        let envelope = try WalletSnapshotEnvelope(walletID: walletID, wallet: validated.jsonValue)
        try await storage.create(walletID: walletID, snapshot: envelope.serialized())
        let wallet = Wallet(envelope: envelope, document: validated, storage: storage, worker: worker, context: context)
        wallets[walletID] = wallet
        return wallet
    }

    /// With nil passwords, validates schema/key metadata only, as Go OpenWallet
    /// does. Supplying passwords authenticates every encrypted entry before write.
    public func importWallet(
        walletID: String, json: Data, passwords: WalletImportPasswords? = nil, limits: ScryptLimits? = nil
    ) async throws -> Wallet {
        let context = context
        let document = try await worker.compute {
            let document = try WalletDocument(json: json, context: context)
            if let passwords { try document.validate(passwords: passwords, limits: limits) }
            return document
        }
        return try await create(walletID: walletID, document: document)
    }

    public func open(walletID: String) async throws -> Wallet {
        try validateWalletID(walletID)
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        if let wallet = wallets[walletID] { return wallet }
        guard let bytes = try await storage.load(walletID: walletID) else { throw WalletStorageError.notFound }
        let context = context
        let (envelope, document) = try await worker.compute {
            let envelope = try WalletSnapshotEnvelope(serialized: bytes, expectedWalletID: walletID)
            return try (envelope, WalletDocument(jsonValue: envelope.wallet, context: context))
        }
        let wallet = Wallet(envelope: envelope, document: document, storage: storage, worker: worker, context: context)
        wallets[walletID] = wallet
        return wallet
    }

    public func remove(walletID: String) async throws {
        // Opening happens before reserving the repository gate, avoiding nested
        // gate acquisition. Removal then reserves the current cached session.
        let opened = try await open(walletID: walletID)
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        guard let wallet = wallets[walletID], wallet === opened else { throw WalletStorageError.notFound }
        try await wallet.removeFromStorage()
        wallets.removeValue(forKey: walletID)
    }

    private func acquire() async {
        if operationInProgress {
            await withCheckedContinuation { waiters.append($0) }
        } else {
            operationInProgress = true
        }
    }

    private func release() {
        guard !waiters.isEmpty else {
            operationInProgress = false
            return
        }
        waiters.removeFirst().resume()
    }
}
