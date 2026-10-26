import BigInt
import Foundation
import OntCore
import OntCrypto

/// Parsed standard CHECKSIG/CHECKMULTISIG metadata, not a general VM executor.
/// Imported push encodings/order are preserved; the signer address follows Go's
/// normalized public-key encoding and sorted multi-key address construction.
public struct VerificationProgram: Sendable, Hashable {
    public let publicKeys: [PublicKey]
    public let threshold: Int
    public let address: Address
    public let serialized: Data

    public init(publicKey: PublicKey) throws {
        publicKeys = [publicKey]
        threshold = 1
        address = try publicKey.address()
        serialized = VerificationScript(publicKey: publicKey).bytes
    }

    public init(publicKeys: [PublicKey], threshold: Int) throws {
        let script = try VerificationScript(publicKeys: publicKeys, threshold: threshold)
        self.publicKeys = try PublicKey.sorted(publicKeys)
        self.threshold = threshold
        address = script.address
        serialized = script.bytes
    }

    public init(serialized: Data, context: CryptoContext = CryptoContext()) throws {
        guard serialized.count <= 1024 * 1024, serialized.count > 2 else {
            throw TransactionError.invalidWitnessProgram
        }
        var reader = try WitnessScriptReader(serialized)
        let keys: [PublicKey]
        let threshold: Int
        switch serialized.last {
        case 0xac:
            keys = [try PublicKey(serialized: reader.readPush(), context: context)]
            threshold = 1
            guard try reader.readByte() == 0xac, reader.isAtEnd else { throw TransactionError.invalidWitnessProgram }
        case 0xae:
            threshold = try reader.readThreshold()
            var parsed: [PublicKey] = []
            for _ in 0..<threshold { parsed.append(try PublicKey(serialized: reader.readPush(), context: context)) }
            var tail: [Data] = []
            while try reader.peekByte() != 0xae {
                guard parsed.count + tail.count <= 16 else { throw TransactionError.invalidWitnessProgram }
                tail.append(try reader.readStackItem())
            }
            _ = try reader.readByte()
            guard reader.isAtEnd, let countBytes = tail.popLast() else { throw TransactionError.invalidWitnessProgram }
            // Go GetProgramInfo reads the final count as big-endian bytes,
            // including nonminimal byte-array pushes; preserve that boundary.
            let count = BigUInt(countBytes)
            guard count > 1, count <= 16 else { throw TransactionError.invalidWitnessProgram }
            for bytes in tail { parsed.append(try PublicKey(serialized: bytes, context: context)) }
            guard parsed.count == Int(count), threshold <= parsed.count else {
                throw TransactionError.invalidWitnessProgram
            }
            keys = parsed
        default: throw TransactionError.invalidWitnessProgram
        }
        publicKeys = keys
        self.threshold = threshold
        address =
            keys.count == 1
            ? try keys[0].address() : try VerificationScript(publicKeys: keys, threshold: threshold).address
        self.serialized = serialized
    }

    func hasSameGroup(as other: Self) -> Bool {
        threshold == other.threshold && PublicKey.sameMultiset(publicKeys, other.publicKeys)
    }
}

struct WitnessScriptReader {
    private var reader: BinaryReader
    var isAtEnd: Bool { reader.isAtEnd }

    init(_ bytes: Data) throws { reader = try BinaryReader(data: bytes) }
    mutating func readByte() throws -> UInt8 { try reader.readByte() }
    func peekByte() throws -> UInt8 {
        var copy = reader
        return try copy.readByte()
    }

    mutating func readPush() throws -> Data {
        let opcode = try reader.readByte()
        let count: UInt32
        switch opcode {
        case 1...75: count = UInt32(opcode)
        case 0x4c: count = UInt32(try reader.readByte())
        case 0x4d: count = UInt32(try reader.readInteger(UInt16.self))
        case 0x4e: count = try reader.readInteger(UInt32.self)
        default: throw TransactionError.invalidWitnessProgram
        }
        guard count <= 1024 * 1024 else { throw OntCore.EncodingError.limitExceeded }
        return try reader.readBytes(count: Int(count))
    }

    mutating func readThreshold() throws -> Int {
        let opcode = try reader.readByte()
        // Go ReadNum rejects pushed numeric values <=16; larger thresholds
        // cannot satisfy the protocol's at-most-16-member multi-key group.
        guard (0x51...0x60).contains(opcode) else { throw TransactionError.invalidWitnessProgram }
        return Int(opcode - 0x50)
    }

    mutating func readStackItem() throws -> Data {
        let opcode = try peekByte()
        if opcode == 0 {
            _ = try readByte()
            return Data()
        }
        if (0x51...0x60).contains(opcode) {
            _ = try readByte()
            return Data([opcode - 0x50])
        }
        return try readPush()
    }
}
