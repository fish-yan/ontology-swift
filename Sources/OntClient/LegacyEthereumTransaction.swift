import BigInt
import Foundation
import OntCore
import OntCrypto

public enum EthereumTransactionError: Error, Sendable, Equatable {
    case invalidRLP
    case unsupportedTransactionType
    case invalidSignature
    case invalidDestination
    case invalidNonce
    case invalidGasPrice
    case invalidGasLimit
    case unexpectedChainID
}

/// The legacy EIP155/Homestead path accepted by the pinned Ontology core.
/// Validates encoding, sender recovery and Ontology field restrictions; it does
/// not check balance, intrinsic gas, execution, nonce availability or broadcast.
public struct LegacyEthereumTransaction: Sendable, Equatable {
    public let nonce: UInt32
    public let gasPriceInWei: UInt64
    public var gasPrice: UInt64 { gasPriceInWei / 1_000_000_000 }
    public let gasLimit: UInt64
    public let destination: Address?
    public let amount: BigUInt
    public let callData: Data
    public let chainID: BigUInt
    public let replayProtected: Bool
    public let signature: Signature
    public let sender: Address
    public let hash: Hash256
    /// Actual digest used for sender recovery (six fields for Homestead).
    public let signatureDigest: Hash256
    /// Go TransactionFromEIP155's hashUnsigned: nine fields, even for Homestead.
    public let ontologySigningHash: Hash256
    public let rlpEncoded: Data
    public let serialized: Data
    private let unsignedFields: [Data]

    public init(serialized: Data, expectedChainID: BigUInt? = nil, limits: DecodingLimits? = nil) throws {
        guard serialized.count <= 1024 * 1024 else { throw OntCore.EncodingError.limitExceeded }
        var reader = try BinaryReader(data: serialized, limits: limits)
        guard try reader.readByte() == 0 else {
            throw TransactionDecodingError.unsupportedVersion(serialized.first ?? 0)
        }
        let kind = try reader.readByte()
        guard kind == TransactionKind.eip155.rawValue else { throw TransactionDecodingError.unsupportedKind(kind) }
        let encoded = try reader.readVarBytes()
        try reader.requireEnd()
        try self.init(rlpEncoded: encoded, expectedChainID: expectedChainID)
    }

    public init(rlpEncoded: Data, expectedChainID: BigUInt? = nil) throws {
        guard rlpEncoded.count <= 1024 * 1024 else { throw OntCore.EncodingError.limitExceeded }
        let fields = try LegacyRLP.decode(rlpEncoded)
        guard fields.count == 9 else { throw EthereumTransactionError.invalidRLP }
        let values = try [0, 1, 2, 4, 6, 7, 8].map { try LegacyRLP.integer(fields[$0]) }
        guard let nonce = UInt32(exactly: values[0]) else { throw EthereumTransactionError.invalidNonce }
        guard let price = UInt64(exactly: values[1]), price % 1_000_000_000 == 0 else {
            throw EthereumTransactionError.invalidGasPrice
        }
        guard let gas = UInt64(exactly: values[2]) else { throw EthereumTransactionError.invalidGasLimit }
        guard fields[3].isEmpty || fields[3].count == 20 else { throw EthereumTransactionError.invalidDestination }
        let v = values[4]
        let protected = v != 27 && v != 28
        guard !protected || v >= 35 else { throw EthereumTransactionError.invalidSignature }
        let chainID = protected ? (v - 35) / 2 : BigUInt(0)
        if let expectedChainID, chainID != expectedChainID { throw EthereumTransactionError.unexpectedChainID }
        let recovery = protected ? (v - 35) % 2 : v - 27
        guard fields[7].count <= 32, fields[8].count <= 32 else { throw EthereumTransactionError.invalidSignature }
        let compact =
            Data(repeating: 0, count: 32 - fields[7].count) + fields[7]
            + Data(repeating: 0, count: 32 - fields[8].count) + fields[8] + Data([UInt8(recovery)])
        let signature = try Signature(scheme: .keccak256ECDSA, payload: compact)
        let unsigned = Array(fields.prefix(6))
        let protectedHash = Hashing.keccak256(LegacyRLP.encode(unsigned + [chainID.serialize(), Data(), Data()]))
        let recoveryHash = protected ? protectedHash : Hashing.keccak256(LegacyRLP.encode(unsigned))
        let sender = try signature.recoverEthereumPublicKey(digest: recoveryHash.wireBytes).address()
        var writer = BinaryWriter()
        writer.writeByte(0)
        writer.writeByte(TransactionKind.eip155.rawValue)
        writer.writeVarBytes(rlpEncoded)
        guard writer.data.count <= 1024 * 1024 else { throw OntCore.EncodingError.limitExceeded }
        self.nonce = nonce
        gasPriceInWei = price
        gasLimit = gas
        destination = try fields[3].isEmpty ? nil : Address(wireBytes: fields[3])
        amount = values[3]
        callData = fields[5]
        self.chainID = chainID
        replayProtected = protected
        self.signature = signature
        self.sender = sender
        hash = Hashing.keccak256(rlpEncoded)
        signatureDigest = recoveryHash
        ontologySigningHash = protectedHash
        self.rlpEncoded = rlpEncoded
        serialized = writer.data
        unsignedFields = unsigned
    }

