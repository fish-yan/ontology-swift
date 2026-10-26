import Foundation
import OntCore
import OntCrypto
import Testing

// The account gate compares this test-only adapter and both fixture copies.
struct AccountVectors: Codable {
    struct Record: Codable {
        let id: String
        let native: Bool
        let privateHex: String
        let passwordHex: String
        let parameters: ScryptParameters
        var accountJSON: String
    }
    struct Curve: Codable {
        let algorithm: UInt8
        let curve: UInt8
        let go: Bool
        var expected: Bool
    }
    struct Scheme: Codable {
        let algorithm: UInt8
        let scheme: UInt8
        var valid: Bool
    }
    struct Name: Codable {
        let algorithm: UInt8
        var name: String
    }
    struct Prefix: Codable {
        let inputHex: String
        var name: String
    }
    let goSDKRevision: String
    var records: [Record]
    var curves: [Curve]
    var schemes: [Scheme]
    var names: [Name]
    var prefixes: [Prefix]

    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "accounts", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    static func signedRecords(context: CryptoContext, group: String) async throws -> Data {
        let url = try #require(
            Bundle.module.url(forResource: "cryptography", withExtension: "json", subdirectory: "Fixtures"))
        let fields = try #require(JSONValue(json: Data(contentsOf: url)).objectValue)
        var keys: [String: PrivateKey] = [:]
        for value in try #require(fields["keys"]?.arrayValue) {
            let key = try #require(value.objectValue)
            let id = try #require(key["id"]?.stringValue)
            let serialized = try #require(key["serializedPrivateHex"]?.stringValue)
            // Root deliberately does not load extension-only keys.
            if case .boolean(false) = key["native"], group == "native" { continue }
            keys[id] = try PrivateKey(serialized: Hex.decode(serialized), context: context)
        }
        var output: [JSONValue] = []
        for value in try #require(fields["signatures"]?.arrayValue) {
            var vector = try #require(value.objectValue)
            guard vector["group"]?.stringValue == group else { continue }
            let keyID = try #require(vector["keyID"]?.stringValue)
            let key = try #require(keys[keyID])
            let code = try #require(vector["scheme"]).integer(UInt8.self)
            let scheme = try #require(SignatureScheme(rawValue: code))
            let message = try Hex.decode(#require(vector["messageHex"]?.stringValue))
            let input: SigningInput =
                vector["inputMode"]?.stringValue == "ethereumDigest" ? .ethereumDigest(message) : .message(message)
            let account = try Account(privateKey: key, scheme: scheme)
            let original = try Signature(serialized: Hex.decode(#require(vector["signatureHex"]?.stringValue)))
            #expect(try account.publicKey.verify(original, for: input))
            let serviceSignature = try await account.sign(input)
            #expect(try account.publicKey.verify(serviceSignature, for: input))
            #expect(serviceSignature.scheme == scheme)
            if scheme == .sm3SM2 {
                // Go Account.Sign always supplies the default identity. Preserve
                // the source case name but label the actual service ID explicitly.
                #expect(serviceSignature.sm2Identity == Data())
                vector["identityHex"] = .string("")
            }
            vector["signatureHex"] = .string(Hex.encode(serviceSignature.serialized))
            output.append(.object(vector))
        }
        #expect(output.count == (group == "native" ? 45 : 37))
        return try JSONValue.array(output).encoded()
    }

    mutating func verify(context: CryptoContext, includeExtensions: Bool) async throws {
        for index in records.indices {
            let vector = records[index]
            if !includeExtensions && !vector.native { continue }
            let data = try AccountData(
                json: Data(vector.accountJSON.utf8), parameters: vector.parameters, context: context)
            let account = try data.account(password: Hex.decode(vector.passwordHex))
            #expect(Hex.encode(account.exportPrivateKey().exportSerialized()) == vector.privateHex)
            #expect(account.publicKey == data.publicKey)
            #expect(account.scheme == data.scheme)
            #expect(account.address == data.address)
            #expect(data.label == "账户 \(vector.id)")
            #expect(data.isLocked)
            let signer: any TransactionSigner = account
            #expect(try await signer.publicKey == data.publicKey)
            let message = SigningInput.message(Data("Swift AccountData interop".utf8))
            #expect(try account.publicKey.verify(await signer.sign(message), for: message))
            records[index].accountJSON = String(decoding: try data.encoded(), as: UTF8.self)
        }
        for index in curves.indices {
            let vector = curves[index]
            var supported = false
            if let algorithm = KeyAlgorithm(rawValue: vector.algorithm), let curve = KeyCurve(rawValue: vector.curve),
                let descriptor = try? KeyDescriptor(algorithm: algorithm, curve: curve)
            {
                supported = descriptor.supportsAccountCreation
            }
            #expect(supported == vector.expected)
            curves[index].expected = supported
        }
        for index in schemes.indices {
            let vector = schemes[index]
            let supported =
                KeyAlgorithm(rawValue: vector.algorithm).flatMap { algorithm in
                    SignatureScheme(rawValue: vector.scheme)?.supportsAccountCreation(algorithm: algorithm)
                } ?? false
            #expect(supported == vector.valid)
            schemes[index].valid = supported
        }
        for index in names.indices {
            let value = KeyAlgorithm(rawValue: names[index].algorithm)?.accountTypeName ?? "unknown key type"
            #expect(value == names[index].name)
            names[index].name = value
        }
        for index in prefixes.indices {
            let value = KeyCurve.legacyName(inPublicKeyEncoding: try Hex.decode(prefixes[index].inputHex)) ?? ""
            #expect(value == prefixes[index].name)
            prefixes[index].name = value
        }
    }
}

struct GeneratedAccount: Codable {
    let scheme: UInt8
    let passwordHex: String
    let parameters: ScryptParameters
    let accountJSON: String
    let signatureHex: String

    static func make(context: CryptoContext, includeExtensions: Bool) async throws -> [Self] {
        let parameters = try ScryptParameters(n: 16, r: 8, p: 1)
        let password = Data([0x10, 0x20, 0xff])
        var records: [Self] = []
        for scheme in SignatureScheme.allCases where scheme != .keccak256ECDSA {
            if !includeExtensions && [.sha224ECDSA, .sha3With224BitsECDSA, .sm3SM2].contains(scheme) { continue }
            let generated = try Account.generate(scheme: scheme, context: context)
            let data = try AccountData.generate(
                descriptor: generated.publicKey.descriptor, scheme: scheme,
                password: password, parameters: parameters, context: context)
            let account = try data.account(password: password)
            #expect(account.publicKey.descriptor == generated.publicKey.descriptor)
            let message = SigningInput.message(Data("Swift account factory".utf8))
            let signature = try await account.sign(message)
            #expect(try account.publicKey.verify(signature, for: message))
            records.append(
                Self(
                    scheme: scheme.rawValue, passwordHex: Hex.encode(password), parameters: parameters,
                    accountJSON: String(decoding: try data.encoded(), as: UTF8.self),
                    signatureHex: Hex.encode(signature.serialized)))
        }
        return records
    }
}
