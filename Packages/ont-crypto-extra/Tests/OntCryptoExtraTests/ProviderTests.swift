import Foundation
import OntCore
import OntCrypto
import OntCryptoExtra
import Testing

@Test func productionOpenSSLProviderInteroperatesWithFullGoMatrix() throws {
    let fixture = try ExtraFixture.load()
    let context = CryptoContext(additionalProviders: [OpenSSLProvider()])
    var keys: [String: PrivateKey] = [:]
    for vector in fixture.keys {
        let descriptor = try KeyDescriptor(
            algorithm: #require(KeyAlgorithm(rawValue: vector.algorithm)),
            curve: #require(KeyCurve(rawValue: vector.curve)))
        let key = try PrivateKey(
            rawRepresentation: Hex.decode(vector.privateHex), descriptor: descriptor, context: context)
        keys[vector.id] = key
        #expect(key.publicKey.serialized == (try Hex.decode(vector.serializedPublicHex)))
        #expect(key.exportSerialized() == (try Hex.decode(vector.serializedPrivateHex)))
        #expect(try PrivateKey(serialized: key.exportSerialized(), context: context).publicKey == key.publicKey)
        #expect(
            try PublicKey(
                rawRepresentation: Hex.decode(vector.uncompressedHex), descriptor: descriptor, context: context)
                == key.publicKey)
    }
    var records: [ExtraFixture.Vector] = []
    for vector in fixture.signatures {
        do {
            let key = try #require(keys[vector.keyID])
            let signature = try Signature(serialized: Hex.decode(vector.signatureHex))
            let input = try vector.input()
            #expect(try key.publicKey.verify(signature, for: input), "Go signature: \(vector.name)")
            guard vector.group == "extra" else { continue }
            let generated = try key.sign(input, scheme: signature.scheme, sm2Identity: Hex.decode(vector.identityHex))
            #expect(try key.publicKey.verify(generated, for: input), "Swift signature: \(vector.name)")
            let changed = SigningInput.message(try Hex.decode(vector.messageHex) + Data([1]))
            #expect(try !key.publicKey.verify(signature, for: changed))
            var record = vector
            record.signatureHex = Hex.encode(generated.serialized)
            records.append(record)
        } catch {
            Issue.record("Provider failure for \(vector.name): \(error)")
            throw error
        }
    }
    #expect(records.count == 37)
    if let output = ProcessInfo.processInfo.environment["ONT_PRODUCTION_EXTRA_SIGNATURES"] {
        try JSONEncoder().encode(records).write(to: URL(fileURLWithPath: output), options: .atomic)
    }
}

@Test func extensionKeyGenerationValidationAndIdentityAreBounded() throws {
    let context = CryptoContext(additionalProviders: [OpenSSLProvider()])
    let descriptions = [
        KeyDescriptor.p224, .sm2,
        try KeyDescriptor(algorithm: .sm2, curve: .p224), try KeyDescriptor(algorithm: .ecdsa, curve: .sm2),
    ]
    for descriptor in descriptions {
        let key = try PrivateKey.generate(descriptor: descriptor, context: context)
        let scheme: SignatureScheme = descriptor.curve == .p224 ? .sha224ECDSA : .sm3SM2
        let input = SigningInput.message(Data("extra generated key".utf8))
        #expect(try key.publicKey.verify(key.sign(input, scheme: scheme), for: input))
        #expect(throws: CryptoError.invalidPrivateKey) {
            try PrivateKey(
                rawRepresentation: Data(repeating: 0, count: descriptor.curve.scalarByteCount), descriptor: descriptor,
                context: context)
        }
        #expect(throws: CryptoError.invalidPublicKey) {
            try PublicKey(
                rawRepresentation: Data([4]) + Data(repeating: 0, count: descriptor.curve.scalarByteCount * 2),
                descriptor: descriptor, context: context)
        }
    }
    let sm2 = try PrivateKey.generate(descriptor: .sm2, context: context)
    let input = SigningInput.message(Data([1, 2, 3]))
    let signature = try sm2.sign(input, sm2Identity: Data("custom".utf8))
    #expect(signature.sm2Identity == Data("custom".utf8))
    let changedID = try Signature(
        scheme: .sm3SM2, payload: Data("changed".utf8) + Data([0]) + signature.payload.suffix(64))
    #expect(try !sm2.publicKey.verify(changedID, for: input))
    #expect(throws: CryptoError.invalidSM2Identity) { try sm2.sign(input, sm2Identity: Data([1, 0, 2])) }
    #expect(throws: CryptoError.invalidSM2Identity) {
        try sm2.sign(input, sm2Identity: Data(repeating: 1, count: 8192))
    }
    let zeros = try Signature(scheme: .sm3SM2, payload: Data(repeating: 0, count: 65))
    #expect(try !sm2.publicKey.verify(zeros, for: input))
    #expect(!OpenSSLProvider().supports(key: .secp256k1, scheme: .sha256ECDSA))
}

