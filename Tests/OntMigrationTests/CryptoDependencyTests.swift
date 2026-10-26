import BigInt
import CryptoKit
import CryptoSwift
import Foundation
import P256K
import Testing

@Test func dependenciesPerformRealCryptographicOperations() throws {
    let message = Data("ontology-swift dependency probe".utf8)
    let privateKey = try P256.Signing.PrivateKey(rawRepresentation: Data(repeating: 1, count: 32))
    let signature = try privateKey.signature(for: message)
    #expect(privateKey.publicKey.isValidSignature(signature, for: message))

    let recoveryKey = try P256K.Recovery.PrivateKey(dataRepresentation: Data(repeating: 1, count: 32))
    let recoverySignature = recoveryKey.signature(for: message)
    let recovered = P256K.Recovery.PublicKey(message, signature: recoverySignature)
    #expect(recovered.dataRepresentation == recoveryKey.publicKey.dataRepresentation)

    let scrypt = try Scrypt(password: Array("password".utf8), salt: Array("NaCl".utf8), dkLen: 64, N: 1024, r: 8, p: 1)
        .calculate()
    #expect(scrypt.count == 64)
    #expect((BigUInt(1) << 256).bitWidth == 257)
}

@Test func verifyGoSignaturesAndProduceSwiftSignatures() throws {
    let fixture = try CompatibilityFixture.load()
    var records: [CryptoVector] = []
    for vector in fixture.crypto where ["P-256", "P-384", "P-521", "ed25519", "secp256k1"].contains(vector.curve) {
        let message = try decodeHex(vector.messageHex)
        let scalar = try decodeHex(vector.privateKeyHex)
        let goSignature = try decodeHex(vector.signatureHex)
        let publicKey = try decodeHex(vector.rawPublicKeyHex)
        var record = vector
        switch (vector.curve, vector.scheme) {
        case ("P-256", 1):
            let key = try P256.Signing.PrivateKey(rawRepresentation: scalar)
            #expect(key.publicKey.compressedRepresentation == publicKey)
            #expect(
                key.publicKey.isValidSignature(
                    try P256.Signing.ECDSASignature(rawRepresentation: goSignature), for: message))
            record.signatureHex = encodeHex(try key.signature(for: message).rawRepresentation)
        case ("P-384", 2):
            let key = try P384.Signing.PrivateKey(rawRepresentation: scalar)
            #expect(key.publicKey.compressedRepresentation == publicKey)
            #expect(
                key.publicKey.isValidSignature(
                    try P384.Signing.ECDSASignature(rawRepresentation: goSignature.dropFirst()), for: message))
            record.signatureHex = encodeHex(Data([2]) + (try key.signature(for: message).rawRepresentation))
        case ("P-521", 3):
            let key = try P521.Signing.PrivateKey(rawRepresentation: scalar)
            #expect(key.publicKey.compressedRepresentation == publicKey)
            #expect(
                key.publicKey.isValidSignature(
                    try P521.Signing.ECDSASignature(rawRepresentation: goSignature.dropFirst()), for: message))
            record.signatureHex = encodeHex(Data([3]) + (try key.signature(for: message).rawRepresentation))
        case ("ed25519", 10):
            let key = try Curve25519.Signing.PrivateKey(rawRepresentation: scalar)
            #expect(key.publicKey.rawRepresentation == publicKey)
            #expect(key.publicKey.isValidSignature(goSignature.dropFirst(), for: message))
            record.signatureHex = encodeHex(Data([10]) + (try key.signature(for: message)))
        case ("secp256k1", 1):
            // Go's compact recovery wire format is scheme || (27 + recoveryID) || r || s.
            #expect(goSignature.count == 66)
            let recoveryID = try #require(goSignature.dropFirst().first)
            let parsed = try P256K.Recovery.ECDSASignature(
                compactRepresentation: goSignature.dropFirst(2), recoveryId: Int32(recoveryID) - 27)
            let recovered = P256K.Recovery.PublicKey(message, signature: parsed)
            #expect(recovered.dataRepresentation == publicKey)
            let key = try P256K.Recovery.PrivateKey(dataRepresentation: scalar)
            #expect(key.publicKey.dataRepresentation == publicKey)
            let signed = key.signature(for: message).compactRepresentation
            record.signatureHex = encodeHex(Data([1, UInt8(signed.recoveryId + 27)]) + signed.signature)
        default:
            continue  // Additional digest combinations are probed by OntCryptoExtra.
        }
        records.append(record)
    }
    #expect(records.count == 5)
    let expected = try decodeHex(fixture.scrypt.derivedKeyHex)
    let derived = try Scrypt(
        password: Array(fixture.scrypt.password.utf8), salt: Array(decodeHex(fixture.scrypt.saltHex)),
        dkLen: fixture.scrypt.length, N: fixture.scrypt.n, r: fixture.scrypt.r, p: fixture.scrypt.p
    ).calculate()
    #expect(Data(derived) == expected)
    if let output = ProcessInfo.processInfo.environment["ONT_SWIFT_SIGNATURES"] {
        try JSONEncoder().encode(records).write(to: URL(fileURLWithPath: output), options: .atomic)
    }
}

