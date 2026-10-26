import Foundation
import OntCore
import OntCrypto
import Testing

@Test func accountDataAndHelpersMatchGo() async throws {
    var vectors = try AccountVectors.load()
    try await vectors.verify(context: CryptoContext(), includeExtensions: false)
    #expect(try await GeneratedAccount.make(context: CryptoContext(), includeExtensions: false).count == 8)
    let signatures = try await AccountVectors.signedRecords(context: CryptoContext(), group: "native")
    if let path = ProcessInfo.processInfo.environment["ONT_ACCOUNT_NATIVE_SIGNATURES"] {
        try signatures.write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}

@Test func accountMetadataValidationAndValueCopies() async throws {
    let fixture = try AccountVectors.load()
    let vector = try #require(fixture.records.first { $0.id == "P256-GCM" })
    let password = try Hex.decode(vector.passwordHex)
    var fields = try #require(JSONValue(json: Data(vector.accountJSON.utf8)).objectValue)
    fields["vendor"] = .object(["counter": .number(try JSONNumber("9007199254740993"))])
    let original = try AccountData(jsonValue: .object(fields), parameters: vector.parameters)
    let before = try original.encoded()
    let edited = try original.updating(label: "new label", isDefault: true, isLocked: false)
    #expect(original.label == "账户 P256-GCM")
    #expect(edited.label == "new label" && edited.isDefault && !edited.isLocked)
    #expect(edited.jsonValue.objectValue?["vendor"] == fields["vendor"])
    #expect(try original.encoded() == before)
    let changed = try original.reencrypted(
        oldPassword: password, newPassword: Data([1, 2]), newParameters: vector.parameters)
    #expect(changed.scryptParameters == vector.parameters)
    #expect(changed.jsonValue.objectValue?["vendor"] == fields["vendor"])
    #expect(try changed.account(password: Data([1, 2])).publicKey == original.publicKey)
    #expect(throws: CryptoError.decryptionFailed) { try changed.account(password: password) }
    #expect(try original.encoded() == before)
    let other = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([2]))
    var corrupted = fields
    corrupted["publicKey"] = .string(Hex.encode(other.publicKey.serialized))
    #expect(throws: CryptoError.invalidAccountMetadata) {
        try AccountData(jsonValue: .object(corrupted), parameters: vector.parameters)
    }
    let mismatchedCipher = try ProtectedKey.encrypt(
        other.exportPrivateKey(), password: password,
        address: original.address.base58, parameters: vector.parameters)
    let mismatched = try original.replacingProtectedKey(mismatchedCipher)
    #expect(throws: CryptoError.invalidAccountMetadata) { try mismatched.account(password: password) }
    #expect(try original.encoded() == before)
    let changedParameters = try ScryptParameters(n: 32, r: 8, p: 1)
    #expect(original.withScryptParameters(changedParameters).scryptParameters == changedParameters)
    #expect(original.scryptParameters == vector.parameters)
    corrupted = fields
    corrupted["PublicKey"] = fields["publicKey"]
    #expect(throws: CryptoError.invalidAccountMetadata) {
        try AccountData(jsonValue: .object(corrupted), parameters: vector.parameters)
    }
    #expect(throws: CryptoError.incompatibleScheme) {
        try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([1]), scheme: .sm3SM2)
    }
    #expect(throws: CryptoError.unsupportedOperation) { try Account.generate(scheme: .keccak256ECDSA) }
    #expect(throws: CryptoError.incompatibleScheme) {
        try AccountData.generate(descriptor: .secp256k1, password: password, parameters: vector.parameters)
    }
    let account = try original.account(password: password)
    let signer = account.makeSigner()
    let input = SigningInput.message(Data([1, 2, 3]))
    #expect(try account.publicKey.verify(await signer.sign(input), for: input))
    #expect(!String(reflecting: account).contains(Hex.encode(account.exportPrivateKey().exportRawRepresentation())))
    #expect(!Mirror(reflecting: original).children.contains { $0.label == "context" })
}
