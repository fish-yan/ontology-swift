import BigInt
import Foundation
import OntCore
import Testing

@Test func addressesMatchPinnedGo() throws {
    let fixture = try CoreFixture.load()
    for vector in fixture.addresses {
        let address = try Address(wireBytes: Hex.decode(vector.wireHex))
        #expect(address.hex == vector.displayHex)
        #expect(address.base58 == vector.base58)
        #expect(try Address(hex: vector.displayHex) == address)
        #expect(try Address(base58: vector.base58) == address)
        var writer = BinaryWriter()
        writer.writeAddress(address)
        #expect(Hex.encode(writer.data) == vector.wireHex)
        var reader = try BinaryReader(data: writer.data)
        #expect(try reader.readAddress() == address)
        try reader.requireEnd()
    }
    for vector in fixture.invalidAddresses {
        #expect(throws: (any Error).self) { try Address(base58: vector.base58) }
    }
    #expect(Address.ont.hex == "01" + String(repeating: "0", count: 38))
    #expect(Address.ong.hex == "02" + String(repeating: "0", count: 38))
    #expect(throws: EncodingError.self) { try Address(base58: "") }
    #expect(throws: EncodingError.self) { try Address(base58: String(repeating: "1", count: 2049)) }
    #expect(throws: EncodingError.invalidAddressVersion) {
        try Address(base58: Base58Check.encode(Data([0]) + Data(repeating: 0, count: 20)))
    }
    #expect(throws: EncodingError.self) { try Address(wireBytes: Data(repeating: 0, count: 19)) }
    #expect(throws: EncodingError.self) { try Address(hex: "0x" + String(repeating: "00", count: 20)) }
    // Generic Base58Check preserves leading zero bytes independently of address version.
    for payload in [Data(), Data([0]), Data([0, 0, 1]), Data([255, 254, 0])] {
        #expect(try Base58Check.decode(Base58Check.encode(payload)) == payload)
    }
    #expect(throws: EncodingError.invalidBase58) { try Base58Check.decode("0OIl") }
}

@Test func hashesMatchPinnedGo() throws {
    let fixture = try CoreFixture.load()
    for vector in fixture.hashes {
        let data = try Hex.decode(vector.inputHex)
        let hash = Hashing.doubleSHA256(data)
        #expect(Hex.encode(Hashing.sha256(data)) == vector.sha256Hex)
        #expect(Hex.encode(hash.wireBytes) == vector.doubleSHA256Hex)
        #expect(hash.hex == vector.hashDisplayHex)
        #expect(Hex.encode(Hashing.keccak256(data).wireBytes) == vector.keccakWireHex)
        #expect(try Hash256(hex: hash.hex) == hash)
    }
    #expect(Hash256.zero.wireBytes == Data(repeating: 0, count: 32))
    #expect(throws: EncodingError.self) { try Hash256(wireBytes: Data(repeating: 0, count: 33)) }
}

@Test func neoIntegersMatchOriginalAndBoundaryGoVectors() throws {
    let fixture = try CoreFixture.load()
    for vector in fixture.neoIntegers {
        let value = try #require(BigInt(vector.decimal))
        let encoded = try NeoInteger.encode(value)
        #expect(Hex.encode(encoded) == vector.neoHex)
        #expect(try NeoInteger.decode(encoded) == value)
    }
    for vector in fixture.neoDecodings {
        let value = try NeoInteger.decode(Hex.decode(vector.inputHex))
        #expect(String(value) == vector.decimal)
        #expect(Hex.encode(try NeoInteger.encode(value)) == vector.canonicalHex)
    }
    #expect(throws: EncodingError.limitExceeded) { try NeoInteger.encode(BigInt(128), maximumBytes: 1) }
    #expect(throws: EncodingError.limitExceeded) { try NeoInteger.decode(Data([0, 0]), maximumBytes: 1) }
    #expect(throws: EncodingError.limitExceeded) { try NeoInteger.encode(BigInt(1) << 32768) }
}

@Test func variableIntegersMatchPinnedGo() throws {
    let fixture = try CoreFixture.load()
    for vector in fixture.varUInts {
        let value = try #require(UInt64(vector.decimal))
        var writer = BinaryWriter()
        writer.writeVarUInt(value)
        #expect(Hex.encode(writer.data) == vector.wireHex)
        var reader = try BinaryReader(data: Hex.decode(vector.wireHex))
        #expect(try reader.readVarUInt() == value)
        try reader.requireEnd()
    }
    for vector in fixture.malformedVarUInts {
        var reader = try BinaryReader(data: Hex.decode(vector.wireHex))
        let expected: EncodingError = vector.eof ? .unexpectedEnd : .nonCanonicalEncoding
        #expect(throws: expected) { try reader.readVarUInt() }
        #expect(reader.offset == 0)
    }
}