struct CompatibilityFixture: Decodable {
    let crypto: [CryptoVector]
    let scrypt: ScryptVector
    let hd: [HDVector]

    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "compatibility", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

struct CryptoVector: Codable {
    let name: String
    let scheme: Int
    let curve: String
    let privateKeyHex: String
    let publicKeyHex: String
    let rawPublicKeyHex: String
    let messageHex: String
    var signatureHex: String
}

struct ScryptVector: Decodable {
    let password: String
    let saltHex: String
    let n: Int
    let r: Int
    let p: Int
    let length: Int
    let derivedKeyHex: String
}

func decodeHex(_ value: String) throws -> Data {
    guard value.utf8.count.isMultiple(of: 2) else { throw ProbeError.invalidHex }
    let bytes = Array(value.utf8)
    func nibble(_ byte: UInt8) throws -> UInt8 {
        switch byte {
        case 48...57: byte - 48
        case 65...70: byte - 55
        case 97...102: byte - 87
        default: throw ProbeError.invalidHex
        }
    }
    return try Data(stride(from: 0, to: bytes.count, by: 2).map { try nibble(bytes[$0]) << 4 | nibble(bytes[$0 + 1]) })
}

func encodeHex(_ value: Data) -> String {
    value.map { String(format: "%02x", $0) }.joined()
}

enum ProbeError: Error {
    case invalidHex
}

struct HDVector: Decodable {
    let mnemonic: String
    let passphrase: String
    let index: UInt32
    let privateKeyHex: String
    let publicKeyHex: String
}

@Test func p256HDDerivationMatchesGoFork() throws {
    let fixture = try CompatibilityFixture.load()
    let order = try #require(BigUInt("ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551", radix: 16))
    for vector in fixture.hd {
        let seed = try PKCS5.PBKDF2(
            password: Array(vector.mnemonic.utf8), salt: Array(("mnemonic" + vector.passphrase).utf8), iterations: 2048,
            keyLength: 64, variant: .sha2(.sha512)
        ).calculate()
        var digest = Data(
            CryptoKit.HMAC<CryptoKit.SHA512>.authenticationCode(
                for: Data(seed), using: SymmetricKey(data: Data("Nist256p1 seed".utf8))))
        var scalar = Data(digest.prefix(32))
        var chainCode = Data(digest.suffix(32))
        for index: UInt32 in [0x8000_002c, 0x8000_0400, 0x8000_0000, 0, vector.index] {
            let key = try P256.Signing.PrivateKey(rawRepresentation: scalar)
            var input = index >= 0x8000_0000 ? Data([0]) + scalar : key.publicKey.compressedRepresentation
            input.append(contentsOf: [
                UInt8(truncatingIfNeeded: index >> 24), UInt8(truncatingIfNeeded: index >> 16),
                UInt8(truncatingIfNeeded: index >> 8), UInt8(truncatingIfNeeded: index),
            ])
            digest = Data(
                CryptoKit.HMAC<CryptoKit.SHA512>.authenticationCode(for: input, using: SymmetricKey(data: chainCode)))
            let child = (BigUInt(digest.prefix(32)) + BigUInt(scalar)) % order
            let encoded = child.serialize()
            scalar = Data(repeating: 0, count: 32 - encoded.count) + encoded
            chainCode = Data(digest.suffix(32))
        }
        #expect(encodeHex(scalar) == vector.privateKeyHex)
        #expect(
            encodeHex(try P256.Signing.PrivateKey(rawRepresentation: scalar).publicKey.compressedRepresentation)
                == vector.publicKeyHex)
    }
}

@Test func cryptoKitVerifiesExistingOntSwiftSignature() throws {
    // Source: OntSwiftTests.swift:signature(), supplied by the user as a reference.
    let privateKey = try decodeHex("5bdf1bad98fc167ed1e09cb5b13fa5bd104da1e7797719d1482af552bea55248")
    let message = try decodeHex(
        "9ff6f4ca1b4c95896e2c561bfbe6551cb1c12096c856786c5e784bd979aa0947818aeed48ea2f816553b83cb6e478d0afa79cabc2bad4f7ce5e50b5cf0de93c601"
    )
    let rawSignature = try decodeHex(
        "f1a204d92b5b508776fabefb57b35392de11c1949bccc9b85bbf9c47414f04cf71230870952321af7a3438a2584137307f3dbdd86f154d258dc854b78c97e21e"
    )
    let key = try P256.Signing.PrivateKey(rawRepresentation: privateKey)
    #expect(
        key.publicKey.isValidSignature(try P256.Signing.ECDSASignature(rawRepresentation: rawSignature), for: message))
}
