import Foundation
import OntCore
import OntCrypto
import Testing

@Test func publicHDImportUsesNativeValidationAndExplicitTweakBackend() throws {
    let privateNode = try HDPrivateKey(seed: Data([1, 2, 3]))
    let node = try privateNode.publicNode()
    #expect(node.extendedPublicKey == privateNode.extendedPublicKey)
    #expect(node.publicKey == privateNode.publicKey)
    #expect(node.exportChainCode() == privateNode.exportChainCode())
    #expect(throws: CryptoError.unsupportedOperation) { try node.child(at: 0) }
    #expect(throws: CryptoError.invalidDerivationPath) { try node.child(at: 0x8000_0000) }
    #expect(throws: CryptoError.invalidExtendedKey) {
        try HDPublicKey(extendedPublicKey: privateNode.exportExtendedPrivateKey())
    }
    #expect(throws: (any Error).self) { try HDPublicKey(extendedPublicKey: "bad") }
    var payload = try Base58Check.decode(node.extendedPublicKey)
    payload[5] = 1
    #expect(throws: CryptoError.invalidExtendedKey) {
        try HDPublicKey(extendedPublicKey: Base58Check.encode(payload))
    }
    payload[4] = 255
    let terminal = try HDPublicKey(extendedPublicKey: Base58Check.encode(payload))
    #expect(throws: CryptoError.derivationDepthExceeded) { try terminal.child(at: 0) }
    #expect(!String(reflecting: node).contains(node.extendedPublicKey))
    #expect(!Mirror(reflecting: node).children.contains { ["chainCode", "context"].contains($0.label) })
}
