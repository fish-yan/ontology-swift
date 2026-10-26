import Foundation
import OntCrypto
import Testing

@Test func historicalCoinsAndNativeKeyHelpersMatchGo() throws {
    var vectors = try KeyHelperVectors.load()
    try vectors.verify(context: CryptoContext(), includeExtensions: false)
    #expect(
        HDPath.bip44(coin: .ether, account: 0x8000_0000, chain: 0, address: 1).indices == [
            0x8000_002c, 0x8000_003c, 0x8000_0000, 0, 1,
        ])
    let key = try PrivateKey(rawRepresentation: Data(repeating: 0, count: 31) + Data([1])).publicKey
    #expect(try !key.hasValidSignature(for: .message(Data()), among: []))
    #expect(try !key.hasValidSignature(for: .message(Data([1])), among: [Data(repeating: 9, count: 10000)]))
}
