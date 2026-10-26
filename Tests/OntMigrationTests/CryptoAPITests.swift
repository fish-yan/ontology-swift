import CryptoKit
import Foundation
import OntSDK
import Testing

@Test func productionKeysAndGoSignatureMatrixInteroperate() throws {
    let fixture = try CryptoAPIFixture.load()
    #expect(fixture.schemeNames.count == SignatureScheme.allCases.count)
    for (index, name) in fixture.schemeNames.enumerated() {
        let scheme = try #require(SignatureScheme(rawValue: UInt8(index)))
        #expect(scheme.goName == name)
        #expect(try SignatureScheme(goName: name.lowercased()) == scheme)
    }
    var keys: [String: OntCrypto.PrivateKey] = [:]
    for vector in fixture.keys where vector.native {
        let descriptor = try vector.descriptor()
        let key = try OntCrypto.PrivateKey(rawRepresentation: Hex.decode(vector.privateHex), descriptor: descriptor)
        keys[vector.id] = key
        #expect(key.publicKey.rawRepresentation == (try Hex.decode(vector.publicHex)))
        #expect(key.publicKey.serialized == (try Hex.decode(vector.serializedPublicHex)))
        #expect(key.exportSerialized() == (try Hex.decode(vector.serializedPrivateHex)))
        #expect(try OntCrypto.PrivateKey(serialized: key.exportSerialized()).publicKey == key.publicKey)
        #expect(try OntCrypto.PublicKey(serialized: key.publicKey.serialized) == key.publicKey)
        #expect(
            try OntCrypto.PublicKey(rawRepresentation: Hex.decode(vector.uncompressedHex), descriptor: descriptor)
                == key.publicKey)
    }
    var records: [CryptoAPIFixture.Vector] = []
    for vector in fixture.signatures where vector.group == "native" {
        let key = try #require(keys[vector.keyID])
        let signature = try OntCrypto.Signature(serialized: Hex.decode(vector.signatureHex))
        let input = try vector.input()
        #expect(try key.publicKey.verify(signature, for: input), "Go signature: \(vector.name)")
        #expect(signature.serialized == (try Hex.decode(vector.signatureHex)))
        var record = vector
        record.signatureHex = Hex.encode(try key.sign(input, scheme: signature.scheme).serialized)
        #expect(try key.publicKey.verify(OntCrypto.Signature(serialized: Hex.decode(record.signatureHex)), for: input))
        let changed = try Hex.decode(vector.messageHex) + Data([0])
        if vector.inputMode == "message" {
            #expect(try !key.publicKey.verify(signature, for: .message(changed)))
        }
        records.append(record)
    }
    #expect(records.count == 45)
    if let output = ProcessInfo.processInfo.environment["ONT_NATIVE_CRYPTO_SIGNATURES"] {
        try JSONEncoder().encode(records).write(to: URL(fileURLWithPath: output), options: .atomic)
    }
}

@Test func cryptoRejectsTheSameUnsupportedSigningFamiliesAsGo() throws {
    let fixture = try CryptoAPIFixture.load()
    for rejected in fixture.rejections {
        let vector = try #require(fixture.keys.first { $0.id == rejected.keyID })
        let key = try OntCrypto.PrivateKey(
            rawRepresentation: Hex.decode(vector.privateHex), descriptor: vector.descriptor())
        let scheme = try #require(SignatureScheme(rawValue: rejected.scheme))
        #expect(throws: CryptoError.self) {
            try key.sign(.message(Data("rejected signing family".utf8)), scheme: scheme)
        }
    }
}

