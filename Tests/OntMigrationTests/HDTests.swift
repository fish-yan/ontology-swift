import BigInt
import Foundation
import OntCore
import Testing

@testable import OntCrypto

@Test func mnemonicAndP256HDMatchPinnedGo() throws {
    let url = try #require(Bundle.module.url(forResource: "hd", withExtension: "json", subdirectory: "Fixtures"))
    var fixture = try JSONDecoder().decode(HDFixture.self, from: Data(contentsOf: url))
    #expect(fixture.vectors.count == 12)
    for vectorIndex in fixture.vectors.indices {
        let vector = fixture.vectors[vectorIndex]
        let seed = try Mnemonic.goSeed(phrase: vector.phrase, passphrase: vector.passphrase)
        #expect(Hex.encode(seed) == vector.seedHex)
        fixture.vectors[vectorIndex].seedHex = Hex.encode(seed)
        let master = try HDPrivateKey(seed: seed)
        if vector.canonical {
            let mnemonic = try Mnemonic(phrase: vector.phrase)
            #expect(Hex.encode(mnemonic.exportEntropy()) == vector.entropyHex)
            #expect(try Mnemonic(entropy: mnemonic.exportEntropy()).exportPhrase() == vector.phrase)
            #expect(try mnemonic.exportSeed(passphrase: vector.passphrase) == seed)
            #expect(
                try HDPrivateKey(mnemonic: mnemonic, passphrase: vector.passphrase).extendedPublicKey
                    == master.extendedPublicKey)
        } else {
            #expect(throws: CryptoError.invalidMnemonic) { try Mnemonic(phrase: vector.phrase) }
        }
        for nodeIndex in vector.nodes.indices {
            let node = vector.nodes[nodeIndex]
            let path = try HDPath(indices: node.path)
            #expect(try HDPath(path.description) == path)
            let child = try master.derived(at: path)
            #expect(Hex.encode(try child.exportPrivateKey().exportRawRepresentation()) == node.privateHex)
            #expect(Hex.encode(child.publicKey.rawRepresentation) == node.publicHex)
            #expect(Hex.encode(child.exportChainCode()) == node.chainCodeHex)
            #expect(Hex.encode(child.parentFingerprint) == node.fingerprintHex)
            #expect(child.depth == node.depth)
            #expect(child.childIndex == node.childIndex)
            #expect(child.exportExtendedPrivateKey() == node.xprv)
            #expect(child.extendedPublicKey == node.xpub)
            #expect(try child.publicKey.address().base58 == node.address)
            #expect(
                try HDPrivateKey(extendedPrivateKey: child.exportExtendedPrivateKey()).extendedPublicKey == node.xpub)
            if node.path.count == 5 && vector.passphrase.isEmpty {
                #expect(
                    try HDPrivateKey.ontology(goMnemonic: vector.phrase, index: node.childIndex)
                        .exportExtendedPrivateKey() == node.xprv)
                if vector.canonical {
                    let mnemonic = try Mnemonic(phrase: vector.phrase)
                    #expect(
                        try HDPrivateKey.ontology(mnemonic: mnemonic, index: node.childIndex).exportExtendedPrivateKey()
                            == node.xprv)
                }
            }
            var actual = node
            actual.privateHex = Hex.encode(try child.exportPrivateKey().exportRawRepresentation())
            actual.publicHex = Hex.encode(child.publicKey.rawRepresentation)
            actual.chainCodeHex = Hex.encode(child.exportChainCode())
            actual.fingerprintHex = Hex.encode(child.parentFingerprint)
            actual.depth = child.depth
            actual.childIndex = child.childIndex
            actual.xprv = child.exportExtendedPrivateKey()
            actual.xpub = child.extendedPublicKey
            actual.address = try child.publicKey.address().base58
            fixture.vectors[vectorIndex].nodes[nodeIndex] = actual
        }
    }
    if let path = ProcessInfo.processInfo.environment["ONT_HD_RECORDS"] {
        try JSONEncoder().encode(fixture).write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}

