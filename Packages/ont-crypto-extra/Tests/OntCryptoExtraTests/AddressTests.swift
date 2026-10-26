import Foundation
import OntCrypto
import OntCryptoExtra
import Testing

@Test func allAddressesAndMultisignaturesMatchGo() throws {
    var vectors = try AddressVectors.load()
    #expect(vectors.keys.count == 16)
    #expect(vectors.multisignatures.count == 6)
    #expect(vectors.digests.count == 12)
    try vectors.verify(context: CryptoContext(additionalProviders: [OpenSSLProvider()]), includeExtensions: true)
    if let path = ProcessInfo.processInfo.environment["ONT_ADDRESS_RECORDS"] {
        try JSONEncoder().encode(vectors).write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}