@Test func cryptoKeyImportsRejectCorruptionAndRedactPrivateMaterial() throws {
    let seed = Data(repeating: 1, count: 32)
    for descriptor in [KeyDescriptor.p256, .p384, .p521, .secp256k1, .ethereum] {
        #expect(throws: (any Error).self) {
            try OntCrypto.PrivateKey(
                rawRepresentation: Data(repeating: 0, count: descriptor.curve.scalarByteCount), descriptor: descriptor)
        }
        #expect(throws: (any Error).self) {
            try OntCrypto.PublicKey(
                rawRepresentation: Data([2]) + Data(repeating: 0xff, count: descriptor.curve.scalarByteCount),
                descriptor: descriptor)
        }
        #expect(throws: (any Error).self) {
            try OntCrypto.PublicKey(
                rawRepresentation: Data([4]) + Data(repeating: 0, count: descriptor.curve.scalarByteCount * 2),
                descriptor: descriptor)
        }
    }
    let key = try OntCrypto.PrivateKey(rawRepresentation: seed)
    #expect(String(describing: key).contains("redacted"))
    #expect(!String(reflecting: key).contains(Hex.encode(seed)))
    #expect(!Mirror(reflecting: key).children.contains { $0.label == "rawBytes" })
    var mismatch = key.exportSerialized()
    mismatch[2] ^= 1
    #expect(throws: (any Error).self) { try OntCrypto.PrivateKey(serialized: mismatch) }
    let ed = try OntCrypto.PrivateKey(rawRepresentation: seed, descriptor: .ed25519)
    mismatch = ed.exportSerialized()
    mismatch[mismatch.count - 1] ^= 1
    #expect(throws: CryptoError.invalidPrivateKey) { try OntCrypto.PrivateKey(serialized: mismatch) }
    for bytes in [Data(), Data([0x12]), Data([0xff, 2]), Data(repeating: 0, count: 513)] {
        #expect(throws: (any Error).self) { try OntCrypto.PrivateKey(serialized: bytes) }
    }
    #expect(throws: CryptoError.unsupportedKey) { try OntCrypto.PrivateKey(rawRepresentation: seed, descriptor: .sm2) }
    #expect(throws: CryptoError.incompatibleScheme) { try key.sign(.message(seed), scheme: .ed25519) }
    #expect(throws: CryptoError.invalidDigest) { try key.sign(.ethereumDigest(seed)) }
    #expect(throws: CryptoError.invalidSM2Identity) { try key.sign(.message(seed), sm2Identity: Data([1])) }
}

@Test func secpRecoveryFailuresReturnFalseAndEthereumInputsStayExplicit() throws {
    let key = try OntCrypto.PrivateKey.generate(descriptor: .secp256k1)
    let input = SigningInput.message(Data("signature test".utf8))
    let good = try key.sign(input)
    #expect(try key.publicKey.verify(good, for: input))
    let zero = try OntCrypto.Signature(scheme: .sha256ECDSA, payload: Data([27]) + Data(repeating: 0, count: 64))
    #expect(try !key.publicKey.verify(zero, for: input))
    var changed = good.payload
    changed[0] = 27 + ((changed[0] - 27 + 1) & 3)
    #expect(try !key.publicKey.verify(OntCrypto.Signature(scheme: good.scheme, payload: changed), for: input))
    var compressedFlag = good.payload
    compressedFlag[0] += 4
    #expect(try key.publicKey.verify(OntCrypto.Signature(scheme: good.scheme, payload: compressedFlag), for: input))
    let ethereum = try OntCrypto.PrivateKey.generate(descriptor: .ethereum)
    let message = Data(repeating: 0x42, count: 32)
    let signature = try ethereum.sign(.message(message))
    #expect(try ethereum.publicKey.verify(signature, for: .message(message)))
    #expect(try !ethereum.publicKey.verify(signature, for: .ethereumDigest(message)))
    let digest = try CryptoContext().digest(message, algorithm: .keccak256)
    #expect(try ethereum.publicKey.verify(signature, for: .ethereumDigest(digest)))
    #expect(throws: CryptoError.invalidDigest) { try ethereum.sign(.ethereumDigest(Data([1]))) }
}

