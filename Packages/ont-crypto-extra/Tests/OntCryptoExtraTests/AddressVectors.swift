import Foundation
import OntCore
import OntCrypto
import Testing

// Shared test-only fixture adapter. The extension carries an identical copy;
// verify-addresses.sh compares both source and data before running either suite.
struct AddressVectors: Codable {
    struct Key: Codable {
        let id: String
        let native: Bool
        let serializedPublicHex: String
        var uncompressedHex: String
        var scriptHex: String
        var wireHex: String
        var base58: String
    }
    struct Multisignature: Codable {
        let id: String
        let group: String
        let keyIDs: [String]
        var sortedPublicHex: [String]
        let threshold: Int
        var scriptHex: String
        var wireHex: String
        var base58: String
        var bookkeepersWireHex: String
    }
    struct Digest: Codable {
        let inputHex: String
        let `repeat`: Int
        var digestHex: String
    }
    struct Sort: Codable {
        let source: String
        let input: [String]
        var sorted: [String]
    }
    struct VMCode: Codable {
        let inputHex: String
        var wireHex: String
        var base58: String
    }
    let goSDKRevision: String
    let source: String
    var keys: [Key]
    var multisignatures: [Multisignature]
    var digests: [Digest]
    var sorts: [Sort]
    var vmCodes: [VMCode]

    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "addresses", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    mutating func verify(context: CryptoContext, includeExtensions: Bool) throws {
        var imported: [String: PublicKey] = [:]
        for index in keys.indices {
            let vector = keys[index]
            if !includeExtensions && !vector.native { continue }
            let key = try PublicKey(serialized: Hex.decode(vector.serializedPublicHex), context: context)
            imported[vector.id] = key
            let uncompressed = try key.uncompressedRepresentation()
            let script = VerificationScript(publicKey: key)
            let address = try key.address()
            #expect(Hex.encode(uncompressed) == vector.uncompressedHex, "point \(vector.id)")
            #expect(Hex.encode(script.bytes) == vector.scriptHex, "script \(vector.id)")
            #expect(Hex.encode(address.wireBytes) == vector.wireHex, "address \(vector.id)")
            #expect(address.base58 == vector.base58)
            #expect(try Address(bookkeepers: [key]) == address)
            #expect(
                try PublicKey(rawRepresentation: uncompressed, descriptor: key.descriptor, context: context) == key)
            keys[index].uncompressedHex = Hex.encode(uncompressed)
            keys[index].scriptHex = Hex.encode(script.bytes)
            keys[index].wireHex = Hex.encode(address.wireBytes)
            keys[index].base58 = address.base58
        }
        for index in multisignatures.indices {
            let vector = multisignatures[index]
            if !includeExtensions && vector.group != "native" { continue }
            let publicKeys = try vector.keyIDs.map { try #require(imported[$0]) }
            let sorted = try PublicKey.sorted(publicKeys).map { Hex.encode($0.serialized) }
            let script = try VerificationScript(publicKeys: publicKeys, threshold: vector.threshold)
            let bookkeepers = try Address(bookkeepers: publicKeys)
            #expect(sorted == vector.sortedPublicHex, "order \(vector.id)")
            #expect(Hex.encode(script.bytes) == vector.scriptHex)
            #expect(Hex.encode(script.address.wireBytes) == vector.wireHex)
            #expect(script.address.base58 == vector.base58)
            #expect(Hex.encode(bookkeepers.wireBytes) == vector.bookkeepersWireHex)
            #expect(try Address(publicKeys: publicKeys, threshold: vector.threshold) == script.address)
            #expect(
                try VerificationScript(publicKeys: publicKeys.reversed(), threshold: vector.threshold) == script)
            multisignatures[index].sortedPublicHex = sorted
            multisignatures[index].scriptHex = Hex.encode(script.bytes)
            multisignatures[index].wireHex = Hex.encode(script.address.wireBytes)
            multisignatures[index].base58 = script.address.base58
            multisignatures[index].bookkeepersWireHex = Hex.encode(bookkeepers.wireBytes)
        }
        for index in digests.indices {
            let vector = digests[index]
            let input = try Hex.decode(vector.inputHex)
            #expect(vector.repeat >= 0 && vector.repeat <= 1_000_000)
            var message = Data()
            for _ in 0..<vector.repeat { message.append(input) }
            let digest = Hashing.ripemd160(message)
            #expect(Hex.encode(digest) == vector.digestHex)
            #expect(try context.digest(message, algorithm: .ripemd160) == digest)
            digests[index].digestHex = Hex.encode(digest)
        }
        if includeExtensions {
            for index in sorts.indices {
                let vector = sorts[index]
                let publicKeys = try vector.input.map { try PublicKey(serialized: Hex.decode($0), context: context) }
                let sorted = try PublicKey.sorted(publicKeys).map { Hex.encode($0.serialized) }
                #expect(sorted == vector.sorted, "original Go TestSort")
                sorts[index].sorted = sorted
            }
        }
        for index in vmCodes.indices {
            let vector = vmCodes[index]
            let address = try Address(contractCodeHex: vector.inputHex)
            #expect(Hex.encode(address.wireBytes) == vector.wireHex)
            #expect(address.base58 == vector.base58)
            #expect(Address(vmCode: try Hex.decode(vector.inputHex)) == address)
            vmCodes[index].wireHex = Hex.encode(address.wireBytes)
            vmCodes[index].base58 = address.base58
        }
    }
}
