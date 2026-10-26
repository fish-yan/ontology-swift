import Foundation
import OntCrypto
import OntCryptoExtra
import Testing

@Test func protectedKeysMatchGoForAllSupportedAlgorithms() throws {
    var fixture = try ProtectionVectors.load()
    #expect(fixture.records.count == 20)
    try fixture.verify(context: CryptoContext(additionalProviders: [OpenSSLProvider()]), includeExtensions: true)
    if let path = ProcessInfo.processInfo.environment["ONT_PROTECTED_RECORDS"] {
        try JSONEncoder().encode(fixture).write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}