@Test func mnemonicGenerationAndStrictValidation() throws {
    for size in [128, 160, 192, 224, 256] {
        let mnemonic = try Mnemonic.generate(entropyBitCount: size)
        #expect(mnemonic.exportEntropy().count == size / 8)
        #expect(try Mnemonic(phrase: mnemonic.exportPhrase()).exportEntropy() == mnemonic.exportEntropy())
        #expect(!String(reflecting: mnemonic).contains(mnemonic.exportPhrase()))
        #expect(Mirror(reflecting: mnemonic).children.isEmpty)
    }
    for size in [0, 1, 127, 129, 264, Int.max] {
        #expect(throws: CryptoError.invalidEntropy) { try Mnemonic.generate(entropyBitCount: size) }
    }
    for phrase in [
        "", String(repeating: "abandon ", count: 12), String(repeating: "abandon ", count: 11) + "abandon",
        "Abandon " + String(repeating: "abandon ", count: 10) + "about", String(repeating: "a", count: 4096),
    ] {
        #expect(throws: CryptoError.invalidMnemonic) { try Mnemonic(phrase: phrase) }
    }
    #expect(throws: CryptoError.invalidMnemonic) { try HDPrivateKey.ontology(goMnemonic: "") }
}

@Test func hdPathLimitsAndRareGoChildRules() throws {
    for path in ["", "M/0", "m/", "m//0", "m/-1", "m/+1", "m/01", "m/0h", "m/2147483648", "m/4294967296'"] {
        #expect(throws: CryptoError.invalidDerivationPath) { try HDPath(path) }
    }
    #expect(try HDPath("m").indices.isEmpty)
    #expect(HDPath.ontology(index: UInt32.max).description == "m/44'/1024'/0'/0/2147483647'")
    #expect(HDPath.bip44(coin: 0x8000_0400, account: 0x8000_0000, chain: 0, address: 1) == .ontology(index: 1))
    let key = try HDPrivateKey(seed: Data([1, 2, 3]))
    let order = try Hex.decode("ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551")
    // IL=N is not skipped in this Go fork: adding N leaves the scalar unchanged.
    let same = try key.child(at: 1, intermediary: order + Data(repeating: 1, count: 32))
    #expect(try same.exportPrivateKey().exportRawRepresentation() == key.exportPrivateKey().exportRawRepresentation())
    #expect(same.exportChainCode() == Data(repeating: 1, count: 32))
    let opposite = (BigUInt(order) - BigUInt(try key.exportPrivateKey().exportRawRepresentation())).serialize()
    let cancelling = Data(repeating: 0, count: 32 - opposite.count) + opposite + Data(repeating: 0, count: 32)
    #expect(throws: CryptoError.invalidDerivedKey) { try key.child(at: 1, intermediary: cancelling) }
    #expect(throws: CryptoError.invalidDerivedKey) { try key.child(at: 0, intermediary: Data()) }
    var terminal = try Base58Check.decode(key.exportExtendedPrivateKey())
    terminal[4] = 255
    let last = try HDPrivateKey(extendedPrivateKey: Base58Check.encode(terminal))
    #expect(throws: CryptoError.derivationDepthExceeded) { try last.child(at: 0) }
    #expect(throws: CryptoError.derivationDepthExceeded) { try HDPath(indices: Array(repeating: 0, count: 256)) }
    #expect(throws: CryptoError.invalidExtendedKey) { try HDPrivateKey(extendedPrivateKey: key.extendedPublicKey) }
    #expect(throws: CryptoError.invalidExtendedKey) { try HDPrivateKey(extendedPrivateKey: "bad") }
    var malformed = try Base58Check.decode(key.exportExtendedPrivateKey())
    malformed[5] = 1
    #expect(throws: CryptoError.invalidExtendedKey) {
        try HDPrivateKey(extendedPrivateKey: Base58Check.encode(malformed))
    }
    let scalarHex = Hex.encode(try key.exportPrivateKey().exportRawRepresentation())
    #expect(!String(reflecting: key).contains(scalarHex))
    #expect(!String(describing: key).contains(key.exportExtendedPrivateKey()))
    #expect(!Mirror(reflecting: key).children.contains { ["scalar", "chainCode"].contains($0.label) })
}

private struct HDFixture: Codable {
    struct Node: Codable {
        let path: [UInt32]
        var privateHex: String
        var publicHex: String
        var chainCodeHex: String
        var fingerprintHex: String
        var depth: UInt8
        var childIndex: UInt32
        var xprv: String
        var xpub: String
        var address: String
    }
    struct Vector: Codable {
        let source: String
        let phrase: String
        let canonical: Bool
        let entropyHex: String
        let passphrase: String
        var seedHex: String
        var nodes: [Node]
    }
    let goSDKRevision: String
    var vectors: [Vector]
}
