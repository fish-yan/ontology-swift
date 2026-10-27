import Foundation
import OntLayer2
import OntSDK

public enum IntegrationLayer2Example {
    public static func verifiedValue(
        endpoint: URL, contract: Address?, key: Data, trustedStateRoot: Data
    ) async throws -> Data {
        let backend = try RPCClient(endpoint: endpoint)
        let sdk = try Layer2SDK(backend: backend)
        let storageKey = try Layer2StorageKey.encode(contract: contract, key: key)
        let response = try await sdk.layer2.storeProof(key: storageKey)
        try response.verify(key: storageKey, trustedStateRoot: trustedStateRoot)
        return try response.value()
    }
}
