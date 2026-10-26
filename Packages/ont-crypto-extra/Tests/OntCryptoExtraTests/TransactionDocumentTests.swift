import OntCrypto
import OntCryptoExtra
import Testing

@Test func extraTransactionDocumentsMatchGo() throws {
    try TransactionDocumentVectors.load().verify(
        group: "extra", context: CryptoContext(additionalProviders: [OpenSSLProvider()]))
}
