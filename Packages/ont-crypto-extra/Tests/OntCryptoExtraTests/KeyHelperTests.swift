import Foundation
import OntCore
import OntCrypto
import OntCryptoExtra
import Testing

@Test func completeKeyHelpersMatchGo() throws {
    var vectors = try KeyHelperVectors.load()
    #expect(vectors.equalities.count == 9)
    #expect(vectors.signatures.count == 328)
    try vectors.verify(context: CryptoContext(additionalProviders: [OpenSSLProvider()]), includeExtensions: true)
    if let path = ProcessInfo.processInfo.environment["ONT_KEY_HELPER_RECORDS"] {
        try JSONEncoder().encode(vectors).write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}

@Test func importedSM2UpperScalarRetainsECDSAButRejectsSM2Signing() throws {
    let context = CryptoContext(additionalProviders: [OpenSSLProvider()])
    let scalar = try Hex.decode("fffffffeffffffffffffffffffffffff7203df6b21c6052b53bbf40939d54122")
    let key = try PrivateKey(rawRepresentation: scalar, descriptor: .sm2, context: context)
    let input = SigningInput.message(Data("SM2 upper scalar boundary".utf8))
    let signature = try key.sign(input, scheme: .sha256ECDSA)
    #expect(try key.publicKey.verify(signature, for: input))
    #expect(throws: CryptoError.invalidPrivateKey) { try key.sign(input, scheme: .sm3SM2) }
}
