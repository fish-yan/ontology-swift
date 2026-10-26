import BigInt
import Foundation
import OntCore

public indirect enum ONTIDGroupMember: Sendable, Equatable {
    case identity(Data)
    case group(ONTIDGroup)
}

/// Group thresholds are encoded as supplied. Membership and threshold policy
/// are checked by the contract, independently of transaction witnesses.
public struct ONTIDGroup: Sendable, Equatable {
    public let members: [ONTIDGroupMember]
    public let threshold: UInt64

    public init(members: [ONTIDGroupMember], threshold: UInt64) {
        self.members = members
        self.threshold = threshold
    }

    public func serialized(limits: ContractParameterLimits? = nil) throws -> Data {
        let limits = try limits ?? ContractParameterLimits()
        var remainingValues = limits.maximumValues
        return try encode(depth: 0, remainingValues: &remainingValues, limits: limits)
    }

    private func encode(depth: Int, remainingValues: inout Int, limits: ContractParameterLimits) throws -> Data {
        guard depth <= limits.maximumDepth, remainingValues > 0 else { throw ContractParameterError.limitExceeded }
        remainingValues -= 1
        var encoder = ONTIDBinaryEncoder(maximumBytes: limits.maximumBytes)
        try encoder.writeInteger(UInt64(members.count))
        for member in members {
            guard remainingValues > 0 else { throw ContractParameterError.limitExceeded }
            remainingValues -= 1
            switch member {
            case .identity(let identity):
                guard identity.count <= limits.maximumBytes else { throw ContractParameterError.limitExceeded }
                try Self.validateIdentity(identity)
                try encoder.writeBytes(identity)
            case .group(let group):
                try encoder.writeBytes(
                    group.encode(depth: depth + 1, remainingValues: &remainingValues, limits: limits))
            }
        }
        try encoder.writeInteger(threshold)
        return encoder.data
    }

    private static func validateIdentity(_ identity: Data) throws {
        guard let value = String(data: identity, encoding: .utf8), value.hasPrefix("did:ont:") else {
            throw ONTIDError.invalidGroupIdentity
        }
        // Go's base58 numeric conversion discards leading zero digits. Preserve
        // that group-encoder behavior without changing the stricter wallet ID type.
        let suffix = String(value.dropFirst(8).drop(while: { $0 == "1" }))
        do {
            let payload = try Base58Check.decode(suffix, maximumCharacters: 35)
            guard payload.count == 21 else { throw ONTIDError.invalidGroupIdentity }
        } catch {
            throw ONTIDError.invalidGroupIdentity
        }
    }
}

/// Contract signer references, distinct from the accounts signing the transaction.
public struct ONTIDParticipant: Sendable, Equatable {
    public let identity: Data
    public let keyIndex: UInt32

    public init(identity: Data, keyIndex: UInt32) {
        self.identity = identity
        self.keyIndex = keyIndex
    }

    public static func serialize(_ participants: [Self], limits: ContractParameterLimits? = nil) throws -> Data {
        let limits = try limits ?? ContractParameterLimits()
        guard participants.count <= limits.maximumValues else { throw ContractParameterError.limitExceeded }
        var encoder = ONTIDBinaryEncoder(maximumBytes: limits.maximumBytes)
        try encoder.writeInteger(UInt64(participants.count))
        for participant in participants {
            try encoder.writeBytes(participant.identity)
            try encoder.writeInteger(UInt64(participant.keyIndex))
        }
        return encoder.data
    }
}

/// Native EncodeVarUint is VarBytes(NeoInteger), not the wire VarUint used
/// for byte lengths. Keep those formats separate.
private struct ONTIDBinaryEncoder {
    let maximumBytes: Int
    private var writer = BinaryWriter()
    var data: Data { writer.data }

    init(maximumBytes: Int) { self.maximumBytes = maximumBytes }

    mutating func writeInteger(_ value: UInt64) throws {
        try writeBytes(NeoInteger.encode(BigInt(value)))
    }

    mutating func writeBytes(_ bytes: Data) throws {
        var prefix = BinaryWriter()
        prefix.writeVarUInt(UInt64(bytes.count))
        let remaining = maximumBytes - writer.data.count
        guard prefix.data.count <= remaining, bytes.count <= remaining - prefix.data.count else {
            throw ContractParameterError.limitExceeded
        }
        writer.writeBytes(prefix.data)
        writer.writeBytes(bytes)
    }
}
