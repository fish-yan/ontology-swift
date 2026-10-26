import Foundation

public enum TransactionKind: UInt8, Sendable {
    case deploy = 0xd0
    case invokeNeo = 0xd1
    case invokeWasm = 0xd2
    case eip155 = 0xd3
}

public enum TransactionDecodingError: Error, Equatable, Sendable {
    case unsupportedVersion(UInt8)
    case unsupportedKind(UInt8)
    case invalidDeployment
    case duplicateSigner(Address)
}

/// A transaction's wire envelope and hash, without script or signature validation.
/// EIP155 payloads are bounded opaque bytes; RLP, sender and chain ID validation
/// belong to the transaction layer. Successful parsing does not authorize use.
public struct RawTransaction: Sendable, Equatable {
    public let kind: TransactionKind
    public let serialized: Data
    public let hash: Hash256
    /// Ontology unsigned bytes, including ExtraSigners. EIP155 has a different signing preimage.
    public let unsignedBytes: Data?

    public init(serialized: Data, limits: DecodingLimits? = nil) throws {
        guard serialized.count <= 1024 * 1024 else { throw EncodingError.limitExceeded }
        var reader = try BinaryReader(data: serialized, limits: limits)
        try self.init(reader: &reader)
        try reader.requireEnd()
    }

    public init(reader: inout BinaryReader) throws {
        var cursor = reader
        let start = cursor.offset
        let version = try cursor.readByte()
        guard version == 0 else { throw TransactionDecodingError.unsupportedVersion(version) }
        let kindByte = try cursor.readByte()
        guard let kind = TransactionKind(rawValue: kindByte) else {
            throw TransactionDecodingError.unsupportedKind(kindByte)
        }
        let hash: Hash256
        let unsignedBytes: Data?
        if kind == .eip155 {
            let payload = try cursor.readVarBytes()
            hash = Hashing.keccak256(payload)
            unsignedBytes = nil
        } else {
            _ = try cursor.readInteger(UInt32.self)  // nonce
            _ = try cursor.readInteger(UInt64.self)  // gas price
            _ = try cursor.readInteger(UInt64.self)  // gas limit
            let payer = try cursor.readAddress()
            if kind == .deploy {
                try Self.readDeployment(from: &cursor)
            } else {
                _ = try cursor.readVarBytes()
            }
            let extraCount = try cursor.readVarUInt(maximum: UInt64(min(15, cursor.limits.maximumCollectionCount)))
            var signers: Set<Address> = [payer]
            for _ in 0..<extraCount {
                let signer = try cursor.readAddress()
                guard signers.insert(signer).inserted else {
                    throw TransactionDecodingError.duplicateSigner(signer)
                }
            }
            let unsigned = try cursor.consumedBytes(from: start)
            unsignedBytes = unsigned
            hash = Hashing.doubleSHA256(unsigned)
            let signatureCount = try cursor.readVarUInt(maximum: UInt64(min(16, cursor.limits.maximumCollectionCount)))
            for _ in 0..<signatureCount {
                _ = try cursor.readVarBytes()  // invocation script
                _ = try cursor.readVarBytes()  // verification script
            }
        }
        guard cursor.offset - start <= 1024 * 1024 else { throw EncodingError.limitExceeded }
        self.kind = kind
        self.hash = hash
        self.unsignedBytes = unsignedBytes
        serialized = try cursor.consumedBytes(from: start)
        reader = cursor
    }

    private static func readDeployment(from reader: inout BinaryReader) throws {
        let code = try reader.readVarBytes()
        let flags = try reader.readByte()
        guard [0, 1, 3].contains(flags), code.count <= (flags == 3 ? 512 * 1024 : 1024 * 1024) else {
            throw TransactionDecodingError.invalidDeployment
        }
        for _ in 0..<4 {
            guard try reader.readVarBytes().count <= 252 else { throw TransactionDecodingError.invalidDeployment }
        }
        guard try reader.readVarBytes().count <= 65536 else { throw TransactionDecodingError.invalidDeployment }
    }
}