@Test func binaryReaderRejectsTruncationLimitsAndInvalidValues() throws {
    let raw = try Hex.decode("fd000100")
    // The valid prefix declares 256 bytes, while only one byte follows it.
    var reader = try BinaryReader(data: raw)
    #expect(throws: EncodingError.unexpectedEnd) { try reader.readVarBytes() }
    #expect(reader.offset == 0)
    reader = try BinaryReader(data: Hex.decode("ffffffffffffffffff"))
    #expect(throws: EncodingError.limitExceeded) { try reader.readVarBytes() }
    #expect(reader.offset == 0)
    reader = try BinaryReader(data: Hex.decode("01ff"))
    #expect(throws: EncodingError.invalidUTF8) { try reader.readString() }
    #expect(reader.offset == 0)
    reader = try BinaryReader(data: Data([2]))
    #expect(throws: EncodingError.invalidBoolean) { try reader.readBoolean() }
    #expect(reader.offset == 0)
    #expect(throws: EncodingError.trailingBytes) { try reader.requireEnd() }
    #expect(throws: EncodingError.limitExceeded) { try reader.readBytes(count: -1) }
    #expect(throws: EncodingError.unexpectedEnd) { try reader.readBytes(count: Int.max) }
    #expect(throws: EncodingError.limitExceeded) {
        try BinaryReader(data: Data([0, 1]), limits: DecodingLimits(maximumInputBytes: 1))
    }
    reader = try BinaryReader(data: Data([2]), limits: DecodingLimits(maximumCollectionCount: 1))
    #expect(throws: EncodingError.limitExceeded) { try reader.readCount() }
    #expect(reader.offset == 0)
    reader = try BinaryReader(data: Data([2, 0, 0]), limits: DecodingLimits(maximumByteStringBytes: 1))
    #expect(throws: EncodingError.limitExceeded) { try reader.readVarBytes() }
    #expect(reader.offset == 0)
}

@Test func fixedIntegersAndStringsUseDefinedByteOrder() throws {
    var writer = BinaryWriter()
    writer.writeInteger(UInt16(0x1234))
    writer.writeInteger(UInt32(0x1234_5678), byteOrder: .bigEndian)
    writer.writeInteger(Int64.min)
    writer.writeInteger(Int16(-1234), byteOrder: .bigEndian)
    writer.writeBoolean(true)
    writer.writeBoolean(false)
    writer.writeString("本体\u{0}Ontology")
    #expect(Hex.encode(writer.data.prefix(6)) == "341212345678")
    var reader = try BinaryReader(data: writer.data)
    #expect(try reader.readInteger(UInt16.self) == 0x1234)
    #expect(try reader.readInteger(UInt32.self, byteOrder: .bigEndian) == 0x1234_5678)
    #expect(try reader.readInteger(Int64.self) == .min)
    #expect(try reader.readInteger(Int16.self, byteOrder: .bigEndian) == -1234)
    #expect(try reader.readBoolean())
    #expect(try !reader.readBoolean())
    #expect(try reader.readString() == "本体\u{0}Ontology")
    try reader.requireEnd()
    for count in 0..<8 {
        var truncated = try BinaryReader(data: Data(repeating: 0, count: count))
        #expect(throws: EncodingError.unexpectedEnd) { try truncated.readInteger(UInt64.self) }
        #expect(truncated.offset == 0)
    }
    #expect(try Hex.decode("fFaA") == Data([255, 170]))
    for invalid in ["f", "gg", "é", "  ", "0x"] {
        #expect(throws: EncodingError.invalidHex) { try Hex.decode(invalid) }
    }
}

@Test func merkleRootsMatchPinnedGo() throws {
    for vector in try CoreFixture.load().merkleRoots {
        let hashes = try vector.leafWireHex.map { try Hash256(wireBytes: Hex.decode($0)) }
        #expect(MerkleTree.root(of: hashes).hex == vector.rootHex)
    }
}

