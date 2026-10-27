import Foundation
import OntClient
import OntCore
import OntCrypto

/// Decodes transaction payloads and keys, rejects duplicates and checks the
/// transaction Merkle root. This does not authenticate consensus or StateRoot.
public struct Layer2Block: Sendable, Equatable {
    public let header: Layer2Header
    public let transactions: [TransactionDocument]

    public init(header: Layer2Header, transactions: [TransactionDocument], limits: DecodingLimits? = nil) throws {
        let limits = try limits ?? DecodingLimits()
        guard transactions.count <= UInt32.max, transactions.count <= limits.maximumCollectionCount else {
            throw EncodingError.limitExceeded
        }
        var remaining = limits.maximumInputBytes
        let headerBytes = header.serialized
        guard headerBytes.count <= remaining else { throw EncodingError.limitExceeded }
        remaining -= headerBytes.count
        guard remaining >= 4 else { throw EncodingError.limitExceeded }
        remaining -= 4
        var hashes: Set<Hash256> = []
        for transaction in transactions {
            guard transaction.serialized.count <= remaining else { throw EncodingError.limitExceeded }
            remaining -= transaction.serialized.count
            guard hashes.insert(transaction.hash).inserted else {
                throw BlockDecodingError.duplicateTransaction(transaction.hash)
            }
        }
        guard MerkleTree.root(of: transactions.map(\.hash)) == header.transactionsRoot else {
            throw BlockDecodingError.mismatchedTransactionsRoot
        }
        self.header = header
        self.transactions = transactions
    }

    public init(serialized: Data, context: CryptoContext = CryptoContext(), limits: DecodingLimits? = nil) throws {
        var reader = try BinaryReader(data: serialized, limits: limits)
        let header = try Layer2Header(reader: &reader, context: context)
        let count = try reader.readInteger(UInt32.self)
        guard count <= reader.limits.maximumCollectionCount else { throw EncodingError.limitExceeded }
        guard count <= reader.remainingCount / 3 else { throw EncodingError.unexpectedEnd }
        var transactions: [TransactionDocument] = []
        for _ in 0..<count {
            let raw = try RawTransaction(reader: &reader)
            transactions.append(
                try TransactionDocument(serialized: raw.serialized, context: context, limits: reader.limits))
        }
        try reader.requireEnd()
        try self.init(header: header, transactions: transactions, limits: reader.limits)
    }

    public static func decodeRPCResult(
        _ json: Data, context: CryptoContext = CryptoContext(), limits: DecodingLimits? = nil
    ) throws -> Self {
        let limits = try limits ?? DecodingLimits()
        guard limits.maximumInputBytes <= (Int.max - 1024) / 2 else { throw EncodingError.limitExceeded }
        let maximumHexBytes = limits.maximumInputBytes * 2
        let jsonLimits = try JSONLimits(
            maximumBytes: maximumHexBytes + 1024, maximumDepth: 1, maximumValues: 1,
            maximumStringBytes: maximumHexBytes)
        let value = try JSONValue(json: json, limits: jsonLimits)
        guard let hex = value.stringValue else { throw JSONValueError.unexpectedType }
        return try Self(
            serialized: Hex.decode(hex, maximumBytes: limits.maximumInputBytes), context: context, limits: limits)
    }

    public var serialized: Data {
        var writer = BinaryWriter()
        writer.writeBytes(header.serialized)
        writer.writeInteger(UInt32(transactions.count))
        for transaction in transactions { writer.writeBytes(transaction.serialized) }
        return writer.data
    }
}
