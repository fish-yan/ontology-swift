import Foundation
import OntCore

public enum TransactionError: Error, Equatable, Sendable {
    case emptySignerSet
    case tooManySigners
    case tooManyWitnesses
    case invalidWitnessProgram
    case invalidTransactionSignature
    case signerNotInGroup
    case duplicateSignature
    case undeclaredSigner(Address)
    case missingSigner(Address)
    case duplicateWitness(Address)
    case insufficientSignatures(required: Int, actual: Int)
    case mismatchedSigningContext
    case extraSignersNotEnabled
    case ethereumEnvelopeRequiresSeparateSemantics
}

public enum TransactionPayload: Sendable, Equatable {
    case invokeNeo(Data)
    case invokeWasm(Data)
    case deploy(ContractDeployment)

    public var kind: TransactionKind {
        switch self {
        case .invokeNeo: .invokeNeo
        case .invokeWasm: .invokeWasm
        case .deploy: .deploy
        }
    }

    var serialized: Data {
        switch self {
        case .deploy(let deployment): return deployment.serialized
        case .invokeNeo(let code), .invokeWasm(let code):
            var writer = BinaryWriter()
            writer.writeVarBytes(code)
            return writer.data
        }
    }
}

/// Immutable unsigned transaction. Editing a draft creates a new signing
/// preimage; signatures cannot be attached to mutable transaction fields.
public struct TransactionDraft: Sendable, Equatable {
    public let nonce: UInt32
    public let gasPrice: UInt64
    public let gasLimit: UInt64
    public let payer: Address
    public let extraSigners: [Address]
    public let payload: TransactionPayload
    public let unsignedBytes: Data
    public var hash: Hash256 { Hashing.doubleSHA256(unsignedBytes) }

    public init(
        payload: TransactionPayload, nonce: UInt32, gasPrice: UInt64, gasLimit: UInt64, payer: Address = .zero,
        extraSigners: [Address] = []
    ) throws {
        guard extraSigners.count <= 15 else { throw TransactionError.tooManySigners }
        switch payload {
        case .invokeNeo(let code), .invokeWasm(let code):
            guard code.count <= 1024 * 1024 else { throw EncodingError.limitExceeded }
        case .deploy: break
        }
        var seen: Set<Address> = [payer]
        for signer in extraSigners {
            guard seen.insert(signer).inserted else { throw TransactionDecodingError.duplicateSigner(signer) }
        }
        var writer = BinaryWriter()
        writer.writeByte(0)
        writer.writeByte(payload.kind.rawValue)
        writer.writeInteger(nonce)
        writer.writeInteger(gasPrice)
        writer.writeInteger(gasLimit)
        writer.writeAddress(payer)
        writer.writeBytes(payload.serialized)
        writer.writeVarUInt(UInt64(extraSigners.count))
        for signer in extraSigners { writer.writeAddress(signer) }
        // At least one byte remains for the witness count, even when unsigned.
        guard writer.data.count < 1024 * 1024 else { throw EncodingError.limitExceeded }
        self.payload = payload
        self.nonce = nonce
        self.gasPrice = gasPrice
        self.gasLimit = gasLimit
        self.payer = payer
        self.extraSigners = extraSigners
        unsignedBytes = writer.data
    }

    public static func invokeNeo(code: Data, gasPrice: UInt64, gasLimit: UInt64, nonce: UInt32? = nil) throws -> Self {
        try Self(
            payload: .invokeNeo(code), nonce: nonce ?? UInt32.random(in: .min ... .max), gasPrice: gasPrice,
            gasLimit: gasLimit)
    }

    public init(unsignedBytes: Data, limits: DecodingLimits? = nil) throws {
        guard unsignedBytes.count < 1024 * 1024 else { throw EncodingError.limitExceeded }
        var reader = try BinaryReader(data: unsignedBytes, limits: limits)
        try self.init(reader: &reader)
        try reader.requireEnd()
    }

    init(reader: inout BinaryReader) throws {
        var cursor = reader
        let version = try cursor.readByte()
        guard version == 0 else { throw TransactionDecodingError.unsupportedVersion(version) }
        let type = try cursor.readByte()
        guard let kind = TransactionKind(rawValue: type) else { throw TransactionDecodingError.unsupportedKind(type) }
        guard kind != .eip155 else { throw TransactionError.ethereumEnvelopeRequiresSeparateSemantics }
        let nonce = try cursor.readInteger(UInt32.self)
        let gasPrice = try cursor.readInteger(UInt64.self)
        let gasLimit = try cursor.readInteger(UInt64.self)
        let payer = try cursor.readAddress()
        let payload: TransactionPayload
        switch kind {
        case .deploy: payload = .deploy(try ContractDeployment(reader: &cursor))
        case .invokeNeo: payload = .invokeNeo(try cursor.readVarBytes())
        case .invokeWasm: payload = .invokeWasm(try cursor.readVarBytes())
        case .eip155: throw TransactionError.ethereumEnvelopeRequiresSeparateSemantics
        }
        let count = try cursor.readVarUInt(maximum: UInt64(min(15, cursor.limits.maximumCollectionCount)))
        var extra: [Address] = []
        for _ in 0..<count { extra.append(try cursor.readAddress()) }
        try self.init(
            payload: payload, nonce: nonce, gasPrice: gasPrice, gasLimit: gasLimit, payer: payer, extraSigners: extra)
        reader = cursor
    }

    public func settingSignerAddresses(_ addresses: [Address]) throws -> Self {
        guard let payer = addresses.first else { throw TransactionError.emptySignerSet }
        var seen: Set<Address> = [payer]
        let extra = addresses.dropFirst().filter { seen.insert($0).inserted }
        return try Self(
            payload: payload, nonce: nonce, gasPrice: gasPrice, gasLimit: gasLimit, payer: payer, extraSigners: extra)
    }

    public func settingPayer(_ payer: Address) throws -> Self {
        try Self(
            payload: payload, nonce: nonce, gasPrice: gasPrice, gasLimit: gasLimit, payer: payer,
            extraSigners: extraSigners)
    }

    /// Core SigHashForChain: sha256(sha256(unsigned) || littleEndian(chainID));
    /// chain 0 omits the ID and equals the ordinary transaction hash.
    public func signingHash(chainID: UInt32 = 0) throws -> Hash256 {
        guard chainID != 0 else { return hash }
        var writer = BinaryWriter()
        writer.writeBytes(Hashing.sha256(unsignedBytes))
        writer.writeInteger(chainID)
        return try Hash256(wireBytes: Hashing.sha256(writer.data))
    }
}