@Test func rawHeadersMatchPinnedGoAndPreserveWireData() throws {
    for vector in try CoreFixture.load().headers {
        let header = RawBlockHeader(
            version: vector.version,
            previousBlockHash: try Hash256(hex: vector.previousHashHex),
            transactionsRoot: try Hash256(hex: vector.transactionsRootHex),
            blockRoot: try Hash256(hex: vector.blockRootHex),
            timestamp: vector.timestamp, height: vector.height,
            consensusData: try #require(UInt64(vector.consensusData)),
            consensusPayload: try Hex.decode(vector.consensusPayloadHex),
            nextBookkeeper: try Address(hex: vector.nextBookkeeperHex),
            encodedBookkeepers: try vector.bookkeeperHex.map { try Hex.decode($0) },
            signatures: try vector.signatureHex.map { try Hex.decode($0) })
        #expect(Hex.encode(header.serialized) == vector.wireHex)
        #expect(Hex.encode(header.unsignedBytes) == vector.unsignedHex)
        #expect(header.hash.hex == vector.hashHex)
        #expect(try RawBlockHeader(serialized: header.serialized) == header)
        var reader = try BinaryReader(data: header.serialized + Data([42]))
        #expect(try RawBlockHeader(reader: &reader) == header)
        #expect(try reader.readByte() == 42)
        #expect(throws: EncodingError.trailingBytes) {
            try RawBlockHeader(serialized: header.serialized + Data([42]))
        }
    }
}

@Test func rawHeaderParsingRejectsTruncatedOrExcessiveInputs() throws {
    let simple = RawBlockHeader(height: 321).serialized
    for count in 0..<simple.count {
        var reader = try BinaryReader(data: Data(simple.prefix(count)))
        #expect(throws: EncodingError.unexpectedEnd) { try RawBlockHeader(reader: &reader) }
        #expect(reader.offset == 0)
    }
    let unsigned = RawBlockHeader(height: 321).unsignedBytes
    for suffix in ["fd000000", "ffffffffffffffffff", "020100"] {
        #expect(throws: EncodingError.self) {
            try RawBlockHeader(serialized: unsigned + Hex.decode(suffix))
        }
    }
    #expect(throws: EncodingError.limitExceeded) {
        try RawBlockHeader(
            serialized: RawBlockHeader(height: 1, consensusPayload: Data([1, 2])).serialized,
            limits: DecodingLimits(maximumByteStringBytes: 1))
    }
    let changedSignatures = RawBlockHeader(height: 321, signatures: [Data([255])])
    #expect(changedSignatures.hash == RawBlockHeader(height: 321).hash)
}

@Test func rawTransactionsFrameAllGoKindsAndComputeTheirHashes() throws {
    for vector in try CoreFixture.load().rawTransactions {
        let wire = try Hex.decode(vector.wireHex)
        let transaction = try RawTransaction(serialized: wire)
        #expect(transaction.kind.rawValue == vector.kind)
        #expect(transaction.hash.hex == vector.hashHex)
        #expect(transaction.serialized == wire)
        if vector.kind == TransactionKind.eip155.rawValue {
            #expect(transaction.unsignedBytes == nil)
        } else {
            #expect(transaction.unsignedBytes == (try Hex.decode(vector.unsignedHex)))
        }
        for count in 0..<wire.count {
            var reader = try BinaryReader(data: Data(wire.prefix(count)))
            #expect(throws: EncodingError.unexpectedEnd) { try RawTransaction(reader: &reader) }
            #expect(reader.offset == 0)
        }
        #expect(throws: EncodingError.trailingBytes) { try RawTransaction(serialized: wire + Data([0])) }
    }
}

@Test func rawTransactionParserPreservesExistingSignedGoTransfer() throws {
    struct Transfer: Decodable {
        let rawTransactionHex: String
        let hashHex: String
    }
    struct Fixture: Decodable { let transfer: Transfer }
    let url = try #require(
        Bundle.module.url(forResource: "compatibility", withExtension: "json", subdirectory: "Fixtures"))
    let transfer = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url)).transfer
    let bytes = try Hex.decode(transfer.rawTransactionHex)
    let transaction = try RawTransaction(serialized: bytes)
    #expect(transaction.serialized == bytes)
    #expect(transaction.hash.hex == transfer.hashHex)
}

@Test func rawTransactionsRejectInvalidEnvelopeFieldsAndLimits() throws {
    let vectors = try CoreFixture.load().rawTransactions
    let native = try Hex.decode(vectors[0].wireHex)
    var bad = native
    bad[0] = 1
    #expect(throws: TransactionDecodingError.unsupportedVersion(1)) { try RawTransaction(serialized: bad) }
    bad = native
    bad[1] = 255
    #expect(throws: TransactionDecodingError.unsupportedKind(255)) { try RawTransaction(serialized: bad) }
    bad = native
    bad[bad.count - 1] = 17
    #expect(throws: EncodingError.limitExceeded) { try RawTransaction(serialized: bad) }
    bad = native
    // Fixed Go envelope: header 42 bytes, InvokeCode 2 bytes, ExtraSigners count 1 byte.
    bad[45] = 1  // replaces extra signer {2} with payer {1}
    let payer = try Address(wireBytes: Data([1] + [UInt8](repeating: 0, count: 19)))
    #expect(throws: TransactionDecodingError.duplicateSigner(payer)) { try RawTransaction(serialized: bad) }
    bad = try Hex.decode(vectors[2].wireHex)
    bad[44] = 255  // DeployCode's VM flag, after the one-byte code
    #expect(throws: TransactionDecodingError.invalidDeployment) { try RawTransaction(serialized: bad) }
    #expect(throws: EncodingError.limitExceeded) {
        try RawTransaction(serialized: native, limits: DecodingLimits(maximumCollectionCount: 0))
    }
    #expect(throws: EncodingError.limitExceeded) {
        try RawTransaction(serialized: Data(repeating: 0, count: 1024 * 1024 + 1))
    }
}