@Test func cryptoValuesCrossConcurrentTasksWithoutSharedMutableContexts() async throws {
    let key = try OntCrypto.PrivateKey.generate(descriptor: .secp256k1)
    try await withThrowingTaskGroup(of: Bool.self) { group in
        for index in 0..<32 {
            group.addTask {
                let input = SigningInput.message(Data("concurrent \(index)".utf8))
                return try key.publicKey.verify(key.sign(input), for: input)
            }
        }
        for try await result in group { #expect(result) }
    }
}

@Test func nativeKeyGenerationAndCanonicalSerializationRoundTrip() throws {
    for descriptor in [KeyDescriptor.p256, .p384, .p521, .secp256k1, .ed25519, .ethereum] {
        let key = try OntCrypto.PrivateKey.generate(descriptor: descriptor)
        let decoded = try OntCrypto.PrivateKey(serialized: key.exportSerialized())
        #expect(decoded.publicKey == key.publicKey)
        let input = SigningInput.message(Data("generated key".utf8))
        #expect(try decoded.publicKey.verify(key.sign(input), for: input))
    }
}

@Test func signatureFramingRejectsMalformedInputsWithoutCrashes() throws {
    for bytes in [Data(), Data([255, 0]), Data([1]), Data(repeating: 0, count: 8326)] {
        #expect(throws: CryptoError.invalidSignature) { try OntCrypto.Signature(serialized: bytes) }
    }
    #expect(throws: CryptoError.invalidSignature) {
        try OntCrypto.Signature(scheme: .ed25519, payload: Data(repeating: 0, count: 63))
    }
    #expect(throws: CryptoError.invalidSignature) {
        try OntCrypto.Signature(scheme: .sha256ECDSA, payload: Data([35]) + Data(repeating: 0, count: 64))
    }
    #expect(throws: CryptoError.invalidSignature) {
        try OntCrypto.Signature(scheme: .sm3SM2, payload: Data(repeating: 1, count: 65))
    }
    #expect(throws: CryptoError.invalidSignature) {
        try OntCrypto.Signature(
            scheme: .sm3SM2, payload: Data(repeating: 1, count: 8192) + Data([0]) + Data(repeating: 0, count: 64))
    }
    let key = try OntCrypto.PrivateKey.generate()
    let empty = try key.sign(.message(Data()))
    #expect(try !key.publicKey.verify(empty, for: .message(Data())))
    let shorterCurve = try OntCrypto.Signature(scheme: .sha256ECDSA, payload: Data(repeating: 1, count: 56))
    #expect(try !key.publicKey.verify(shorterCurve, for: .message(Data([1]))))
}

@Test func signerProtocolDoesNotRequireSecretExport() async throws {
    let signer: any TransactionSigner = try OpaqueTestSigner()
    let key = try await signer.publicKey
    #expect(try await signer.scheme == .sha256ECDSA)
    let input = SigningInput.message(Data("non-exporting signer".utf8))
    #expect(try key.verify(await signer.sign(input), for: input))
    let local: any TransactionSigner = try KeySigner(privateKey: OntCrypto.PrivateKey.generate())
    let localKey = try await local.publicKey
    #expect(try localKey.verify(await local.sign(input), for: input))
}

private actor OpaqueTestSigner: TransactionSigner {
    private let secret = P256.Signing.PrivateKey()
    let publicKey: OntCrypto.PublicKey
    let scheme = SignatureScheme.sha256ECDSA

    init() throws {
        publicKey = try OntCrypto.PublicKey(rawRepresentation: secret.publicKey.compressedRepresentation)
    }

    func sign(_ input: SigningInput) async throws -> OntCrypto.Signature {
        guard case .message(let message) = input else { throw CryptoError.invalidDigest }
        return try OntCrypto.Signature(scheme: scheme, payload: secret.signature(for: message).rawRepresentation)
    }
}

struct CryptoAPIFixture: Decodable {
    struct Key: Decodable {
        let id: String
        let native: Bool
        let algorithm: UInt8
        let curve: UInt8
        let privateHex: String
        let publicHex: String
        let uncompressedHex: String
        let serializedPublicHex: String
        let serializedPrivateHex: String
        func descriptor() throws -> KeyDescriptor {
            try KeyDescriptor(
                algorithm: #require(KeyAlgorithm(rawValue: algorithm)), curve: #require(KeyCurve(rawValue: curve)))
        }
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
    let schemeNames: [String]
    struct Rejection: Decodable {
        let keyID: String
        let scheme: UInt8
        let goError: String
    }
    let rejections: [Rejection]
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "cryptography", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}
