import Foundation
import OntCore
import OntCrypto
import Testing

@Test func nativeAddressesAndKeyOrderingMatchGo() throws {
    var vectors = try AddressVectors.load()
    try vectors.verify(context: CryptoContext(), includeExtensions: false)
}

@Test func multisignatureLimitsAndEthereumAddressRules() throws {
    for code in ["0", "0x00", "gg", " 00"] {
        #expect(throws: (any Error).self) { try Address(contractCodeHex: code) }
    }
    #expect(throws: (any Error).self) { try Address(contractCodeHex: "0000", maximumBytes: 1) }
    let raw = Data(repeating: 0, count: 31) + Data([1])
    let p256 = try PrivateKey(rawRepresentation: raw).publicKey
    let ethereum = try PrivateKey(rawRepresentation: raw, descriptor: .ethereum).publicKey
    #expect(try ethereum.address() != VerificationScript(publicKey: ethereum).address)
    for keys in [[PublicKey](), [p256], [PublicKey](repeating: p256, count: 17)] {
        #expect(throws: CryptoError.invalidMultisignature) {
            try VerificationScript(publicKeys: keys, threshold: 1)
        }
    }
    for threshold in [-1, 0, 3, Int.max] {
        #expect(throws: CryptoError.invalidMultisignature) {
            try Address(publicKeys: [p256, ethereum], threshold: threshold)
        }
    }
    #expect(throws: CryptoError.invalidMultisignature) { try Address(bookkeepers: []) }
    #expect(try PublicKey.sorted([]).isEmpty)
    let signature = try PrivateKey(rawRepresentation: raw).sign(.message(Data([1, 2, 3])), scheme: .ripemd160ECDSA)
    #expect(try p256.verify(signature, for: .message(Data([1, 2, 3]))))
}
