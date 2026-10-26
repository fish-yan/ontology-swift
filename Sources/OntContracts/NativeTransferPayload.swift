import BigInt
import Foundation
import OntClient
import OntCore
import OntCrypto

public enum NativeTransferFormat: Sendable {
    case v1
    case v2
}

public enum NativeTransferMethod: String, Sendable {
    case transfer
    case transferFrom
    case transferV2
    case transferFromV2

    public var format: NativeTransferFormat {
        switch self {
        case .transfer, .transferFrom: .v1
        case .transferV2, .transferFromV2: .v2
        }
    }
}

public enum NativePayloadError: Error, Equatable, Sendable {
    case unsupportedPayload
    case invalidScript
    case invalidAmount
    case limitExceeded
}

public struct NativePayloadLimits: Sendable, Equatable {
    public let maximumInputBytes: Int
    public let maximumTransfers: Int
    public let maximumIntegerBytes: Int

    public init(
        maximumInputBytes: Int = 1024 * 1024, maximumTransfers: Int = 4096, maximumIntegerBytes: Int = 4096
    ) throws {
        guard (0...1024 * 1024).contains(maximumInputBytes), maximumTransfers >= 0,
            (0...1024 * 1024).contains(maximumIntegerBytes)
        else { throw NativePayloadError.limitExceeded }
        self.maximumInputBytes = maximumInputBytes
        self.maximumTransfers = maximumTransfers
        self.maximumIntegerBytes = maximumIntegerBytes
    }
}

/// Strict recognition of the SDK's four native transfer script patterns.
/// Does not execute a VM, validate authorization or establish ledger acceptance.
public struct NativeTransferPayload: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public let from: Address
        public let to: Address
        public let amount: BigInt
        public let sender: Address?
    }

    public let method: NativeTransferMethod
    public let contract: Address
    public let version: UInt8
    /// Script order, matching Go ParsePayload; packed input arrays are reversed.
    public let transfers: [Entry]
    public var asset: NativeAsset? {
        switch contract {
        case .ont: .ont
        case .ong: .ong
        default: nil
        }
    }

    public init(script: Data, format: NativeTransferFormat? = nil, limits: NativePayloadLimits? = nil) throws {
        let limits = try limits ?? NativePayloadLimits()
        var reader = try NativeTransferScriptReader(script, limits: limits)
        var structures: [NativeTransferScriptReader.Value] = []
        while reader.startsStructure {
            guard structures.count < limits.maximumTransfers else { throw NativePayloadError.limitExceeded }
            structures.append(try reader.readStructure(depth: 0))
        }
        let packed = reader.nextIsArrayCount
        if packed {
            let count = try reader.readInteger()
            guard count >= 0, count <= BigInt(limits.maximumTransfers), count == BigInt(structures.count) else {
                throw NativePayloadError.invalidScript
            }
            try reader.expect(0xc1)
        }
        let methodBytes = try reader.readPush(maximumBytes: 32)
        guard let name = String(data: methodBytes, encoding: .utf8), let method = NativeTransferMethod(rawValue: name),
            format == nil || format == method.format
        else { throw NativePayloadError.unsupportedPayload }
        let contract = try Address(wireBytes: reader.readPush(maximumBytes: 20))
        let version = try reader.readInteger()
        guard let version = UInt8(exactly: version) else { throw NativePayloadError.invalidScript }
        try reader.expect(0x68)
        guard try reader.readPush(maximumBytes: 22) == Data("Ontology.Native.Invoke".utf8) else {
            throw NativePayloadError.invalidScript
        }
        try reader.requireEnd()
        let entries: [Entry]
        switch method {
        case .transfer, .transferV2:
            guard packed else { throw NativePayloadError.invalidScript }
            entries = try structures.map { try Self.entry($0, sender: nil, format: method.format, limits: limits) }
        case .transferFrom, .transferFromV2:
            guard !packed, structures.count == 1, case .structure(let fields) = structures[0], fields.count == 2,
                case .bytes(let sender) = fields[0]
            else { throw NativePayloadError.invalidScript }
            entries = [
                try Self.entry(fields[1], sender: Address(wireBytes: sender), format: method.format, limits: limits)
            ]
        }
        self.method = method
        self.contract = contract
        self.version = version
        transfers = entries
    }

    public init(
        serializedTransaction: Data, format: NativeTransferFormat? = nil, limits: NativePayloadLimits? = nil,
        context: CryptoContext = CryptoContext()
    ) throws {
        let limits = try limits ?? NativePayloadLimits()
        guard serializedTransaction.count <= limits.maximumInputBytes else { throw NativePayloadError.limitExceeded }
        let envelope = try TransactionEnvelope(serialized: serializedTransaction)
        for witness in envelope.witnesses { _ = try TransactionWitnessLayout(raw: witness, context: context) }
        guard case .invokeNeo(let code) = envelope.draft.payload else { throw NativePayloadError.unsupportedPayload }
        try self.init(script: code, format: format, limits: limits)
    }

    private static func entry(
        _ value: NativeTransferScriptReader.Value, sender: Address?, format: NativeTransferFormat,
        limits: NativePayloadLimits
    ) throws -> Entry {
        guard case .structure(let fields) = value, fields.count == 3,
            case .bytes(let from) = fields[0], case .bytes(let to) = fields[1]
        else { throw NativePayloadError.invalidScript }
        let amount: BigInt
        switch fields[2] {
        case .integer(let value): amount = value
        case .bytes(let bytes):
            guard bytes.count <= limits.maximumIntegerBytes else { throw NativePayloadError.limitExceeded }
            amount = try NeoInteger.decode(bytes, maximumBytes: limits.maximumIntegerBytes)
        case .structure: throw NativePayloadError.invalidScript
        }
        if format == .v1, UInt64(exactly: amount) == nil { throw NativePayloadError.invalidAmount }
        return try Entry(from: Address(wireBytes: from), to: Address(wireBytes: to), amount: amount, sender: sender)
    }
}