@Test func rawBlocksMatchGoAndRejectDuplicateOrMismatchedRoots() throws {
    let fixture = try CoreFixture.load()
    for vector in fixture.rawBlocks {
        let wire = try Hex.decode(vector.wireHex)
        let block = try RawBlock(serialized: wire)
        #expect(block.serialized == wire)
        #expect(block.hash.hex == vector.hashHex)
        #expect(block.transactions.count == vector.transactionCount)
        #expect(block.header.transactionsRoot.hex == vector.transactionsRootHex)
        #expect(try RawBlock(header: block.header, transactions: block.transactions) == block)
        #expect(throws: EncodingError.trailingBytes) { try RawBlock(serialized: wire + Data([0])) }
    }
    for vector in fixture.invalidBlocks {
        let expected: BlockDecodingError
        if vector.reason == "duplicateTransaction" {
            expected = .duplicateTransaction(
                try RawTransaction(serialized: Hex.decode(fixture.rawTransactions[0].wireHex)).hash)
        } else {
            expected = .mismatchedTransactionsRoot
        }
        #expect(throws: expected) { try RawBlock(serialized: Hex.decode(vector.wireHex)) }
    }
    let full = try Hex.decode(#require(fixture.rawBlocks.last).wireHex)
    for count in 0..<full.count {
        #expect(throws: EncodingError.unexpectedEnd) { try RawBlock(serialized: Data(full.prefix(count))) }
    }
    #expect(throws: EncodingError.limitExceeded) {
        try RawBlock(serialized: full, limits: DecodingLimits(maximumCollectionCount: 1))
    }
}

private struct CoreFixture: Decodable {
    struct AddressVector: Decodable {
        let wireHex: String
        let displayHex: String
        let base58: String
    }
    struct InvalidAddress: Decodable { let base58: String }
    struct NeoVector: Decodable {
        let decimal: String
        let neoHex: String
    }
    struct NeoDecoding: Decodable {
        let inputHex: String
        let decimal: String
        let canonicalHex: String
    }
    struct VarUIntVector: Decodable {
        let decimal: String
        let wireHex: String
    }
    struct MalformedVarUInt: Decodable {
        let wireHex: String
        let irregular: Bool
        let eof: Bool
    }
    struct HashVector: Decodable {
        let inputHex: String
        let sha256Hex: String
        let doubleSHA256Hex: String
        let hashDisplayHex: String
        let keccakWireHex: String
    }
    struct MerkleVector: Decodable {
        let leafWireHex: [String]
        let rootHex: String
    }
    struct HeaderVector: Decodable {
        let wireHex: String
        let unsignedHex: String
        let hashHex: String
        let height: UInt32
        let version: UInt32
        let timestamp: UInt32
        let consensusData: String
        let previousHashHex: String
        let transactionsRootHex: String
        let blockRootHex: String
        let nextBookkeeperHex: String
        let consensusPayloadHex: String
        let bookkeeperHex: [String]
        let signatureHex: [String]
    }
    struct TransactionVector: Decodable {
        let wireHex: String
        let unsignedHex: String
        let hashHex: String
        let kind: UInt8
    }
    struct BlockVector: Decodable {
        let wireHex: String
        let hashHex: String
        let transactionCount: Int
        let transactionsRootHex: String
    }
    struct InvalidBlockVector: Decodable {
        let wireHex: String
        let reason: String
    }
    let addresses: [AddressVector]
    let invalidAddresses: [InvalidAddress]
    let neoIntegers: [NeoVector]
    let neoDecodings: [NeoDecoding]
    let varUInts: [VarUIntVector]
    let malformedVarUInts: [MalformedVarUInt]
    let hashes: [HashVector]
    let merkleRoots: [MerkleVector]
    let headers: [HeaderVector]
    let rawTransactions: [TransactionVector]
    let rawBlocks: [BlockVector]
    let invalidBlocks: [InvalidBlockVector]

    static func load() throws -> CoreFixture {
        let url = try #require(Bundle.module.url(forResource: "core", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(CoreFixture.self, from: Data(contentsOf: url))
    }
}
