import OntCrypto
import OntCryptoExtra
import Testing

@Test func extraControllersAndIdentitiesMatchGo() async throws {
    try await IdentityVectors.load().verify(
        context: CryptoContext(additionalProviders: [OpenSSLProvider()]), group: "extra")
}
