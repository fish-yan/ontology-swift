import Foundation

public enum BlockDecodingError: Error, Equatable, Sendable {
    case duplicateTransaction(Hash256)
    case mismatchedTransactionsRoot
}

/// A block envelope with a checked transaction Merkle root. Consensus keys,
/// signature scripts and EIP155 payload semantics still require authentication.
public struct RawBlock: Sendable, Equatable {
    public let header: RawBlockHeader
    public let transactions: [RawTransaction]

    public init(header: RawBlockHeader, transactions: [RawTransaction]) throws {
        guard transactions.count <= UInt32.max else { throw EncodingError.limitExceeded }
        var hashes: Set<Hash256> = []
        for transaction in transactions {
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

    public init(serialized: Data, limits: DecodingLimits? = nil) throws {
        var reader = try BinaryReader(data: serialized, limits: limits)
        let header = try RawBlockHeader(reader: &reader)
        let count = try reader.readInteger(UInt32.self)
        guard count <= reader.limits.maximumCollectionCount else { throw EncodingError.limitExceeded }
        // Even the smallest EIP155 envelope consumes three bytes.
        guard count <= reader.remainingCount / 3 else { throw EncodingError.unexpectedEnd }
        var transactions: [RawTransaction] = []
        for _ in 0..<count { transactions.append(try RawTransaction(reader: &reader)) }
        try reader.requireEnd()
        try self.init(header: header, transactions: transactions)
    }

    public var hash: Hash256 { header.hash }

    public var serialized: Data {
        var writer = BinaryWriter()
        writer.writeBytes(header.serialized)
        writer.writeInteger(UInt32(transactions.count))
        for transaction in transactions { writer.writeBytes(transaction.serialized) }
        return writer.data
    }
}
