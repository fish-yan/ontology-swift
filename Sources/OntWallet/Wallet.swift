import Foundation
import OntCore
import OntCrypto

/// A session owned by WalletRepository. Reads see the last committed document.
/// Mutations queue across suspension points, so KDF/storage awaits cannot lose
/// another caller's changes. No password or decrypted account is cached.
public actor Wallet {
    public let walletID: String
    private var document: WalletDocument
    private var envelope: WalletSnapshotEnvelope
    private let storage: any WalletStorage
    private let worker: WalletWorkQueue
    private let context: CryptoContext
    private var closed = false
    private var mutationInProgress = false
    private var mutationWaiters: [CheckedContinuation<Void, Never>] = []

    init(
        envelope: WalletSnapshotEnvelope, document: WalletDocument, storage: any WalletStorage, worker: WalletWorkQueue,
        context: CryptoContext
    ) {
        walletID = envelope.walletID
        self.envelope = envelope
        self.document = document
        self.storage = storage
        self.worker = worker
        self.context = context
    }

    public func snapshot() throws -> WalletDocument {
        guard !closed else { throw WalletError.walletClosed }
        return document
    }

    public func revision() throws -> UInt64 {
        guard !closed else { throw WalletError.walletClosed }
        return envelope.revision
    }

    public func exportJSON() async throws -> Data {
        let document = try snapshot()
        return try await worker.compute { try document.encoded() }
    }

    public func account(address: Address, password: Data, limits: ScryptLimits? = nil) async throws -> Account {
        let data = try snapshot().account(address: address)
        return try await worker.compute { try data.account(password: password, limits: limits) }
    }

    public func defaultAccount(password: Data, limits: ScryptLimits? = nil) async throws -> Account {
        guard let data = try snapshot().defaultAccount else { throw WalletError.accountNotFound }
        return try await worker.compute { try data.account(password: password, limits: limits) }
    }

    public func account(label: String, password: Data, limits: ScryptLimits? = nil) async throws -> Account {
        let data = try snapshot().account(label: label)
        return try await worker.compute { try data.account(password: password, limits: limits) }
    }

    public func account(goIndex: Int, password: Data, limits: ScryptLimits? = nil) async throws -> Account {
        let data = try snapshot().account(goIndex: goIndex)
        return try await worker.compute { try data.account(password: password, limits: limits) }
    }

    public func sign(address: Address, input: SigningInput, password: Data, limits: ScryptLimits? = nil) async throws
        -> Signature
    {
        let data = try snapshot().account(address: address)
        return try await worker.compute { try data.account(password: password, limits: limits).signature(for: input) }
    }

    public func controller(identityID: IdentityID, controllerID: String, password: Data, limits: ScryptLimits? = nil)
        async throws -> Controller
    {
        let data = try snapshot().identity(id: identityID).controllerData(id: controllerID)
        return try await worker.compute { try data.controller(password: password, limits: limits) }
    }

    public func addAccount(_ account: AccountData) async throws {
        try await change { (try $0.adding(account), ()) }
    }

    public func addIdentity(_ identity: Identity) async throws {
        try await change { (try $0.adding(identity), ()) }
    }

    public func removeAccount(address: Address) async throws {
        try await change { (try $0.removingAccount(address: address), ()) }
    }

    public func removeIdentity(id: IdentityID) async throws {
        try await change { (try $0.removingIdentity(id: id), ()) }
    }

    public func setDefaultAccount(address: Address) async throws {
        try await change { (try $0.settingDefaultAccount(address: address), ()) }
    }

    public func setDefaultIdentity(id: IdentityID) async throws {
        try await change { (try $0.settingDefaultIdentity(id: id), ()) }
    }

    public func updateAccount(
        address: Address, label: String? = nil, isLocked: Bool? = nil, scheme: SignatureScheme? = nil
    ) async throws {
        try await change {
            (try $0.updatingAccount(address: address, label: label, isLocked: isLocked, scheme: scheme), ())
        }
    }

    public func updateIdentity(id: IdentityID, label: String? = nil, isLocked: Bool? = nil) async throws {
        try await change { (try $0.updatingIdentity(id: id, label: label, isLocked: isLocked), ()) }
    }

    public func update(name: String? = nil, extra: String? = nil) async throws {
        try await change { (try $0.updating(name: name, extra: extra), ()) }
    }

    public func newAccount(
        password: Data, descriptor: KeyDescriptor = .p256, scheme: SignatureScheme? = nil,
        label: String = "", limits: ScryptLimits? = nil
    ) async throws -> Account {
        let context = context
        return try await change { document in
            let data = try AccountData.generate(
                descriptor: descriptor, scheme: scheme, password: password, parameters: document.scryptParameters,
                limits: limits, context: context
            ).updating(label: label)
            return try (document.adding(data), data.account(password: password, limits: limits))
        }
    }

    public func newAccount(wif: String, password: Data, label: String = "", limits: ScryptLimits? = nil) async throws
        -> Account
    {
        let context = context
        return try await change { document in
            let account = try Account(privateKey: PrivateKey(wif: wif, context: context))
            let data = try AccountData(
                protecting: account, password: password, label: label, parameters: document.scryptParameters,
                limits: limits, context: context)
            return try (document.adding(data), account)
        }
    }

    public func newIdentity(
        password: Data, descriptor: KeyDescriptor = .p256, scheme: SignatureScheme? = nil, limits: ScryptLimits? = nil
    ) async throws -> Identity {
        let context = context
        return try await change { document in
            let identity = try Identity.generate(parameters: document.scryptParameters, context: context)
                .addingNewController(
                    id: "1", password: password, descriptor: descriptor, scheme: scheme, limits: limits
                ).identity
            let replacement = try document.adding(identity)
            return try (replacement, replacement.identity(id: identity.id))
        }
    }

    public func replaceIdentity(_ identity: Identity) async throws {
        try await change { document in
            _ = try document.identity(id: identity.id)
            return try (
                document.replacing(identities: document.identities.map { $0.id == identity.id ? identity : $0 }), ()
            )
        }
    }

    public func changeAccountPassword(
        address: Address, oldPassword: Data, newPassword: Data, limits: ScryptLimits? = nil
    ) async throws {
        try await change { document in
            let data = try document.account(address: address).reencrypted(
                oldPassword: oldPassword, newPassword: newPassword, newParameters: document.scryptParameters,
                limits: limits)
            return try (document.replacing(accounts: document.accounts.map { $0.address == address ? data : $0 }), ())
        }
    }

    /// Batch import is one snapshot commit. All passwords/metadata must validate
    /// before any entry is visible. Nonempty colliding labels get _1, _2, … .
    public func importAccounts(_ accounts: [AccountData], passwords: [Data], limits: ScryptLimits? = nil) async throws {
        guard accounts.count == passwords.count else { throw WalletError.passwordCountMismatch }
        try await change { document in
            var replacement = document
            for (account, password) in zip(accounts, passwords) {
                var imported = try account.reencrypted(
                    oldPassword: password, newPassword: password, newParameters: document.scryptParameters,
                    limits: limits
                ).updating(isDefault: false)
                if replacement.accounts.contains(where: { $0.address == imported.address }) { continue }
                if !imported.label.isEmpty {
                    let originalLabel = imported.label
                    var label = originalLabel
                    var suffix = 1
                    while replacement.accounts.contains(where: { $0.label == label }) {
                        label = "\(originalLabel)_\(suffix)"
                        suffix += 1
                    }
                    imported = try imported.updating(label: label)
                }
                replacement = try replacement.adding(imported)
            }
            return (replacement, ())
        }
    }

    /// Returns encrypted Go wallet JSON for caller-controlled export; no file
    /// is written. Passwords are preserved while changing scrypt parameters.
    public func exportAccounts(
        addresses: [Address], passwords: [Data], parameters: ScryptParameters? = nil, limits: ScryptLimits? = nil
    ) async throws -> Data {
        guard addresses.count == passwords.count else { throw WalletError.passwordCountMismatch }
        let document = try snapshot()
        let context = context
        return try await worker.compute {
            let parameters = parameters ?? document.scryptParameters
            var exported = try WalletDocument(parameters: parameters, context: context)
            for (address, password) in zip(addresses, passwords) {
                let account = try document.account(address: address).reencrypted(
                    oldPassword: password, newPassword: password, newParameters: parameters, limits: limits
                ).updating(isDefault: false)
                exported = try exported.adding(account)
            }
            return try exported.encoded()
        }
    }

    private func change<Value: Sendable>(
        _ operation: @escaping @Sendable (WalletDocument) throws -> (WalletDocument, Value)
    ) async throws -> Value {
        await acquireMutation()
        defer { releaseMutation() }
        try Task.checkCancellation()
        guard !closed else { throw WalletError.walletClosed }
        let original = document
        let (replacement, result) = try await worker.compute { try operation(original) }
        guard replacement.jsonValue != original.jsonValue else { return result }
        let next = try envelope.replacingWallet(replacement.jsonValue)
        let bytes = try next.serialized()
        try Task.checkCancellation()
        try await storage.replace(walletID: walletID, snapshot: bytes)
        // Cancellation after a successful write must not leave stale memory.
        envelope = next
        document = replacement
        return result
    }

    func removeFromStorage() async throws {
        await acquireMutation()
        defer { releaseMutation() }
        try Task.checkCancellation()
        guard !closed else { throw WalletError.walletClosed }
        try await storage.remove(walletID: walletID)
        closed = true
    }

    private func acquireMutation() async {
        if mutationInProgress {
            await withCheckedContinuation { mutationWaiters.append($0) }
        } else {
            mutationInProgress = true
        }
    }

    private func releaseMutation() {
        guard !mutationWaiters.isEmpty else {
            mutationInProgress = false
            return
        }
        mutationWaiters.removeFirst().resume()
    }
}
