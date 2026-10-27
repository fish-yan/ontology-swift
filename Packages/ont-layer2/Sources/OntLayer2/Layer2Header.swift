import Foundation
import OntCore
import OntCrypto

/// Layer2 inserts StateRoot after BlockRoot. Keys are decoded, but parsing does
/// not authenticate bookkeepers, consensus signatures or the state root.
public struct Layer2Header: Sendable, Equatable {
    public let version: UInt32
    public let previousBlockHash: Hash256
    public let transactionsRoot: Hash256
    public let blockRoot: Hash256
    public let stateRoot: Hash256
    public let timestamp: UInt32
    public let height: UInt32
    public let consensusData: UInt64
    public let consensusPayload: Data
    public let nextBookkeeper: Address
    public let encodedBookkeepers: [Data]
    public let bookkeepers: [PublicKey]
    public let signatures: [Data]

    public init(
        version: UInt32 = 0, previousBlockHash: Hash256 = .zero, transactionsRoot: Hash256 = .zero,
        blockRoot: Hash256 = .zero, stateRoot: Hash256 = .zero, timestamp: UInt32 = 0, height: UInt32,
        consensusData: UInt64 = 0, consensusPayload: Data = Data(), nextBookkeeper: Address = .zero,
        encodedBookkeepers: [Data] = [], signatures: [Data] = [], context: CryptoContext = CryptoContext(),
        limits: DecodingLimits? = nil
    ) throws {
        let limits = try limits ?? DecodingLimits()
        guard encodedBookkeepers.count <= limits.maximumCollectionCount,
            signatures.count <= limits.maximumCollectionCount
        else { throw EncodingError.limitExceeded }
        var remaining = limits.maximumInputBytes
        func charge(_ count: Int) throws {
            guard count <= remaining else { throw EncodingError.limitExceeded }
            remaining -= count
        }
        func prefix(_ count: Int) -> Int { count < 253 ? 1 : count <= UInt16.max ? 3 : count <= UInt32.max ? 5 : 9 }
        try charge(168)
        try charge(prefix(encodedBookkeepers.count))
        try charge(prefix(signatures.count))
        for data in [consensusPayload] + encodedBookkeepers + signatures {
            guard data.count <= limits.maximumByteStringBytes else { throw EncodingError.limitExceeded }
            try charge(prefix(data.count))
            try charge(data.count)
        }
        bookkeepers = try encodedBookkeepers.map { try PublicKey(serialized: $0, context: context) }
        self.version = version
        self.previousBlockHash = previousBlockHash
        self.transactionsRoot = transactionsRoot
        self.blockRoot = blockRoot
        self.stateRoot = stateRoot
        self.timestamp = timestamp
        self.height = height
        self.consensusData = consensusData
        self.consensusPayload = consensusPayload
        self.nextBookkeeper = nextBookkeeper
        self.encodedBookkeepers = encodedBookkeepers
        self.signatures = signatures
    }

    public init(serialized: Data, context: CryptoContext = CryptoContext(), limits: DecodingLimits? = nil) throws {
        var reader = try BinaryReader(data: serialized, limits: limits)
        try self.init(reader: &reader, context: context)
        try reader.requireEnd()
    }

    /// Consumes one header atomically, leaving the block body unread.
    public init(reader: inout BinaryReader, context: CryptoContext = CryptoContext()) throws {
        var cursor = reader
        let version = try cursor.readInteger(UInt32.self)
        let previous = try cursor.readHash()
        let transactions = try cursor.readHash()
        let block = try cursor.readHash()
        let state = try cursor.readHash()
        let timestamp = try cursor.readInteger(UInt32.self)
        let height = try cursor.readInteger(UInt32.self)
        let consensus = try cursor.readInteger(UInt64.self)
        let payload = try cursor.readVarBytes()
        let next = try cursor.readAddress()
        let keyCount = try cursor.readCount()
        guard keyCount <= cursor.remainingCount else { throw EncodingError.unexpectedEnd }
        var keys: [Data] = []
        for _ in 0..<keyCount { keys.append(try cursor.readVarBytes()) }
        let signatureCount = try cursor.readCount()
        guard signatureCount <= cursor.remainingCount else { throw EncodingError.unexpectedEnd }
        var signatures: [Data] = []
        for _ in 0..<signatureCount { signatures.append(try cursor.readVarBytes()) }
        try self.init(
            version: version, previousBlockHash: previous, transactionsRoot: transactions, blockRoot: block,
            stateRoot: state, timestamp: timestamp, height: height, consensusData: consensus,
            consensusPayload: payload, nextBookkeeper: next, encodedBookkeepers: keys, signatures: signatures,
            context: context, limits: cursor.limits)
        reader = cursor
    }

    public var unsignedBytes: Data {
        var writer = BinaryWriter()
        writer.writeInteger(version)
        writer.writeHash(previousBlockHash)
        writer.writeHash(transactionsRoot)
        writer.writeHash(blockRoot)
        writer.writeHash(stateRoot)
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
