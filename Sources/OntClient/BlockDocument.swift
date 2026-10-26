import BigInt
import Foundation
import OntCore
import OntCrypto

/// Go GetBlock-compatible decoding with typed keys, transaction layouts and
/// Ethereum sender validation. Does not authenticate consensus signatures.
public struct BlockDocument: Sendable, Equatable {
    public let raw: RawBlock
    public let bookkeepers: [PublicKey]
    public let transactions: [TransactionDocument]
    public var header: RawBlockHeader { raw.header }
    public var hash: Hash256 { raw.hash }
    public var serialized: Data { raw.serialized }

    public init(
        serialized: Data, context: CryptoContext = CryptoContext(), expectedEthereumChainID: BigUInt? = nil,
        limits: DecodingLimits? = nil
    ) throws {
        raw = try RawBlock(serialized: serialized, limits: limits)
        bookkeepers = try raw.header.encodedBookkeepers.map { try PublicKey(serialized: $0, context: context) }
        transactions = try raw.transactions.map {
            try TransactionDocument(
                serialized: $0.serialized, context: context, expectedEthereumChainID: expectedEthereumChainID,
                limits: limits)
        }
    }

    public static func decodeRPCResult(
        _ json: Data, context: CryptoContext = CryptoContext(), expectedEthereumChainID: BigUInt? = nil,
        limits: DecodingLimits? = nil
    ) throws -> Self {
        let value = try JSONValue(json: json)
        guard let hex = value.stringValue else { throw JSONValueError.unexpectedType }
        let maximum = try limits?.maximumInputBytes ?? DecodingLimits().maximumInputBytes
        return try Self(
            serialized: Hex.decode(hex, maximumBytes: maximum), context: context,
            expectedEthereumChainID: expectedEthereumChainID, limits: limits)
    }
}
