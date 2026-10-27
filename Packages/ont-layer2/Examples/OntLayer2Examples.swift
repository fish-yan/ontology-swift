import Foundation
import OntLayer2
import OntSDK

public enum OntLayer2Examples {
    public static func loadBlock(backend: any NodeQueryClient, height: UInt32) async throws -> Layer2Block {
        let layer2 = try Layer2SDK(backend: backend)
        return try await layer2.layer2.block(.height(height))
    }

    public static func verifyStoredValue(
        sdk: Layer2SDK, contract: Address?, key: Data, independentlyTrustedRoot: Data
    ) async throws -> Data {
        let storageKey = try Layer2StorageKey.encode(contract: contract, key: key)
        let response = try await sdk.layer2.storeProof(key: storageKey)
        try response.verify(key: storageKey, trustedStateRoot: independentlyTrustedRoot)
        return try response.value()
    }

    public static func signReviewedDraft(
        _ draft: TransactionDraft, signers: [any TransactionSigner]
    ) async throws -> SignedTransaction {
        try await draft.signAll(using: signers, domain: .layer2)
    }

    public static func broadcastReviewed(_ signed: SignedTransaction, sdk: Layer2SDK) async throws -> Hash256 {
        // SDK enforces the Layer2 domain before submission; a main-chain witness
        // cannot be silently broadcast through this service as a Layer2 witness.
        try await sdk.sdk.broadcast(signed)
    }
}
