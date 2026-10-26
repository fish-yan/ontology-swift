import OntCrypto
import OntCryptoExtra
import Testing

@Test func extraWalletRoundTripsMatchGo() async throws {
    try await WalletVectors.load().verify(
        context: CryptoContext(additionalProviders: [OpenSSLProvider()]), group: "extra")
}