@Test func extensionProviderSupportsIndependentConcurrentOperations() async throws {
    let context = CryptoContext(additionalProviders: [OpenSSLProvider()])
    let keys = try [KeyDescriptor.p224, .sm2].map {
        try PrivateKey.generate(descriptor: $0, context: context)
    }
    try await withThrowingTaskGroup(of: Void.self) { group in
        for index in 0..<32 {
            group.addTask {
                let key = keys[index % keys.count]
                let scheme: SignatureScheme = index % 2 == 0 ? .sha512ECDSA : .sm3SM2
                let input = SigningInput.message(Data("parallel extension \(index)".utf8))
                let signature = try key.sign(input, scheme: scheme)
                #expect(try key.publicKey.verify(signature, for: input))
            }
        }
        try await group.waitForAll()
    }
}

@Test func extensionDigestsAndInvalidScalars() throws {
    let provider = OpenSSLProvider()
    // Standard digest vectors, independent of signatures and DER conversion.
    #expect(
        try Hex.encode(provider.digest(Data(), algorithm: .ripemd160))
            == "9c1185a5c5e9fc54612808977ee8f548b2258d31")
    #expect(
        try Hex.encode(provider.digest(Data("abc".utf8), algorithm: .sm3))
            == "66c7f0f462eeedd9d1f2d46bdc10e4e24167c4875cf2f7a2297da02b8f4ba8e0")
    #expect(throws: CryptoError.unsupportedDigest) { try provider.digest(Data(), algorithm: .sha256) }
    for descriptor in [KeyDescriptor.p224, .sm2] {
        #expect(throws: CryptoError.invalidPrivateKey) {
            try provider.publicKey(
                for: Data(repeating: 255, count: descriptor.curve.scalarByteCount), descriptor: descriptor)
        }
        let key = try PrivateKey.generate(
            descriptor: descriptor, context: CryptoContext(additionalProviders: [provider]))
        for scheme: SignatureScheme in [.sha256ECDSA, .sm3SM2] {
            if !provider.supports(key: descriptor, scheme: scheme) { continue }
            #expect(
                try !provider.verify(
                    payload: Data(repeating: 1, count: 32),
                    signature: Data(repeating: 0, count: descriptor.curve.scalarByteCount * 2),
                    publicKey: key.publicKey.rawRepresentation, descriptor: descriptor, scheme: scheme,
                    sm2Identity: Data()))
        }
    }
}

private struct ExtraFixture: Decodable {
    struct Key: Decodable {
        let id: String
        let algorithm: UInt8
        let curve: UInt8
        let privateHex: String
        let uncompressedHex: String
        let serializedPublicHex: String
        let serializedPrivateHex: String
    }
    struct Vector: Codable {
        let name: String
        let keyID: String
        let scheme: UInt8
        let inputMode: String
        let messageHex: String
        let goVerifyHex: String
        let identityHex: String
        var signatureHex: String
        let group: String
        func input() throws -> SigningInput {
            let bytes = try Hex.decode(messageHex)
            return inputMode == "ethereumDigest" ? .ethereumDigest(bytes) : .message(bytes)
        }
    }
    let keys: [Key]
    let signatures: [Vector]
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "cryptography", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}
