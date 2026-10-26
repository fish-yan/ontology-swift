import Foundation
import OntCore
import OntCrypto
import Testing

@Test func wifMatchesOriginalGoDataAndScalarBoundaries() throws {
    let url = try #require(Bundle.module.url(forResource: "wif", withExtension: "json", subdirectory: "Fixtures"))
    var fixture = try JSONDecoder().decode(WIFFixture.self, from: Data(contentsOf: url))
    #expect(fixture.vectors.count == 3)
    for index in fixture.vectors.indices {
        let vector = fixture.vectors[index]
        let key = try PrivateKey(wif: vector.wif)
        #expect(key.descriptor == .p256)
        #expect(try key.exportRawRepresentation() == Hex.decode(vector.privateHex))
        #expect(try key.publicKey.serialized == Hex.decode(vector.publicHex))
        let importedRaw = try PrivateKey(rawRepresentation: Hex.decode(vector.privateHex))
        #expect(try importedRaw.exportWIF() == vector.wif)
        // Export actual Swift results for the independent Go gate.
        fixture.vectors[index].privateHex = Hex.encode(key.exportRawRepresentation())
        fixture.vectors[index].publicHex = Hex.encode(key.publicKey.serialized)
        fixture.vectors[index].wif = try key.exportWIF()
    }
    if let path = ProcessInfo.processInfo.environment["ONT_WIF_RECORDS"] {
        try JSONEncoder().encode(fixture).write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}

@Test func wifRejectsCorruptionAndAmbiguousKeyFormats() throws {
    let scalar = Data(repeating: 0, count: 31) + Data([1])
    let payload = Data([0x80]) + scalar + Data([1])
    let valid = Base58Check.encode(payload)
    for end in 0..<valid.count {
        #expect(throws: (any Error).self) { try PrivateKey(wif: String(valid.prefix(end))) }
    }
    for invalid in ["0", "\n" + valid, valid + " ", "1" + valid, String(repeating: "1", count: 4096)] {
        #expect(throws: CryptoError.invalidWIF) { try PrivateKey(wif: invalid) }
    }
    // These have valid checksums but invalid WIF headers, markers or sizes.
    let invalidPayloads: [Data] = [
        Data([0x81]) + scalar + Data([1]), Data(payload.dropLast()) + Data([2]),
        Data([0x80]) + scalar, payload + Data([0]),
    ]
    for invalid in invalidPayloads {
        #expect(throws: CryptoError.invalidWIF) { try PrivateKey(wif: Base58Check.encode(invalid)) }
    }
    let corrupted = String(valid.dropLast()) + (valid.last == "1" ? "2" : "1")
    #expect(throws: CryptoError.invalidWIF) { try PrivateKey(wif: corrupted) }
    let order = try Hex.decode("ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551")
    for invalidScalar in [Data(repeating: 0, count: 32), order, Data(repeating: 255, count: 32)] {
        #expect(throws: CryptoError.invalidPrivateKey) {
            try PrivateKey(wif: Base58Check.encode(Data([0x80]) + invalidScalar + Data([1])))
        }
    }
    let descriptors = [
        KeyDescriptor.secp256k1, .ethereum, .ed25519,
        try KeyDescriptor(algorithm: .sm2, curve: .p256),
    ]
    for descriptor in descriptors {
        let key = try PrivateKey(rawRepresentation: scalar, descriptor: descriptor)
        #expect(throws: CryptoError.unsupportedKey) { try key.exportWIF() }
    }
}

private struct WIFFixture: Codable {
    struct Vector: Codable {
        let id: String
        let source: String
        var privateHex: String
        var publicHex: String
        var wif: String
    }
    let goSDKRevision: String
    var vectors: [Vector]
}
