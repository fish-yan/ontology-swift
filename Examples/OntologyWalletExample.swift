import Foundation
import OntSDK

/// Copy this example into the application; it is not part of the OntSDK product.
public struct OntologyWalletExample: Sendable {
    public let sdk: OntologySDK
    public let repository: WalletRepository
    private let worker = WalletWorkQueue()

    public init(rpcEndpoint: URL, keychainService: String) throws {
        let configuration = try KeychainWalletConfiguration(service: keychainService)
        repository = WalletRepository(configuration: configuration)
        sdk = try OntologySDK(
            rpcEndpoint: rpcEndpoint, limits: HTTPClientLimits(timeout: 30), wallets: repository)
    }

    public func createAccount() async throws -> Account {
        try await worker.compute { try Account.generate() }
    }

    public func createWallet(walletID: String, password: Data, account: Account? = nil) async throws -> Wallet {
        // Prepare the entire encrypted document before the first Keychain write.
        let document = try await worker.compute {
            let document = try WalletDocument(name: "Ontology Wallet")
            let encrypted: AccountData
            if let account {
                encrypted = try AccountData(
                    protecting: account, password: password, label: "Primary", parameters: document.scryptParameters)
            } else {
                encrypted = try AccountData.generate(
                    password: password, parameters: document.scryptParameters
                ).updating(label: "Primary")
            }
            return try document.adding(encrypted)
        }
        return try await repository.create(walletID: walletID, document: document)
    }

    public func openWallet(walletID: String) async throws -> Wallet {
        try await repository.open(walletID: walletID)
    }

    public func balances(for owner: Address, format: NativeTransferFormat = .v1) async throws
        -> (ont: NativeBalanceExample, ong: NativeBalanceExample)
    {
        async let ont = balance(of: owner, asset: .ont, format: format)
        async let ong = balance(of: owner, asset: .ong, format: format)
        return try await (ont, ong)
    }

    private func balance(of owner: Address, asset: NativeAsset, format: NativeTransferFormat) async throws
        -> NativeBalanceExample
    {
        let contract = sdk.nativeToken(asset, format: format)
        async let amount = contract.balance(of: owner)
        async let decimals = contract.decimals()
        let (value, scale) = try await (amount, decimals)
        guard value >= 0 else { throw NativeTokenError.invalidAmount }
        return NativeBalanceExample(asset: asset, baseUnits: String(value), decimals: scale)
    }

    public func transferDraft(
        asset: NativeAsset, owner: Address, recipient: Address, amountInBaseUnits: String,
        gasPrice: UInt64, gasLimit: UInt64, payer: Address? = nil,
        format: NativeTransferFormat = .v1, nonce: UInt32? = nil
    ) throws -> TransactionDraft {
        let amount = try JSONNumber(amountInBaseUnits).integer()
        guard amount > 0 else { throw NativeTokenError.invalidAmount }
        let draft = try sdk.nativeToken(asset, format: format).transferDraft(
            from: owner, to: recipient, amount: amount,
            gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
        let effectivePayer: Address
        if let payer, payer != .zero {
            effectivePayer = payer
        } else {
            effectivePayer = owner
        }
        // Deduplicates owner==payer; a third-party payer declares owner as extra.
        return try draft.settingSignerAddresses([effectivePayer, owner])
    }

    /// Single-account signing. A different payer also needs its own signature.
    public func signReviewedDraft(
        _ draft: TransactionDraft, walletID: String, signerAddress: Address, password: Data
    ) async throws -> SignedTransaction {
        let wallet = try await repository.open(walletID: walletID)
        let account = try await wallet.account(address: signerAddress, password: password)
        let partial = try PartiallySignedTransaction(draft: draft, domain: sdk.node.signingDomain)
        let signed = try await partial.addingSignature(using: account)
        return try signed.finalized()
    }

    /// This is the only method in this example that broadcasts a transaction.
    public func broadcastConfirmed(_ transaction: SignedTransaction) async throws -> Hash256 {
        try await sdk.broadcast(transaction)
    }
}

public struct NativeBalanceExample: Sendable {
    public let asset: NativeAsset
    public let baseUnits: String
    public let decimals: UInt8

    /// Formats the exact integer without passing through Double or Decimal.
    public var displayAmount: String {
        let scale = Int(decimals)
        guard scale > 0 else { return baseUnits }
        let digits = String(repeating: "0", count: max(0, scale + 1 - baseUnits.count)) + baseUnits
        let split = digits.index(digits.endIndex, offsetBy: -scale)
        let whole = String(digits[..<split])
        var fraction = String(digits[split...])
        while fraction.last == "0" { fraction.removeLast() }
        return fraction.isEmpty ? whole : whole + "." + fraction
    }
}
