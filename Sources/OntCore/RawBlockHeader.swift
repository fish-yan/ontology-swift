import Foundation

/// A structurally decoded header, matching Go's RawHeader validation boundary.
/// Bookkeeper keys and signatures are preserved in their wire encodings. Parsing
/// does not authenticate consensus members or verify their signatures.
public struct RawBlockHeader: Sendable, Equatable {
    public let version: UInt32
    public let previousBlockHash: Hash256
    public let transactionsRoot: Hash256
    public let blockRoot: Hash256
    public let timestamp: UInt32
    public let height: UInt32
    public let consensusData: UInt64
    public let consensusPayload: Data
    public let nextBookkeeper: Address
    public let encodedBookkeepers: [Data]
    public let signatures: [Data]

    public init(
        version: UInt32 = 0,
        previousBlockHash: Hash256 = .zero,
        transactionsRoot: Hash256 = .zero,
        blockRoot: Hash256 = .zero,
        timestamp: UInt32 = 0,
        height: UInt32,
        consensusData: UInt64 = 0,
        consensusPayload: Data = Data(),
        nextBookkeeper: Address = .zero,
        encodedBookkeepers: [Data] = [],
        signatures: [Data] = []
    ) {
        self.version = version
        self.previousBlockHash = previousBlockHash
        self.transactionsRoot = transactionsRoot
        self.blockRoot = blockRoot
        self.timestamp = timestamp
        self.height = height
        self.consensusData = consensusData
        self.consensusPayload = consensusPayload
        self.nextBookkeeper = nextBookkeeper
        self.encodedBookkeepers = encodedBookkeepers
        self.signatures = signatures
    }

    public init(serialized: Data, limits: DecodingLimits? = nil) throws {
        var reader = try BinaryReader(data: serialized, limits: limits)
        try self.init(reader: &reader)
        try reader.requireEnd()
    }

    /// Consumes one header, leaving the transaction count and body unread.
    public init(reader: inout BinaryReader) throws {
        var cursor = reader
        let version = try cursor.readInteger(UInt32.self)
        let previousBlockHash = try cursor.readHash()
        let transactionsRoot = try cursor.readHash()
        let blockRoot = try cursor.readHash()
        let timestamp = try cursor.readInteger(UInt32.self)
        let height = try cursor.readInteger(UInt32.self)
        let consensusData = try cursor.readInteger(UInt64.self)
        let consensusPayload = try cursor.readVarBytes()
        let nextBookkeeper = try cursor.readAddress()
        let bookkeeperCount = try cursor.readCount()
        // Each VarBytes item occupies at least one byte. Check before reserving.
        guard bookkeeperCount <= cursor.remainingCount else { throw EncodingError.unexpectedEnd }
        var encodedBookkeepers: [Data] = []
        for _ in 0..<bookkeeperCount { encodedBookkeepers.append(try cursor.readVarBytes()) }
        let signatureCount = try cursor.readCount()
        guard signatureCount <= cursor.remainingCount else { throw EncodingError.unexpectedEnd }
        var signatures: [Data] = []
        for _ in 0..<signatureCount { signatures.append(try cursor.readVarBytes()) }
        self.init(
            version: version, previousBlockHash: previousBlockHash, transactionsRoot: transactionsRoot,
            blockRoot: blockRoot, timestamp: timestamp, height: height, consensusData: consensusData,
            consensusPayload: consensusPayload, nextBookkeeper: nextBookkeeper,
            encodedBookkeepers: encodedBookkeepers, signatures: signatures)
        reader = cursor
    }

    /// Only unsigned fields contribute to the block hash, just as in Go Header.Hash.
    public var hash: Hash256 { Hashing.doubleSHA256(unsignedBytes) }

    public var unsignedBytes: Data {
        var writer = BinaryWriter()
        writer.writeInteger(version)
        writer.writeHash(previousBlockHash)
        writer.writeHash(transactionsRoot)
        writer.writeHash(blockRoot)
        writer.writeInteger(timestamp)
        writer.writeInteger(height)
        writer.writeInteger(consensusData)
        writer.writeVarBytes(consensusPayload)
        writer.writeAddress(nextBookkeeper)
        return writer.data
    }

    public var serialized: Data {
        var writer = BinaryWriter()
        writer.writeBytes(unsignedBytes)
        writer.writeVarUInt(UInt64(encodedBookkeepers.count))
        for key in encodedBookkeepers { writer.writeVarBytes(key) }
        writer.writeVarUInt(UInt64(signatures.count))
        for signature in signatures { writer.writeVarBytes(signature) }
        return writer.data
    }
}