/// A grammar recognizer, deliberately restricted to literal fields and at most
/// two nested SDK structure levels. No arbitrary opcode evaluation or jumps.
private struct NativeTransferScriptReader {
    indirect enum Value {
        case bytes(Data)
        case integer(BigInt)
        case structure([Value])
    }
    private var reader: BinaryReader
    private let limits: NativePayloadLimits

    init(_ script: Data, limits: NativePayloadLimits) throws {
        guard script.count <= limits.maximumInputBytes else { throw NativePayloadError.limitExceeded }
        self.limits = limits
        reader = try BinaryReader(
            data: script,
            limits: DecodingLimits(
                maximumInputBytes: limits.maximumInputBytes, maximumByteStringBytes: limits.maximumInputBytes))
    }
    var startsStructure: Bool {
        var copy = reader
        return (try? copy.readBytes(count: 3)) == Data([0, 0xc6, 0x6b])
    }
    var nextIsArrayCount: Bool {
        var copy = self
        guard (try? copy.readInteger()) != nil else { return false }
        return (try? copy.reader.readByte()) == 0xc1
    }
    func requireEnd() throws { try reader.requireEnd() }
    mutating func expect(_ byte: UInt8) throws {
        guard try reader.readByte() == byte else { throw NativePayloadError.invalidScript }
    }
    mutating func readStructure(depth: Int) throws -> Value {
        guard depth <= 1 else { throw NativePayloadError.invalidScript }
        try expect(0)
        try expect(0xc6)
        try expect(0x6b)
        var fields: [Value] = []
        while peek() != 0x6c {
            guard fields.count < 3 else { throw NativePayloadError.invalidScript }
            if startsStructure {
                fields.append(try readStructure(depth: depth + 1))
            } else {
                let opcode = peek()
                if opcode == 0 || opcode == 0x4f || (0x51...0x60).contains(opcode ?? 0xff) {
                    fields.append(.integer(try readInteger()))
                } else {
                    // An address is 20 bytes; amounts may be larger.
                    fields.append(.bytes(try readPush(maximumBytes: max(20, limits.maximumIntegerBytes))))
                }
            }
            try expect(0x6a)
            try expect(0x7c)
            try expect(0xc8)
        }
        try expect(0x6c)
        return .structure(fields)
    }
    mutating func readInteger() throws -> BigInt {
        guard let opcode = peek() else { throw OntCore.EncodingError.unexpectedEnd }
        switch opcode {
        case 0:
            _ = try reader.readByte()
            return 0
        case 0x4f:
            _ = try reader.readByte()
            return -1
        case 0x51...0x60:
            return BigInt(try reader.readByte() - 0x50)
        default:
            return try NeoInteger.decode(
                readPush(maximumBytes: limits.maximumIntegerBytes), maximumBytes: limits.maximumIntegerBytes)
        }
    }
    mutating func readPush(maximumBytes: Int) throws -> Data {
        let opcode = try reader.readByte()
        let size: UInt32
        switch opcode {
        case 0...75: size = UInt32(opcode)
        case 0x4c: size = UInt32(try reader.readByte())
        case 0x4d: size = UInt32(try reader.readInteger(UInt16.self))
        case 0x4e: size = try reader.readInteger(UInt32.self)
        default: throw NativePayloadError.invalidScript
        }
        guard size <= maximumBytes else { throw NativePayloadError.limitExceeded }
        return try reader.readBytes(count: Int(size))
    }
    private func peek() -> UInt8? {
        var copy = reader
        return try? copy.readByte()
    }
}
