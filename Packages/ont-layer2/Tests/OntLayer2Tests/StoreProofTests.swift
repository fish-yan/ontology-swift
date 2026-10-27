import Foundation
import OntCore
import OntLayer2
import Testing

private struct ProofVectors: Decodable {
    let goSDKRevision: String
    let iavlVersion: String
    let records: [Record]
    struct Record: Decodable {
        let id: String
        let proof: String
        let root: String
        let key: String
        let value: String
        let swiftAccepted: Bool
        let canonical: Bool
    }
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "layer2-proof", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

@Test func layer2ProofWireAndMembershipMatchPinnedGoIAVLAcrossMultiLeafPaths() throws {
    let fixtures = try ProofVectors.load()
    #expect(fixtures.goSDKRevision == "7be3a87f67896f1f18a0c404107896d244d00f4a")
    #expect(fixtures.iavlVersion == "v0.14.0")
    #expect(fixtures.records.count == 335)
    var output: [JSONValue] = []
    for record in fixtures.records {
        let bytes = try Hex.decode(record.proof)
        var encoded = ""
        var accepted = false
        if let proof = try? Layer2StoreProof(serialized: bytes) {
            encoded = try Hex.encode(proof.serialized())
            #expect(encoded == record.proof)
            #expect(record.canonical)
            do {
                try proof.verify(
                    key: Hex.decode(record.key), value: Hex.decode(record.value),
                    trustedStateRoot: Hex.decode(record.root))
                accepted = true
            } catch {}
        }
        #expect(accepted == record.swiftAccepted, "record \(record.id)")
        output.append(.object(["id": .string(record.id), "accepted": .boolean(accepted), "encoded": .string(encoded)]))
    }
    if let file = ProcessInfo.processInfo.environment["ONT_LAYER2_PROOF_RECORDS"] {
        try JSONValue.array(output).encoded().write(to: URL(fileURLWithPath: file))
    }
}

@Test func layer2ProofRejectsTruncationOversizedCountsAndNonCanonicalLengths() throws {
    let record = try #require(ProofVectors.load().records.first)
    let original = try Hex.decode(record.proof)
    for count in 0..<original.count {
        #expect(throws: (any Error).self) { try Layer2StoreProof(serialized: Data(original.prefix(count))) }
    }
    #expect(throws: EncodingError.trailingBytes) { try Layer2StoreProof(serialized: original + Data([0])) }
    for bytes in [Data([255, 255, 255, 255]), Data([0, 0, 0, 0, 255, 255, 255, 255])] {
        #expect(throws: EncodingError.limitExceeded) { try Layer2StoreProof(serialized: bytes) }
    }
    var nonCanonical = original
    // Singleton has three uint32 counts, then leaf key VarBytes.
    nonCanonical.replaceSubrange(12..<13, with: [253, 7, 0])
    #expect(throws: EncodingError.nonCanonicalEncoding) { try Layer2StoreProof(serialized: nonCanonical) }
    let low = try DecodingLimits(maximumInputBytes: original.count - 1)
    #expect(throws: EncodingError.limitExceeded) { try Layer2StoreProof(serialized: original, limits: low) }
    let proof = try Layer2StoreProof(serialized: original)
    #expect(throws: EncodingError.limitExceeded) { try proof.serialized(limits: low) }
    let noItems = try DecodingLimits(maximumCollectionCount: 0)
    #expect(throws: EncodingError.limitExceeded) { try proof.serialized(limits: noItems) }
}

@Test func layer2ProofRequiresExplicitRootOnEveryCallAndRejectsMalformedStructure() throws {
    let record = try #require(ProofVectors.load().records.first)
    let proof = try Layer2StoreProof(serialized: Hex.decode(record.proof))
    let key = try Hex.decode(record.key)
    let value = try Hex.decode(record.value)
    let root = try Hex.decode(record.root)
    try proof.verify(key: key, value: value, trustedStateRoot: root)
    #expect(throws: Layer2ProofError.rootMismatch) {
        try proof.verify(key: key, value: value, trustedStateRoot: Data(repeating: 0, count: 32))
    }
    #expect(throws: Layer2ProofError.rootMismatch) {
        try proof.verify(key: key, value: value, trustedStateRoot: Data())
    }
    #expect(throws: Layer2ProofError.valueMismatch) {
        try proof.verify(key: key, value: value + Data([0]), trustedStateRoot: root)
    }
    let empty = Layer2StoreProof(leftPath: [], innerNodes: [], leaves: [])
    #expect(throws: Layer2ProofError.invalidStructure) {
        try empty.verify(key: key, value: value, trustedStateRoot: root)
    }
    let sibling = IAVLInnerNode(height: 1, size: 2, version: 1, left: root, right: root)
    let bad = Layer2StoreProof(leftPath: [sibling], innerNodes: [], leaves: proof.leaves)
    #expect(throws: Layer2ProofError.invalidStructure) {
        try bad.verify(key: key, value: value, trustedStateRoot: root)
    }
    let unsorted = Layer2StoreProof(leftPath: [], innerNodes: [[]], leaves: proof.leaves + proof.leaves)
    #expect(throws: Layer2ProofError.invalidStructure) {
        try unsorted.verify(key: key, value: value, trustedStateRoot: root)
    }
    // Signed node metadata must serialize without integer overflow even for
    // malformed inputs; trust-root comparison remains mandatory.
    let extremes = IAVLInnerNode(height: .min, size: .min, version: .max, right: root)
    let extreme = Layer2StoreProof(leftPath: [extremes], innerNodes: [], leaves: proof.leaves)
    #expect(try Layer2StoreProof(serialized: extreme.serialized()) == extreme)
    #expect(throws: Layer2ProofError.rootMismatch) {
        try extreme.verify(key: key, value: value, trustedStateRoot: root)
    }
}
