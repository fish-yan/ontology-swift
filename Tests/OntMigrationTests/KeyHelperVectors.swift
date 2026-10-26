import Foundation
import OntCore
import OntCrypto
import Testing

// Shared adapter; the stage 2 gate compares both copies before testing.
struct KeyHelperVectors: Codable {
    struct Coin: Codable {
        let goName: String
        let swiftName: String
        var value: UInt32
    }
    struct Key: Codable {
        let id: String
        let native: Bool
        let serializedPublicHex: String
    }
    struct Equality: Codable {
        let left: [String]
        let right: [String]
        let native: Bool
        var expected: Bool
    }
    struct SignatureCase: Codable {
        let id: String
        let keyID: String
        let native: Bool
        let inputHex: String
        let signatures: [String]
        var expected: Bool
    }
    let goSDKRevision: String
    var coins: [Coin]
    let keys: [Key]
    var equalities: [Equality]
    var signatures: [SignatureCase]

    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "key-helpers", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    mutating func verify(context: CryptoContext, includeExtensions: Bool) throws {
        #expect(coins.count == 94)
        #expect(Set(coins.map(\.value)) == Set(HDCoinType.allCases.map(\.rawValue)))
        for index in coins.indices {
            let coin = try #require(HDCoinType(rawValue: coins[index].value))
            #expect(String(describing: coin) == coins[index].swiftName)
            #expect(coin.coinIndex | 0x8000_0000 == coin.rawValue)
            coins[index].value = coin.rawValue
        }
        var publicKeys: [String: PublicKey] = [:]
        for key in keys where includeExtensions || key.native {
            publicKeys[key.id] = try PublicKey(serialized: Hex.decode(key.serializedPublicHex), context: context)
        }
        for index in equalities.indices {
            let vector = equalities[index]
            if !includeExtensions && !vector.native { continue }
            let left = try vector.left.map { try #require(publicKeys[$0]) }
            let right = try vector.right.map { try #require(publicKeys[$0]) }
            let result = PublicKey.sameMultiset(left, right)
            #expect(result == vector.expected)
            equalities[index].expected = result
        }
        for index in signatures.indices {
            let vector = signatures[index]
            if !includeExtensions && !vector.native { continue }
            let key = try #require(publicKeys[vector.keyID])
            let data = try Hex.decode(vector.inputHex)
            let input: SigningInput =
                key.descriptor == .ethereum && data.count == 32 ? .ethereumDigest(data) : .message(data)
            let result = try key.hasValidSignature(for: input, among: vector.signatures.map { try Hex.decode($0) })
            #expect(result == vector.expected, "signature case \(vector.id)")
            signatures[index].expected = result
        }
    }
}
