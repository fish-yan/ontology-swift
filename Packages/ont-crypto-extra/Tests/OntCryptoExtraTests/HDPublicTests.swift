import BigInt
import Foundation
import OntCore
import OntCryptoExtra
import Testing

@testable import OntCrypto

@Test func correctedPublicHDMatchesGoPrivateDerivation() throws {
    let url = try #require(Bundle.module.url(forResource: "hd-public", withExtension: "json", subdirectory: "Fixtures"))
    var fixture = try JSONDecoder().decode(PublicHDFixture.self, from: Data(contentsOf: url))
    let context = CryptoContext(additionalProviders: [OpenSSLProvider()])
    #expect(fixture.records.count == 24)
    for index in fixture.records.indices {
        let record = fixture.records[index]
        let parent = try HDPublicKey(extendedPublicKey: record.parentXpub, context: context)
        let child = try parent.derived(at: HDPath(indices: record.path))
        #expect(child.extendedPublicKey == record.xpub)
        #expect(Hex.encode(child.publicKey.rawRepresentation) == record.publicHex)
        #expect(Hex.encode(child.exportChainCode()) == record.chainCodeHex)
        #expect(Hex.encode(child.parentFingerprint) == record.fingerprintHex)
        #expect(child.depth == record.depth && child.childIndex == record.childIndex)
        let privateParent = try HDPrivateKey(seed: Hex.decode(record.seedHex)).derived(
            at: HDPath(indices: record.parentPath))
        #expect(privateParent.extendedPublicKey == record.parentXpub)
        #expect(
            try privateParent.derived(at: HDPath(indices: record.path)).extendedPublicKey == child.extendedPublicKey)
        #expect(!record.goPublicMatchesPrivate)
        fixture.records[index].xpub = child.extendedPublicKey
        fixture.records[index].publicHex = Hex.encode(child.publicKey.rawRepresentation)
        fixture.records[index].chainCodeHex = Hex.encode(child.exportChainCode())
        fixture.records[index].fingerprintHex = Hex.encode(child.parentFingerprint)
        fixture.records[index].depth = child.depth
        fixture.records[index].childIndex = child.childIndex
    }
    if let path = ProcessInfo.processInfo.environment["ONT_HD_PUBLIC_RECORDS"] {
        try JSONEncoder().encode(fixture).write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}

@Test func publicHDTweaksHandleGoModularRulesAndIndependentConcurrency() async throws {
    let context = CryptoContext(additionalProviders: [OpenSSLProvider()])
    let privateNode = try HDPrivateKey(seed: Data([1, 2, 3]))
    let node = try privateNode.publicNode(context: context)
    let order = BigUInt(try Hex.decode("ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551"))
    let secret = BigUInt(try privateNode.exportPrivateKey().exportRawRepresentation())
    for value in [BigUInt(0), order, order + 1] {
        let scalar = value.serialize()
        let intermediary = Data(repeating: 0, count: 32 - scalar.count) + scalar + Data(repeating: 1, count: 32)
        let child = try node.child(at: 1, intermediary: intermediary)
        #expect(try privateNode.child(at: 1, intermediary: intermediary).extendedPublicKey == child.extendedPublicKey)
    }
    let opposite = (order - secret).serialize()
    let cancelling = Data(repeating: 0, count: 32 - opposite.count) + opposite + Data(repeating: 1, count: 32)
    #expect(throws: CryptoError.invalidDerivedKey) { try node.child(at: 1, intermediary: cancelling) }
    #expect(throws: CryptoError.invalidDerivedKey) { try node.child(at: 1, intermediary: Data()) }
    #expect(throws: CryptoError.invalidDerivedKey) {
        try OpenSSLProvider().addingP256Tweak(Data(), to: node.publicKey.rawRepresentation)
    }
    try await withThrowingTaskGroup(of: Void.self) { group in
        for index in 0..<16 {
            group.addTask {
                let child = try node.child(at: UInt32(index))
                #expect(try privateNode.child(at: UInt32(index)).extendedPublicKey == child.extendedPublicKey)
            }
        }
        try await group.waitForAll()
    }
}

private struct PublicHDFixture: Codable {
    struct Record: Codable {
        let id: String
        let seedHex: String
        let parentPath: [UInt32]
        let path: [UInt32]
        let parentXpub: String
        var xpub: String
        var publicHex: String
        var chainCodeHex: String
        var fingerprintHex: String
        var depth: UInt8
        var childIndex: UInt32
        let goPublicMatchesPrivate: Bool
    }
    let goSDKRevision: String
    let source: String
    var records: [Record]
}
