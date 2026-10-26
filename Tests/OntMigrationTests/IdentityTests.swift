import Foundation
import OntCore
import OntCrypto
import OntWallet
import Testing

@Test func nativeControllersAndIdentitiesMatchGo() async throws {
    try await IdentityVectors.load().verify(context: CryptoContext(), group: "native")
}

@Test func identityEditsKeepExtensionsAndRejectDuplicates() throws {
    let vector = try #require(IdentityVectors.load().records.first { $0.id == "P256-GCM" })
    let data = try ControllerData(json: Data(vector.controllerJSON.utf8), parameters: vector.parameters)
    var fields = try #require(JSONValue(json: Data(vector.identityJSON.utf8)).objectValue)
    fields["vendor"] = .number(try JSONNumber("9007199254740993"))
    let original = try Identity(jsonValue: .object(fields), parameters: vector.parameters)
    let edited = try original.updating(
        label: "new", isDefault: false, isLocked: false, extra: .array([.string("retained")]))
    #expect(original.isDefault && original.isLocked && original.label != edited.label)
    #expect(edited.extra == .array([.string("retained")]))
    #expect(edited.jsonValue.objectValue?["vendor"] == fields["vendor"])
    #expect(try Identity(json: edited.encoded(), parameters: vector.parameters).extra == edited.extra)
    let removed = try original.removingController(id: data.id)
    #expect(removed.controllers.isEmpty && original.controllers.count == 1)
    #expect(try removed.adding(data).controllerData(at: 0).id == data.id)
    #expect(throws: WalletError.duplicateControllerID) { try original.adding(data) }
    var controllerFields = try #require(data.jsonValue.objectValue)
    controllerFields["id"] = .string("other-id")
    let alias = try ControllerData(jsonValue: .object(controllerFields), parameters: vector.parameters)
    #expect(throws: WalletError.duplicateControllerKey) { try original.adding(alias) }
    let differentParameters = try ScryptParameters(n: 32, r: 8, p: 1)
    #expect(throws: WalletError.scryptMismatch) { try removed.adding(data.withScryptParameters(differentParameters)) }
    #expect(throws: WalletError.controllerNotFound) { try original.removingController(id: "absent") }
    for index in [-1, 1, Int.max] {
        #expect(throws: WalletError.indexOutOfRange) { try original.controllerData(at: index) }
    }
    for index in [-1, 0, 2, Int.max] {
        #expect(throws: WalletError.indexOutOfRange) { try original.controllerData(goIndex: index) }
    }
    fields["controls"] = .array([data.jsonValue, data.jsonValue])
    #expect(throws: WalletError.duplicateControllerID) {
        try Identity(jsonValue: .object(fields), parameters: vector.parameters)
    }
    fields["controls"] = .array([data.jsonValue, alias.jsonValue])
    #expect(throws: WalletError.duplicateControllerKey) {
        try Identity(jsonValue: .object(fields), parameters: vector.parameters)
    }
    fields["controls"] = .array([.null])
    #expect(throws: WalletError.invalidMetadata) {
        try Identity(jsonValue: .object(fields), parameters: vector.parameters)
    }
    fields["controls"] = .null
    fields["isDEFAULT"] = .boolean(false)
    #expect(throws: WalletError.invalidMetadata) {
        try Identity(jsonValue: .object(fields), parameters: vector.parameters)
    }
}

@Test func controllerMetadataBindsDecryptedKeyAndPreservesUnknownFields() throws {
    let vector = try #require(IdentityVectors.load().records.first { $0.id == "P256-GCM" })
    let password = try Hex.decode(vector.passwordHex)
    var fields = try #require(JSONValue(json: Data(vector.controllerJSON.utf8)).objectValue)
    fields["vendor"] = .number(try JSONNumber("9007199254740993"))
    // A controller's unknown extension must not become account metadata.
    fields["label"] = .array([.string("future controller field")])
    var parameters = try #require(fields["parameters"]?.objectValue)
    parameters["vendor"] = .string("key metadata")
    fields["parameters"] = .object(parameters)
    let original = try ControllerData(jsonValue: .object(fields), parameters: vector.parameters)
    let copied = try ControllerData(
        id: original.id, publicKey: original.publicKey, protectedKey: original.protectedKey, scheme: original.scheme,
        parameters: vector.parameters)
    #expect(try copied.controller(password: password).publicKey == original.publicKey)
    let changed = try original.reencrypted(oldPassword: password, newPassword: Data([1]))
    #expect(changed.jsonValue.objectValue?["vendor"] == fields["vendor"])
    #expect(changed.jsonValue.objectValue?["label"] == fields["label"])
    #expect(changed.jsonValue.objectValue?["parameters"]?.objectValue?["vendor"] == .string("key metadata"))
    #expect(try original.controller(password: password).publicKey == changed.controller(password: Data([1])).publicKey)
    #expect(throws: CryptoError.invalidPassword) {
        try original.reencrypted(oldPassword: password, newPassword: Data())
    }
    let other = try PrivateKey(rawRepresentation: Data(repeating: 0, count: 31) + Data([2]))
    let wrongCipher = try ProtectedKey.encrypt(
        other, password: password, address: original.protectedKey.address, parameters: vector.parameters)
    let mismatched = try original.replacingProtectedKey(wrongCipher)
    #expect(throws: WalletError.invalidMetadata) { try mismatched.controller(password: password) }
    fields["PublicKey"] = fields["publicKey"]
    #expect(throws: WalletError.invalidMetadata) {
        try ControllerData(jsonValue: .object(fields), parameters: vector.parameters)
    }
    fields.removeValue(forKey: "PublicKey")
    fields["id"] = .string("")
    #expect(throws: WalletError.emptyControllerID) {
        try ControllerData(jsonValue: .object(fields), parameters: vector.parameters)
    }
}

@Test func identityControllerFactoryInheritsScryptParameters() throws {
    let parameters = try ScryptParameters(n: 16, r: 8, p: 1)
    let original = try Identity.generate(parameters: parameters)
    let result = try original.addingNewController(id: "controller", password: Data([1]))
    #expect(result.identity.controllers.count == 1 && original.controllers.isEmpty)
    #expect(result.controller.id == "controller")
    let custom = try original.addingNewController(
        id: "ed-controller", password: Data([1]), descriptor: .ed25519, scheme: .ed25519)
    #expect(custom.controller.scheme == .ed25519 && custom.identity.controllers.count == 1)
    #expect(IdentityID.scheme == "did" && IdentityID.method == "ont" && IdentityID.version == 0x41)
    #expect(result.identity.controllers[0].scryptParameters == parameters)
    #expect(try result.identity.controllers[0].controller(password: Data([1])).publicKey == result.controller.publicKey)
    #expect(throws: WalletError.emptyControllerID) {
        try ControllerData.generate(id: "", password: Data([1]), parameters: parameters)
    }
    #expect(throws: CryptoError.invalidPassword) {
        try ControllerData.generate(id: "controller", password: Data(), parameters: parameters)
    }
    #expect(throws: CryptoError.incompatibleScheme) {
        try ControllerData.generate(
            id: "controller", descriptor: .secp256k1, password: Data([1]), parameters: parameters)
    }
}