    /// Matches Go SigHashForChain, including chain 0's nine-field EIP preimage.
    public func signingHash(chainID: UInt32) -> Hash256 {
        Hashing.keccak256(LegacyRLP.encode(unsignedFields + [BigUInt(chainID).serialize(), Data(), Data()]))
    }
}

/// Only one flat legacy list is supported. Nested RLP, typed Ethereum envelopes
/// and a general EVM ABI are intentionally outside this transaction codec.
private enum LegacyRLP {
    static func integer(_ data: Data) throws -> BigUInt {
        guard data.first != 0 else { throw EthereumTransactionError.invalidRLP }
        return BigUInt(data)
    }

    static func decode(_ data: Data) throws -> [Data] {
        var cursor = try Cursor(data)
        guard let first = data.first, first >= 0xc0 else { throw EthereumTransactionError.unsupportedTransactionType }
        let prefix = try cursor.reader.readByte()
        let length = try cursor.length(prefix: prefix, shortBase: 0xc0, longBase: 0xf7)
        let body = try cursor.reader.readBytes(count: length)
        try cursor.reader.requireEnd()
        var fields = try Cursor(body)
        var values: [Data] = []
        while !fields.reader.isAtEnd {
            guard values.count < 9 else { throw EthereumTransactionError.invalidRLP }
            let prefix = try fields.reader.readByte()
            if prefix < 0x80 {
                values.append(Data([prefix]))
                continue
            }
            guard prefix < 0xc0 else { throw EthereumTransactionError.invalidRLP }
            let length = try fields.length(prefix: prefix, shortBase: 0x80, longBase: 0xb7)
            let value = try fields.reader.readBytes(count: length)
            guard length != 1 || (value.first ?? 0) >= 0x80 else { throw EthereumTransactionError.invalidRLP }
            values.append(value)
        }
        return values
    }

    static func encode(_ fields: [Data]) -> Data {
        let body = fields.reduce(into: Data()) { output, field in
            if field.count == 1, let first = field.first, first < 0x80 {
                output.append(field)
            } else {
                output.append(prefix(field.count, shortBase: 0x80, longBase: 0xb7))
                output.append(field)
            }
        }
        return prefix(body.count, shortBase: 0xc0, longBase: 0xf7) + body
    }

    private static func prefix(_ length: Int, shortBase: UInt8, longBase: UInt8) -> Data {
        if length < 56 { return Data([shortBase + UInt8(length)]) }
        let bytes = BigUInt(length).serialize()
        return Data([longBase + UInt8(bytes.count)]) + bytes
    }

    private struct Cursor {
        var reader: BinaryReader
        init(_ data: Data) throws { reader = try BinaryReader(data: data) }
        mutating func length(prefix: UInt8, shortBase: UInt8, longBase: UInt8) throws -> Int {
            if prefix <= longBase { return Int(prefix - shortBase) }
            let size = Int(prefix - longBase)
            guard size <= 8 else { throw EthereumTransactionError.invalidRLP }
            let bytes = try reader.readBytes(count: size)
            guard bytes.first != 0 else { throw EthereumTransactionError.invalidRLP }
            let number = BigUInt(bytes)
            guard number >= 56, number <= BigUInt(reader.remainingCount), let length = Int(exactly: number) else {
                throw EthereumTransactionError.invalidRLP
            }
            return length
        }
    }
}
