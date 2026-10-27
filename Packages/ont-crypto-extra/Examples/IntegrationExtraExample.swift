import Foundation
import OntCryptoExtra
import OntSDK

public enum IntegrationExtraExample {
    public static func createSM2Account() async throws -> Account {
        try await WalletWorkQueue().compute {
            let context = CryptoContext(additionalProviders: [OpenSSLProvider()])
            return try Account.generate(scheme: .sm3SM2, context: context)
        }
    }

    public static func makeSDK(endpoint: URL, keychainService: String) throws -> OntologySDK {
        let context = CryptoContext(additionalProviders: [OpenSSLProvider()])
        let configuration = try KeychainWalletConfiguration(service: keychainService)
        let repository = WalletRepository(configuration: configuration, context: context)
        return try OntologySDK(rpcEndpoint: endpoint, wallets: repository, context: context)
    }
}
