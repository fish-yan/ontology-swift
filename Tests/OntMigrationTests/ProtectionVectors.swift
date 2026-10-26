import Foundation
import OntCore
import Testing

@testable import OntCrypto

// Shared test-only adapter. Gate compares the extension's copy and fixture.
struct ProtectionVectors: Codable {
    struct Record: Codable {
        let id: String
        let native: Bool
        let source: String
        let privateHex: String
        let passwordHex: String
        let parameters: ScryptParameters
        var protectedJSON: String
    }
    let goSDKRevision: String
    var records: [Record]

    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "protection", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    mutating func verify(context: CryptoContext, includeExtensions: Bool) throws {
        for index in records.indices {
            let vector = records[index]
            if !includeExtensions && !vector.native { continue }
            let protected = try ProtectedKey(json: Data(vector.protectedJSON.utf8))
            let password = try Hex.decode(vector.passwordHex)
            let key = try protected.decrypt(password: password, parameters: vector.parameters, context: context)
            #expect(Hex.encode(key.exportSerialized()) == vector.privateHex, "decrypt \(vector.id)")
            #expect(try ProtectedKey(json: protected.encoded()) == protected)
            if protected.encryptionAlgorithm == "aes-256-gcm" {
                let encrypted = try ProtectedKey.encrypt(
                    key, password: password, address: protected.address,
                    parameters: vector.parameters, salt: protected.salt)
                #expect(encrypted.jsonValue == protected.jsonValue, "ciphertext \(vector.id)")
                records[index].protectedJSON = String(decoding: try encrypted.encoded(), as: UTF8.self)
            } else {
                // Decryption reconstructs the exact private key; legacy encryption is not exposed.
                records[index].protectedJSON = String(decoding: try protected.encoded(), as: UTF8.self)
            }
        }
    }
}
