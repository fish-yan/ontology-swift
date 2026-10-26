import OntSDK
import Testing

@Test func umbrellaImportExposesCoreValueTypes() throws {
    #expect(try Address(base58: Address.ont.base58) == .ont)
    #expect(try Hash256(hex: Hash256.zero.hex) == .zero)
}
