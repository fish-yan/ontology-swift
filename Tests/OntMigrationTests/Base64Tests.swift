import Foundation
import OntSDK
import Testing

private struct Base64Vectors: Decodable {
    struct Record: Decodable {
        let id: String
        let input: String
        let accepted: Bool
        let hex: String
    }
    struct Protected: Decodable {
        let id: String
        let json: String
        let accepted: Bool
        let keyHex: String
        let saltHex: String
    }
    let records: [Record]
    let protectedKeys: [Protected]
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "base64", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

@Test func base64AndProtectedKeyGrammarMatchGoStandardLibrary() throws {
    let fixture = try Base64Vectors.load()
    #expect(fixture.records.count == 19 && fixture.protectedKeys.count == 12)
    var records: [JSONValue] = []
    var protected: [JSONValue] = []
    for record in fixture.records {
        var accepted = false
        var data = Data()
        do {
            data = try Base64.decode(record.input)
            accepted = true
        } catch { #expect(!record.accepted, Comment(rawValue: record.id)) }
        #expect(accepted == record.accepted, Comment(rawValue: record.id))
        if accepted {
            #expect(Hex.encode(data) == record.hex)
            #expect(try Base64.decode(Base64.encode(data)) == data)
        }
        records.append(
            .object(["id": .string(record.id), "accepted": .boolean(accepted), "hex": .string(Hex.encode(data))]))
    }
    for record in fixture.protectedKeys {
        var accepted = false
        var key = Data()
        var salt = Data()
        do {
            let model = try ProtectedKey(json: Data(record.json.utf8))
            key = model.ciphertext
            salt = model.salt
            accepted = true
            #expect(try JSONValue(json: model.encoded()) == JSONValue(json: Data(record.json.utf8)))
        } catch { #expect(!record.accepted, Comment(rawValue: record.id)) }
        #expect(accepted == record.accepted, Comment(rawValue: record.id))
        if accepted { #expect(Hex.encode(key) == record.keyHex && Hex.encode(salt) == record.saltHex) }
        protected.append(
            .object([
                "id": .string(record.id), "accepted": .boolean(accepted), "keyHex": .string(Hex.encode(key)),
                "saltHex": .string(Hex.encode(salt)),
            ]))
    }
    if let path = ProcessInfo.processInfo.environment["ONT_BASE64_RECORDS"] {
        try JSONValue.object(["records": .array(records), "protectedKeys": .array(protected)]).encoded().write(
            to: URL(fileURLWithPath: path))
    }
}

@Test func base64LimitsAndInvalidGrammarAreExplicit() throws {
    #expect(try Base64.decode("", maximumCharacters: 0).isEmpty)
    #expect(throws: EncodingError.limitExceeded) { try Base64.decode("AA==", maximumCharacters: 3) }
    #expect(throws: EncodingError.limitExceeded) { try Base64.decode("", maximumCharacters: -1) }
    for input in ["AA===", "AA-_", "AAAA####", "AAA=AAAA"] {
        #expect(throws: EncodingError.invalidBase64) { try Base64.decode(input) }
    }
}
