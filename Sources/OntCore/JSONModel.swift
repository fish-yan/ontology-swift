import Foundation

/// A response model retaining its original JSON values, including unknown fields.
public protocol JSONModel: Sendable {
    init(jsonValue: JSONValue) throws
    var jsonValue: JSONValue { get }
}

extension JSONModel {
    public init(json: Data, limits: JSONLimits? = nil) throws {
        try self.init(jsonValue: JSONValue(json: json, limits: limits))
    }

    public func encoded(limits: JSONLimits? = nil) throws -> Data {
        try jsonValue.encoded(limits: limits)
    }

    public static func decodeOptional(json: Data, limits: JSONLimits? = nil) throws -> Self? {
        let value = try JSONValue(json: json, limits: limits)
        if value == .null { return nil }
        return try Self(jsonValue: value)
    }

    public static func decodeList(json: Data, limits: JSONLimits? = nil) throws -> [Self?]? {
        let value = try JSONValue(json: json, limits: limits)
        if value == .null { return nil }
        guard let values = value.arrayValue else { throw JSONValueError.unexpectedType }
        return try values.map { $0 == .null ? nil : try Self(jsonValue: $0) }
    }
}

/// Go's zero-value rules apply to ordinary response structs, unlike PreExecResult's
/// custom unmarshaller. Reject ambiguous case variants instead of choosing by order.
struct JSONFields {
    let object: [String: JSONValue]

    init(_ value: JSONValue) throws {
        if value == .null {
            object = [:]
            return
        }
        guard let object = value.objectValue else { throw JSONValueError.unexpectedType }
        self.object = object
    }

    func value(_ name: String) throws -> JSONValue? {
        let folded = foldASCIIFieldName(name)
        let matches = object.keys.filter { foldASCIIFieldName($0) == folded }
        guard matches.count <= 1 else { throw JSONValueError.duplicateKey(name) }
        return matches.first.flatMap { object[$0] }
    }

    func string(_ name: String) throws -> String {
        guard let value = try value(name), value != .null else { return "" }
        guard let text = value.stringValue else { throw JSONValueError.unexpectedType }
        return text
    }

    func integer<T: FixedWidthInteger>(_ name: String, as type: T.Type) throws -> T {
        guard let value = try value(name), value != .null else { return 0 }
        return try value.integer(type)
    }

    func array(_ name: String) throws -> [JSONValue] {
        guard let value = try value(name), value != .null else { return [] }
        guard let values = value.arrayValue else { throw JSONValueError.unexpectedType }
        return values
    }

    func strings(_ name: String) throws -> [String] {
        try array(name).map {
            if $0 == .null { return "" }
            guard let value = $0.stringValue else { throw JSONValueError.unexpectedType }
            return value
        }
    }

    // All schema fields here are ASCII. Go's Unicode SimpleFold has two extra
    // equivalents for ASCII letters: long s and Kelvin sign. Full Unicode case
    // folding would also expand ß to "ss", which Go deliberately does not do.
    private func foldASCIIFieldName(_ name: String) -> [UInt32] {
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
