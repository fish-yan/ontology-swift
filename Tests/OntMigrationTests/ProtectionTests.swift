import Foundation
import OntCore
import Testing

@testable import OntCrypto

@Test func protectedNativeKeysMatchGoIncludingOriginalDefaultScrypt() throws {
    var fixture = try ProtectionVectors.load()
    try fixture.verify(context: CryptoContext(), includeExtensions: false)
}

@Test func protectedKeyFailuresAndReencryptionPreserveSource() throws {
    let fixture = try ProtectionVectors.load()
    let gcm = try #require(fixture.records.first { $0.id == "P256-GCM" })
    let legacy = try #require(fixture.records.first { $0.id == "P256-CTR" })
    let password = try Hex.decode(gcm.passwordHex)
    var fields = try #require(JSONValue(json: Data(gcm.protectedJSON.utf8)).objectValue)
    fields["vendor"] = .object(["counter": .number(try JSONNumber("9007199254740993"))])
    fields["hash"] = .string("sha256")
    fields["parameters"] = .object(["curve": .string("p-256"), "vendor": .string("preserve")])
    let protected = try ProtectedKey(jsonValue: .object(fields))
    let before = try protected.encoded()
    #expect(throws: CryptoError.decryptionFailed) {
        try protected.decrypt(password: Data([1]), parameters: gcm.parameters)
    }
    #expect(throws: CryptoError.invalidPassword) { try protected.decrypt(password: Data(), parameters: gcm.parameters) }
    let changed = try protected.reencrypted(
        oldPassword: password, newPassword: Data([1, 2]),
        oldParameters: gcm.parameters, newParameters: gcm.parameters)
    #expect(try protected.encoded() == before)
    #expect(changed.salt != protected.salt)
    #expect(changed.jsonValue.objectValue?["vendor"] == fields["vendor"])
    #expect(changed.jsonValue.objectValue?["parameters"]?.objectValue?["vendor"] == .string("preserve"))
    #expect(
        try changed.decrypt(password: Data([1, 2]), parameters: gcm.parameters).exportSerialized()
            == Hex.decode(gcm.privateHex))
    #expect(throws: CryptoError.invalidPassword) {
        try protected.reencrypted(
            oldPassword: password, newPassword: Data(), oldParameters: gcm.parameters, newParameters: gcm.parameters)
    }
    #expect(try protected.encoded() == before)
    for field in ["address", "key", "salt"] {
        var corrupted = fields
        corrupted[field] = .string(
            field == "address" ? "tampered" : Data(repeating: 3, count: field == "salt" ? 16 : 17).base64EncodedString()
        )
        let value = try ProtectedKey(jsonValue: .object(corrupted))
        #expect(throws: CryptoError.decryptionFailed) {
            try value.decrypt(password: password, parameters: gcm.parameters)
        }
    }
    let ctr = try ProtectedKey(json: Data(legacy.protectedJSON.utf8))
    // This public scalar-1 fixture has one byte of CTR plaintext. Go confirms
    // password [1] collides on that byte; address checking cannot authenticate it.
    #expect(
        try ctr.decrypt(password: Data([1]), parameters: legacy.parameters).exportSerialized()
            == Hex.decode(legacy.privateHex))
    #expect(throws: CryptoError.decryptionFailed) {
        try ctr.decrypt(password: Data("incorrect password".utf8), parameters: legacy.parameters)
    }
    let migrated = try ctr.reencrypted(
        oldPassword: password, newPassword: password,
        oldParameters: legacy.parameters, newParameters: legacy.parameters)
    #expect(migrated.encryptionAlgorithm == "aes-256-gcm")
    #expect(
        try migrated.decrypt(password: password, parameters: legacy.parameters).exportSerialized()
            == Hex.decode(legacy.privateHex))
    var aliases = fields
    aliases["Address"] = aliases.removeValue(forKey: "address")
    let aliased = try ProtectedKey(jsonValue: .object(aliases))
    #expect(
        try aliased.decrypt(password: password, parameters: gcm.parameters).exportSerialized()
            == Hex.decode(gcm.privateHex))
    aliases["address"] = .string("duplicate")
    #expect(throws: CryptoError.invalidProtectedKey) { try ProtectedKey(jsonValue: .object(aliases)) }
    let ed = try #require(fixture.records.first { $0.id == "Ed25519-GCM" })
    var edFields = try #require(JSONValue(json: Data(ed.protectedJSON.utf8)).objectValue)
    edFields["parameters"] = .object(["vendor": .string("preserve Ed25519 metadata")])
    let edKey = try ProtectedKey(jsonValue: .object(edFields))
    let changedEd = try edKey.reencrypted(
        oldPassword: Hex.decode(ed.passwordHex), newPassword: Data([2]),
        oldParameters: ed.parameters, newParameters: ed.parameters)
    #expect(changedEd.jsonValue.objectValue?["parameters"] == edFields["parameters"])
}

@Test func scryptRejectsOverflowAndResourceExhaustionBeforeBackend() throws {
    for values in [
        (0, 8, 1, 64), (1, 8, 1, 64), (3, 8, 1, 64), (16, 0, 1, 64), (16, 8, 0, 64), (16, 8, 1, 31),
        (16, Int.max, 1, 64),
    ] {
        #expect(throws: CryptoError.invalidScryptParameters) {
            try ScryptParameters(n: values.0, r: values.1, p: values.2, derivedKeyLength: values.3)
        }
    }
    let limits = try ScryptLimits(maximumMemoryBytes: 1, maximumWork: 1)
    #expect(throws: CryptoError.resourceLimitExceeded) {
        try ScryptParameters().deriveKey(password: Data([1]), salt: Data([1]), limits: limits)
    }
    #expect(throws: CryptoError.resourceLimitExceeded) {
        try ScryptParameters(n: 16, r: 8, p: 1, derivedKeyLength: Int.max).deriveKey(
            password: Data([1]), salt: Data([1]))
    }
    #expect(throws: CryptoError.invalidScryptParameters) {
        try JSONDecoder().decode(ScryptParameters.self, from: Data(#"{"n":16,"r":8,"p":1}"#.utf8))
    }
}

@Test func protectedKeySchemaRejectsMalformedKnownFields() throws {
    let fixture = try ProtectionVectors.load()
    let vector = try #require(fixture.records.first { $0.id == "P256-GCM" })
    let fields = try #require(JSONValue(json: Data(vector.protectedJSON.utf8)).objectValue)
    let invalid: [(String, JSONValue)] = [
        ("enc-alg", .string("unknown")), ("algorithm", .string("unknown")),
        ("key", .string("!")), ("key", .string(Data(repeating: 0, count: 16).base64EncodedString())),
        ("salt", .string("")), ("salt", .boolean(false)), ("hash", .object([:])),
        ("parameters", .array([])), ("parameters", .object(["curve": .string("P-999")])),
    ]
    for (name, value) in invalid {
        var corrupted = fields
        corrupted[name] = value
        #expect(throws: CryptoError.invalidProtectedKey) { try ProtectedKey(jsonValue: .object(corrupted)) }
    }
    let key = try PrivateKey(rawRepresentation: Data(repeating: 0, count: 31) + Data([1]), descriptor: .ethereum)
    #expect(throws: CryptoError.unsupportedKey) {
        try ProtectedKey.encrypt(key, password: Data([1]), parameters: vector.parameters)
    }
}
