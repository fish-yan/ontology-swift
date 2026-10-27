import Foundation
import OntSDK

/// Compiled consumer examples, deliberately outside the shipping products.
public enum OntExamples {
    /// The application owns one repository for this service and injects it into
    /// SDK copies. Exported bytes remain Go-compatible and encrypted.
    public static func openWalletExport(repository: WalletRepository, walletID: String) async throws -> Data {
        let wallet = try await repository.open(walletID: walletID)
        return try await wallet.exportJSON()
    }

    /// Amount is an integer in the token's smallest units. No Double conversion.
    /// Constructing this draft performs no network request or signing.
    public static func ongDraft(
        sdk: OntologySDK, owner: Address, recipient: Address, amountInBaseUnits: String,
        gasPrice: UInt64, gasLimit: UInt64, nonce: UInt32? = nil
    ) throws -> TransactionDraft {
        let amount = try JSONNumber(amountInBaseUnits).integer()
        return try sdk.nativeToken(.ong, format: .v2).transferDraft(
            from: owner, to: recipient, amount: amount, gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
    }

    /// The application must review the complete draft first. A signer can be
    /// hardware-backed: no private-key export is part of TransactionSigner.
    public static func signReviewedDraft(
        _ draft: TransactionDraft, signers: [any TransactionSigner], domain: TransactionSigningDomain
    ) async throws -> SignedTransaction {
        try await draft.signAll(using: signers, domain: domain)
    }

    public static func broadcastReviewed(_ signed: SignedTransaction, sdk: OntologySDK) async throws -> Hash256 {
        // BroadcastFailure retains signed.hash if delivery is uncertain. The
        // caller can query that hash; this example never retries a submission.
        try await sdk.broadcast(signed)
    }

    public static func webSocketHeight(endpoint: URL) async throws -> UInt32 {
        let sdk = try OntologySDK(webSocketEndpoint: endpoint)
        guard let session = sdk.webSocketClient else { throw WebSocketError.notConnected }
        do {
            try await session.connect()
            let height = try await sdk.node.currentBlockHeight()
            await session.close()
            return height
        } catch {
            await session.close()
            throw error
        }
    }

    public static func issueCredential(
        sdk: OntologySDK, recordContract: Address, subject: JSONValue, issuer: String,
        signer: any TransactionSigner, expiration: Int64
    ) async throws -> VerifiableCredential {
        let service = try sdk.credentials(at: recordContract)
        return try await service.createCredential(
            subject: subject, issuer: .string(issuer), signer: signer,
            options: CredentialIssuanceOptions(types: ["RelationshipCredential"], expiration: expiration))
    }

    public static func verifyCredential(
        _ credential: VerifiableCredential, service: CredentialService, allowedIssuers: [String],
        now: Int64
    ) async throws -> CredentialSignatureVerification {
        try credential.validateIssuer(allowed: allowedIssuers)
        try credential.validateIssuance(at: now)
        try credential.validateExpiration(at: now)
        let signature = try await service.verifyIssuerSignature(credential)
        try await service.verifyStatus(credential)
        // Only signature.authenticatedJSON represents the Go signing projection.
        // Passing all these policies still does not authenticate node consensus.
        return signature
    }

    public static func credentialCommitDraft(
        service: CredentialService, credentialID: String, issuer: String, holder: String,
        publicKey: PublicKey, gasPrice: UInt64, gasLimit: UInt64
    ) async throws -> PreparedCredentialRecord {
        try await service.prepareRecordTransaction(
            for: .commit(id: credentialID, issuer: issuer, holder: holder), publicKey: publicKey,
            gasPrice: gasPrice, gasLimit: gasLimit)
    }

    /// The historical Ontology path uses P256 and an empty BIP39 passphrase.
    public static func ontologyPublicKey(mnemonic: String, index: UInt32) throws -> PublicKey {
        try HDPrivateKey.ontology(goMnemonic: mnemonic, index: index).publicKey
    }
}
