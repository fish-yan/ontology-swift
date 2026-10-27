import Foundation
import OntSDK

public enum OntologyAppFlowExample {
    public static func createAndStoreAccount(
        example: OntologyWalletExample, walletID: String, password: Data
    ) async throws -> Address {
        let account = try await example.createAccount()
        _ = try await example.createWallet(walletID: walletID, password: password, account: account)
        return account.address
    }

    public static func createPrimaryWallet(
        example: OntologyWalletExample, walletID: String, password: Data
    ) async throws -> Address {
        let wallet = try await example.createWallet(walletID: walletID, password: password)
        let snapshot = try await wallet.snapshot()
        guard let account = snapshot.defaultAccount else { throw WalletError.accountNotFound }
        return account.address
    }

    public static func restoredAddress(example: OntologyWalletExample, walletID: String) async throws -> Address {
        let wallet = try await example.openWallet(walletID: walletID)
        let snapshot = try await wallet.snapshot()
        guard let account = snapshot.defaultAccount else { throw WalletError.accountNotFound }
        return account.address
    }

    public static func balanceLabels(example: OntologyWalletExample, walletID: String) async throws -> [String] {
        let owner = try await restoredAddress(example: example, walletID: walletID)
        let (ont, ong) = try await example.balances(for: owner)
        return ["ONT: " + ont.displayAmount, "ONG: " + ong.displayAmount]
    }

    /// Prepare this value for UI review before requesting the wallet password.
    public static func prepareONGTransfer(
        example: OntologyWalletExample, walletID: String, recipientBase58: String,
        amountInBaseUnits: String, gasPrice: UInt64, gasLimit: UInt64
    ) async throws -> TransactionDraft {
        let owner = try await restoredAddress(example: example, walletID: walletID)
        let recipient = try Address(base58: recipientBase58)
        return try example.transferDraft(
            asset: .ong, owner: owner, recipient: recipient, amountInBaseUnits: amountInBaseUnits,
            gasPrice: gasPrice, gasLimit: gasLimit)
    }

    public static func preExecuteForReview(
        example: OntologyWalletExample, draft: TransactionDraft
    ) async throws -> PreExecutionResult {
        let result = try await example.sdk.preExecute(draft)
        guard result.state == 1 else { throw NativeTokenError.executionFailed(state: result.state) }
        return result
    }

    /// Call only after the user approves the exact draft shown by the UI.
    public static func signAfterConfirmation(
        example: OntologyWalletExample, walletID: String, reviewedDraft: TransactionDraft, password: Data
    ) async throws -> SignedTransaction {
        try await example.signReviewedDraft(
            reviewedDraft, walletID: walletID, signerAddress: reviewedDraft.payer, password: password)
    }

    public static func broadcastAfterConfirmation(
        example: OntologyWalletExample, signed: SignedTransaction
    ) async throws -> Hash256 {
        do {
            return try await example.broadcastConfirmed(signed)
        } catch let failure as BroadcastFailure {
            // Save the hash in application transaction history. Never resubmit automatically.
            print("Broadcast outcome uncertain; query hash:", failure.transactionHash.hex)
            throw failure
        }
    }

    public static func exportEncryptedWallet(
        example: OntologyWalletExample, walletID: String
    ) async throws -> Data {
        let wallet = try await example.openWallet(walletID: walletID)
        return try await wallet.exportJSON()
    }

    public static func changePassword(
        example: OntologyWalletExample, walletID: String, address: Address,
        oldPassword: Data, newPassword: Data
    ) async throws {
        let wallet = try await example.openWallet(walletID: walletID)
        try await wallet.changeAccountPassword(
            address: address, oldPassword: oldPassword, newPassword: newPassword)
    }

    public static func importEncryptedWallet(
        example: OntologyWalletExample, walletID: String, json: Data, passwords: WalletImportPasswords
    ) async throws -> Wallet {
        try await example.repository.importWallet(walletID: walletID, json: json, passwords: passwords)
    }
}
