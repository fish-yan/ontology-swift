import CryptoProbeSupport
import Foundation
import Testing

@Test func openSSLVerifiesGoAndSignsForGo() throws {
    let url = try #require(
        Bundle.module.url(forResource: "compatibility", withExtension: "json", subdirectory: "Fixtures"))
    let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    let digests = [0: "SHA224", 4: "SHA3-224", 5: "SHA3-256", 6: "SHA3-384", 7: "SHA3-512", 8: "RIPEMD160", 9: "SM3"]
    let groups = [
        "P-224": "secp224r1", "P-256": "prime256v1", "P-384": "secp384r1", "P-521": "secp521r1", "sm2p256v1": "SM2",
    ]
    var records: [Vector] = []
    for vector in fixture.crypto {
        guard let digest = digests[vector.scheme] else { continue }
        let group = try #require(groups[vector.curve])
        let key = try bytes(vector.privateKeyHex)
        let publicKey = try bytes(vector.rawPublicKeyHex)
        let message = try bytes(vector.messageHex)
        let wire = try bytes(vector.signatureHex)
        // Go's default SM2 identity is encoded as an empty terminated ID.
        let signature = Array(wire.dropFirst(vector.scheme == 9 ? 2 : 1))
        #expect(
            ont_probe_verify(
                group, digest, publicKey, publicKey.count, message, message.count, signature, signature.count) == 1,
            "Go signature: \(vector.name)")
        var changed = message
        changed[0] ^= 1
        #expect(
            ont_probe_verify(
                group, digest, publicKey, publicKey.count, changed, changed.count, signature, signature.count) == 0)
        var output = [UInt8](repeating: 0, count: key.count * 2)
        let outputLength = output.count
        let result = ont_probe_sign(
            group, digest, key, key.count, publicKey, publicKey.count, message, message.count, &output, outputLength)
        try #require(result == 1, "OpenSSL sign: \(vector.name)")
        var record = vector
        record.signatureHex = ((vector.scheme == 9 ? [UInt8(9), 0] : [UInt8(vector.scheme)]) + output).map {
            String(format: "%02x", $0)
        }.joined()
        records.append(record)
    }
    #expect(records.count == 7)
    if let output = ProcessInfo.processInfo.environment["ONT_EXTRA_SIGNATURES"] {
        try JSONEncoder().encode(records).write(to: URL(fileURLWithPath: output), options: .atomic)
    }
}

private struct Fixture: Decodable {
    let crypto: [Vector]
}

private struct Vector: Codable {
    let name: String
    let scheme: Int
    let curve: String
    let privateKeyHex: String
    let publicKeyHex: String
    let rawPublicKeyHex: String
    let messageHex: String
    var signatureHex: String
}

private func bytes(_ string: String) throws -> [UInt8] {
    let source = Array(string.utf8)
    guard source.count.isMultiple(of: 2) else { throw HexError.invalid }
    func nibble(_ byte: UInt8) throws -> UInt8 {
        switch byte {
        case 48...57: byte - 48
        case 97...102: byte - 87
        default: throw HexError.invalid
        }
    }
    return try stride(from: 0, to: source.count, by: 2).map { try nibble(source[$0]) << 4 | nibble(source[$0 + 1]) }
}

private enum HexError: Error {
    case invalid
}
