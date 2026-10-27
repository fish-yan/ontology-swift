import Foundation
import OntCore

public struct ONTIDKeyState: RawRepresentable, Sendable, Hashable {
    public static let revoked = Self(rawValue: "revoked")
    public static let inUse = Self(rawValue: "in use")
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}

/// Go DDOOwner's index is private and is never populated by its JSON decoder.
/// Do not infer a chain key index from this compatibility property.
public struct ONTIDOwner: JSONModel, Equatable {
    public let publicKeyID: String
    public let type: String
    public let curve: String
    public let value: String
    public var index: UInt32 { 0 }
    public let jsonValue: JSONValue

    public init(publicKeyID: String = "", type: String = "", curve: String = "", value: String = "") {
        self.publicKeyID = publicKeyID
        self.type = type
        self.curve = curve
        self.value = value
        jsonValue = .object([
            "PubKeyId": .string(publicKeyID), "Type": .string(type), "Curve": .string(curve), "Value": .string(value),
        ])
    }

    public init(jsonValue: JSONValue) throws {
        let fields = try ONTIDJSONFields(jsonValue)
        publicKeyID = try fields.string("PubKeyId")
        type = try fields.string("Type")
        curve = try fields.string("Curve")
        value = try fields.string("Value")
        self.jsonValue = jsonValue
    }

    public var protocolJSONValue: JSONValue {
        Self(publicKeyID: publicKeyID, type: type, curve: curve, value: value).jsonValue
    }
}

/// The SDK's legacy Go DDO JSON model. This is neither the modern W3C
/// getDocumentJson schema nor a decoder for the binary getDDO return value.
public struct ONTIDLegacyDocument: JSONModel, Equatable {
    public let identity: String
    public let owners: [ONTIDOwner?]?
    public let attributes: [ONTIDAttribute?]?
    public let recovery: String
    public let jsonValue: JSONValue

    public init(
        identity: String = "", owners: [ONTIDOwner?]? = nil, attributes: [ONTIDAttribute?]? = nil, recovery: String = ""
    ) {
        self.identity = identity
        self.owners = owners
        self.attributes = attributes
        self.recovery = recovery
        jsonValue = .object([
            "OntId": .string(identity),
            "Owners": owners.map { .array($0.map { $0?.protocolJSONValue ?? .null }) } ?? .null,
            "Attributes": attributes.map { .array($0.map { $0?.protocolJSONValue ?? .null }) } ?? .null,
            "Recovery": .string(recovery),
        ])
    }

    public init(jsonValue: JSONValue) throws {
        let fields = try ONTIDJSONFields(jsonValue)
        identity = try fields.string("OntId")
        recovery = try fields.string("Recovery")
        owners = try fields.array("Owners")?.map { $0 == .null ? nil : try ONTIDOwner(jsonValue: $0) }
        attributes = try fields.array("Attributes")?.map { $0 == .null ? nil : try ONTIDAttribute(jsonValue: $0) }
        self.jsonValue = jsonValue
    }

    public var protocolJSONValue: JSONValue {
        Self(identity: identity, owners: owners, attributes: attributes, recovery: recovery).jsonValue
    }
}

extension ONTIDAttribute {
    public init(jsonValue: JSONValue) throws {
        let fields = try ONTIDJSONFields(jsonValue)
        let key = try fields.bytes("Key")
        let valueType = try fields.bytes("ValueType")
        let value = try fields.bytes("Value")
        self.key = key ?? Data()
        self.valueType = valueType ?? Data()
        self.value = value ?? Data()
        self.jsonValue = jsonValue
        protocolJSONValue = .object([
            "Key": key.map { .string($0.base64EncodedString()) } ?? .null,
            "ValueType": valueType.map { .string($0.base64EncodedString()) } ?? .null,
            "Value": value.map { .string($0.base64EncodedString()) } ?? .null,
        ])
    }
}

extension ONTIDContract {
    public func keyStatus(identity: Data, index: Int64, nonce: UInt32? = nil) async throws -> ONTIDKeyState {
        try await ONTIDKeyState(rawValue: keyState(identity: identity, index: index, nonce: nonce))
    }
}

/// Match Go's ASCII schema field folding, including its long-s/Kelvin aliases;
/// reject ambiguous aliases instead of silently selecting one by object order.
struct ONTIDJSONFields {
    let object: [String: JSONValue]
    init(_ json: JSONValue) throws {
        if json == .null {
            object = [:]
            return
        }
        guard let object = json.objectValue else { throw JSONValueError.unexpectedType }
        self.object = object
    }
    func value(_ name: String) throws -> JSONValue? {
        let matches = object.keys.filter { Self.fold($0) == Self.fold(name) }
        guard matches.count <= 1 else { throw JSONValueError.duplicateKey(name) }
        return matches.first.flatMap { object[$0] }
    }
    func string(_ name: String) throws -> String {
        guard let value = try value(name), value != .null else { return "" }
        guard let text = value.stringValue else { throw JSONValueError.unexpectedType }
        return text
    }
    func array(_ name: String) throws -> [JSONValue]? {
        guard let value = try value(name), value != .null else { return nil }
        guard let values = value.arrayValue else { throw JSONValueError.unexpectedType }
        return values
    }
    func bytes(_ name: String) throws -> Data? {
        guard let value = try value(name), value != .null else { return nil }
        if let text = value.stringValue {
            let normalized = text.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
            let characters = Array(normalized.utf8)
            guard characters.count.isMultiple(of: 4) else { throw JSONValueError.unexpectedType }
            guard
                characters.allSatisfy({
                    (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0)
                        || $0 == 43 || $0 == 47 || $0 == 61
                })
            else { throw JSONValueError.unexpectedType }
            if let padding = characters.firstIndex(of: 61) {
                guard characters.count - padding <= 2, characters[padding...].allSatisfy({ $0 == 61 }) else {
                    throw JSONValueError.unexpectedType
                }
            }
            guard let bytes = Data(base64Encoded: normalized) else { throw JSONValueError.unexpectedType }
            return bytes
        }
        guard let array = value.arrayValue else { throw JSONValueError.unexpectedType }
        return try Data(array.map { $0 == .null ? 0 : try $0.integer(UInt8.self) })
    }
    private static func fold(_ name: String) -> [UInt32] {
        name.unicodeScalars.map {
            switch $0.value {
            case 97...122: $0.value - 32
            case 0x17f: 83
            case 0x212a: 75
            default: $0.value
            }
        }
    }
}
