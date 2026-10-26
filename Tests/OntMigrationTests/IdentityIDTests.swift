import Foundation
import OntCore
import OntWallet
import Testing

@Test func identityIDsMatchPinnedGo() throws {
    let url = try #require(
        Bundle.module.url(forResource: "identity-id", withExtension: "json", subdirectory: "Fixtures"))
    var fixture = try JSONDecoder().decode(IdentityIDFixture.self, from: Data(contentsOf: url))
    #expect(fixture.goSDKRevision == "7be3a87f67896f1f18a0c404107896d244d00f4a")
    #expect(fixture.records.count == 7)
    for index in fixture.records.indices {
        let record = fixture.records[index]
        let id = IdentityID(nonce: try Hex.decode(record.nonceHex))
        #expect(id.rawValue == record.id)
        #expect(try IdentityID(record.id) == id)
        #expect(id.description == record.id)
        fixture.records[index].id = id.rawValue
    }
    let generated = try IdentityID.generate()
    #expect(try IdentityID(generated.rawValue) == generated)
    if let path = ProcessInfo.processInfo.environment["ONT_IDENTITY_ID_RECORDS"] {
        try JSONEncoder().encode(fixture).write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}

@Test func identityIDsRejectInvalidVersionAndEncoding() throws {
    let id = IdentityID(nonce: Data([0, 1, 2])).rawValue
    for length in 0..<id.count {
        #expect(throws: IdentityIDError.invalidEncoding) { try IdentityID(String(id.prefix(length))) }
    }
    let digest = Hashing.ripemd160(Data([0, 1, 2]))
    let wrongVersion = "did:ont:" + Base58Check.encode(Data([0x42]) + digest)
    let wrongLength = "did:ont:" + Base58Check.encode(Data([0x41]) + digest + Data([0]))
    let corrupt = String(id.dropLast()) + (id.last == "1" ? "2" : "1")
    for input in [
        wrongVersion, wrongLength, corrupt, "did:ONT:" + String(id.dropFirst(8)), id + " ", " " + id,
        "did:ont:" + String(repeating: "1", count: 4096),
    ] {
        #expect(throws: IdentityIDError.invalidEncoding) { try IdentityID(input) }
    }
}

private struct IdentityIDFixture: Codable {
    struct Record: Codable {
        let nonceHex: String
        var id: String
    }
    let goSDKRevision: String
    let source: String
    var records: [Record]
}
