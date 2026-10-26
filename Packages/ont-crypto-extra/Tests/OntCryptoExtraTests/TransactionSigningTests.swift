import OntCrypto
import OntCryptoExtra
import Testing

@Test func extraTransactionSigningMatchesFrozenGo() async throws {
    try await TransactionSigningVectors.load().verify(
        context: CryptoContext(additionalProviders: [OpenSSLProvider()]), group: "extra")
}
