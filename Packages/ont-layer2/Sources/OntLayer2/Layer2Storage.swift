import Foundation
import OntCore

public enum Layer2StorageKey {
    /// Contract keys use the storage prefix and the address's wire order.
    public static func encode(contract: Address? = nil, key: Data, maximumBytes: Int = 1024 * 1024) throws -> Data {
        let overhead = contract == nil ? 0 : 21
        guard maximumBytes >= overhead, key.count <= maximumBytes - overhead else { throw EncodingError.limitExceeded }
        guard let contract else { return key }
        return Data([0x05]) + contract.wireBytes + key
    }

    public static func encode(contractHex: String, key: Data, maximumBytes: Int = 1024 * 1024) throws -> Data {
        try encode(
            contract: contractHex.isEmpty ? nil : Address(hex: contractHex), key: key, maximumBytes: maximumBytes)
    }
}

/// Go's common.Layer2StoreProof response envelope. Unknown JSON fields and
/// unrecognized Type labels are preserved; decoding alone verifies nothing.
public struct Layer2ProofResponse: JSONModel, Equatable {
    public let type: String
    public let valueHex: String
    public let proofHex: String
    public let height: UInt32
    public let jsonValue: JSONValue

    public init(jsonValue: JSONValue) throws {
        let object: [String: JSONValue]
        if jsonValue == .null {
            object = [:]
        } else if let fields = jsonValue.objectValue {
            object = fields
        } else {
            throw JSONValueError.unexpectedType
        }
        func field(_ name: String) throws -> JSONValue? {
            func fold(_ name: String) -> [UInt32] {
                name.unicodeScalars.map {
                    switch $0.value {
                    case 97...122: $0.value - 32
                    case 0x17f: 83
                    case 0x212a: 75
                    default: $0.value
                    }
                }
            }
            let names = object.keys.filter { fold($0) == fold(name) }
            guard names.count <= 1 else { throw JSONValueError.duplicateKey(name) }
            return names.first.flatMap { object[$0] }
        }
        func string(_ name: String) throws -> String {
            guard let value = try field(name), value != .null else { return "" }
            guard let string = value.stringValue else { throw JSONValueError.unexpectedType }
            return string
        }
        type = try string("Type")
        valueHex = try string("Value")
        proofHex = try string("Proof")
        if let value = try field("Height"), value != .null {
            height = try value.integer(UInt32.self)
        } else {
            height = 0
        }
        self.jsonValue = jsonValue
    }

    public func value(maximumBytes: Int = 1024 * 1024) throws -> Data {
        try Hex.decode(valueHex, maximumBytes: maximumBytes)
    }

    public func proof(limits: DecodingLimits? = nil) throws -> Layer2StoreProof {
        let limits = try limits ?? DecodingLimits()
        return try Layer2StoreProof(
            serialized: Hex.decode(proofHex, maximumBytes: limits.maximumInputBytes), limits: limits)
    }

    /// Height and Type are response metadata, not a trust source. This verifies
    /// IAVL v0.14.0 membership against the explicit root supplied by the caller.
    public func verify(key: Data, trustedStateRoot: Data, limits: DecodingLimits? = nil) throws {
        let limits = try limits ?? DecodingLimits()
        try proof(limits: limits).verify(
            key: key, value: value(maximumBytes: limits.maximumByteStringBytes), trustedStateRoot: trustedStateRoot,
            limits: limits)
    }
}
