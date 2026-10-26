import Foundation
import OntCore
import OntCrypto
import OntWallet
import Testing

struct IdentityVectors: Decodable {
    struct Record: Decodable {
        let id: String
        let native: Bool
        let privateHex: String
        let passwordHex: String
        let parameters: ScryptParameters
        let controllerJSON: String
        let identityJSON: String
    }
    struct OutputRecord: Encodable {
        let id: String
        let controllerJSON: String
        let identityJSON: String
        let signatureHex: String
        let reencryptedJSON: String
        let newPasswordHex: String
    }
    struct GeneratedRecord: Encodable {
        let scheme: UInt8
        let passwordHex: String
        let parameters: ScryptParameters
        let controllerJSON: String
        let signatureHex: String
    }
    struct Output: Encodable {
        let group: String
        let records: [OutputRecord]
        let generated: [GeneratedRecord]
    }
    let goSDKRevision: String
    let source: String
    let records: [Record]

    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "identity", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    func verify(context: CryptoContext, group: String) async throws {
        #expect(records.count == 19)
        #expect(goSDKRevision == "7be3a87f67896f1f18a0c404107896d244d00f4a")
        var output: [OutputRecord] = []
        for record in records where record.native == (group == "native") {
            let password = try Hex.decode(record.passwordHex)
            let data = try ControllerData(
                json: Data(record.controllerJSON.utf8), parameters: record.parameters, context: context)
            let controller = try data.controller(password: password)
            #expect(
                controller.id == data.id && controller.publicKey == data.publicKey && controller.scheme == data.scheme)
            #expect(Hex.encode(controller.exportPrivateKey().exportSerialized()) == record.privateHex)
            let input = SigningInput.message(Data("controller Go interop".utf8))
            let signed = try await controller.sign(input)
            #expect(try controller.publicKey.verify(signed, for: input))
            #expect(try controller.publicKey.verify(controller.signature(for: input), for: input))
            let signer = controller.makeSigner()
            #expect(try await controller.publicKey.verify(signer.sign(input), for: input))
            let identity = try Identity(
                json: Data(record.identityJSON.utf8), parameters: record.parameters, context: context)
            #expect(identity.isDefault && identity.isLocked && identity.label == "身份 " + record.id)
            #expect(identity.extra?.objectValue?["source"] == .string(record.id))
            #expect(identity.controllers.count == 1)
            #expect(try identity.controllerData(id: data.id).controller(password: password).publicKey == data.publicKey)
            #expect(
                try identity.controllerData(publicKey: data.publicKey).controller(password: password).publicKey
                    == data.publicKey)
            #expect(try identity.controllerData(goIndex: 1).controller(password: password).publicKey == data.publicKey)
            #expect(try identity.controllerData(id: data.id).publicKey == data.publicKey)
            #expect(try identity.controllerData(publicKey: data.publicKey).id == data.id)
            #expect(try identity.controllerData(at: 0).id == data.id)
            #expect(try identity.controllerData(goIndex: 1).id == data.id)
            let changed = try data.reencrypted(oldPassword: password, newPassword: Data([1, 2, 3]))
            #expect(changed.protectedKey.encryptionAlgorithm == "aes-256-gcm")
            #expect(try changed.controller(password: Data([1, 2, 3])).publicKey == data.publicKey)
            #expect(throws: CryptoError.decryptionFailed) { try changed.controller(password: password) }
            output.append(
                OutputRecord(
                    id: record.id, controllerJSON: String(decoding: try data.encoded(), as: UTF8.self),
                    identityJSON: String(decoding: try identity.encoded(), as: UTF8.self),
                    signatureHex: Hex.encode(signed.serialized),
                    reencryptedJSON: String(decoding: try changed.encoded(), as: UTF8.self), newPasswordHex: "010203"))
        }
        #expect(!output.isEmpty)
        var generated: [GeneratedRecord] = []
        let descriptors: [KeyDescriptor] = [
            .p224, .p256, .p384, .p521, .p224, .p256, .p384, .p521, .p256, .sm2, .ed25519,
        ]
        let parameters = try ScryptParameters(n: 16, r: 8, p: 1)
        for (index, descriptor) in descriptors.enumerated() {
            let native = ![0, 4, 9].contains(index)
            guard native == (group == "native") else { continue }
            let scheme = try #require(SignatureScheme(rawValue: UInt8(index)))
            let data = try ControllerData.generate(
                id: "generated-\(index)", descriptor: descriptor, scheme: scheme, password: Data([1]),
                parameters: parameters, context: context)
            let controller = try data.controller(password: Data([1]))
            let signature = try await controller.sign(.message(Data("controller factory".utf8)))
            generated.append(
                GeneratedRecord(
                    scheme: scheme.rawValue, passwordHex: "01", parameters: parameters,
                    controllerJSON: String(decoding: try data.encoded(), as: UTF8.self),
                    signatureHex: Hex.encode(signature.serialized)))
        }
        #expect(generated.count == (group == "native" ? 8 : 3))
        if let path = ProcessInfo.processInfo.environment[
            group == "native" ? "ONT_IDENTITY_NATIVE_RECORDS" : "ONT_IDENTITY_EXTRA_RECORDS"]
        {
            try JSONEncoder().encode(Output(group: group, records: output, generated: generated)).write(
                to: URL(fileURLWithPath: path), options: .atomic)
        }
    }
}
