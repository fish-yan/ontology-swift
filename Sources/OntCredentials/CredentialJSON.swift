import Foundation
import OntCore

public enum CredentialError: Error, Sendable, Equatable {
    case invalidModel
    case missingProof
    case invalidProofIndex
    case invalidJWT
    case unsupportedAlgorithm(String)
}

public enum CredentialValidationError: Error, Sendable, Equatable {
    case invalidTimestamp(String)
    case expired
    case notYetValid
    case missingPayload
    case untrustedIssuer
}

/// Known Go fields and their signing encoding are separate from the original,
/// lossless JSON. Unrecognized fields are retained by JSONModel.encoded().
public protocol CredentialJSONModel: JSONModel {
    var protocolJSONValue: JSONValue { get }
    func protocolEncoded(limits: JSONLimits?) throws -> Data
}

extension CredentialJSONModel {
    // A non-nil Go struct pointer whose root was decoded from null still points
    // to its zero value. Attaching that value must not turn it into a nil pointer.
    var constructionJSONValue: JSONValue { jsonValue == .null ? protocolJSONValue : jsonValue }
}

indirect enum CredentialJSONNode: Sendable {
    case value(JSONValue)
    case array([CredentialJSONNode])
    case object([(String, CredentialJSONNode)])

    var jsonValue: JSONValue {
        switch self {
        case .value(let value): value
        case .array(let values): .array(values.map(\.jsonValue))
        case .object(let entries): .object(Dictionary(uniqueKeysWithValues: entries.map { ($0.0, $0.1.jsonValue) }))
        }
    }
    func encoded(limits: JSONLimits?) throws -> Data {
        var writer = CredentialJSONWriter(limits: try limits ?? JSONLimits())
        try writer.write(self, depth: 0)
        return writer.data
    }
}

private struct CredentialJSONWriter {
    let limits: JSONLimits
    var data = Data()
    var count = 0
    mutating func append(_ bytes: Data) throws {
        guard bytes.count <= limits.maximumBytes - data.count else { throw JSONValueError.limitExceeded }
        data.append(bytes)
    }
    mutating func string(_ value: String) throws {
        guard value.utf8.count <= limits.maximumStringBytes else { throw JSONValueError.limitExceeded }
        try append(Data([34]))
        for scalar in value.unicodeScalars {
            let escaped: String
            switch scalar.value {
            case 34: escaped = "\\\""
            case 92: escaped = "\\\\"
            case 8: escaped = "\\b"
            case 9: escaped = "\\t"
            case 10: escaped = "\\n"
            case 12: escaped = "\\f"
            case 13: escaped = "\\r"
            case 0...31, 38, 60, 62, 0x2028, 0x2029: escaped = String(format: "\\u%04x", scalar.value)
            default: escaped = String(scalar)
            }
            try append(Data(escaped.utf8))
        }
        try append(Data([34]))
    }
    mutating func write(_ node: CredentialJSONNode, depth: Int) throws {
        guard count < limits.maximumValues else { throw JSONValueError.limitExceeded }
        switch node {
        case .value(.array(let values)):
            try write(.array(values.map(CredentialJSONNode.value)), depth: depth)
            return
        case .value(.object(let values)):
            // Go sorts map keys by UTF-8 bytes; Swift String ordering is not this contract.
            let keys = values.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
            try write(.object(keys.compactMap { key in values[key].map { (key, .value($0)) } }), depth: depth)
            return
        default: break
        }
        count += 1
        switch node {
        case .value(.null): try append(Data("null".utf8))
        case .value(.boolean(let value)): try append(Data((value ? "true" : "false").utf8))
        case .value(.string(let value)): try string(value)
        case .value(.number(let value)): try append(Data(value.rawValue.utf8))
        case .array(let values):
            guard depth < limits.maximumDepth else { throw JSONValueError.limitExceeded }
            try append(Data([91]))
            for (index, value) in values.enumerated() {
                if index > 0 { try append(Data([44])) }
                try write(value, depth: depth + 1)
            }
            try append(Data([93]))
        case .object(let fields):
            guard depth < limits.maximumDepth else { throw JSONValueError.limitExceeded }
            try append(Data([123]))
            for (index, field) in fields.enumerated() {
                if index > 0 { try append(Data([44])) }
                try string(field.0)
                try append(Data([58]))
                try write(field.1, depth: depth + 1)
            }
            try append(Data([125]))
        case .value(.array), .value(.object): throw CredentialError.invalidModel
        }
    }
}

struct CredentialFields {
    let object: [String: JSONValue]
    init(_ json: JSONValue) throws {
        if json == .null {
            object = [:]
        } else if let object = json.objectValue {
            self.object = object
        } else {
            throw CredentialError.invalidModel
        }
    }
    func value(_ name: String) throws -> JSONValue? {
        let matches = object.keys.filter { Self.fold($0) == Self.fold(name) }
        guard matches.count <= 1 else { throw JSONValueError.duplicateKey(name) }
        return matches.first.flatMap { object[$0] }
    }
    func string(_ name: String) throws -> String {
        guard let value = try value(name), value != .null else { return "" }
        guard let text = value.stringValue else { throw CredentialError.invalidModel }
        return text
    }
    func interface(_ name: String) throws -> JSONValue? {
        let result = try value(name)
        return result == .null ? nil : result
    }
    func integer(_ name: String) throws -> Int64 {
        guard let value = try interface(name) else { return 0 }
        return try value.integer(Int64.self)
    }
    func bytes(_ name: String) throws -> Data? {
        guard let value = try interface(name) else { return nil }
        if let string = value.stringValue { return try Base64.decode(string) }
        guard let values = value.arrayValue else { throw CredentialError.invalidModel }
        return try Data(values.map { $0 == .null ? 0 : try $0.integer(UInt8.self) })
    }
    func valueModel<T: JSONModel>(_ name: String, as type: T.Type) throws -> T {
        try T(jsonValue: interface(name) ?? .object([:]))
    }
    func strings(_ name: String) throws -> [String] {
        guard let value = try interface(name) else { return [] }
        guard let values = value.arrayValue else { throw CredentialError.invalidModel }
        return try values.map {
            if $0 == .null { return "" }
            guard let text = $0.stringValue else { throw CredentialError.invalidModel }
            return text
        }
    }
    func model<T: JSONModel>(_ name: String, as type: T.Type) throws -> T? {
        guard let value = try interface(name) else { return nil }
        return try T(jsonValue: value)
    }
    func models<T: JSONModel>(_ name: String, as type: T.Type) throws -> [T?] {
        guard let value = try interface(name) else { return [] }
        guard let values = value.arrayValue else { throw CredentialError.invalidModel }
        return try values.map { $0 == .null ? nil : try T(jsonValue: $0) }
    }
    func replacing(_ fields: [String: JSONValue]) -> JSONValue {
        let replaced = fields.keys.map(Self.fold)
        var result = object.filter { key, _ in !replaced.contains(Self.fold(key)) }
        result.merge(fields) { _, replacement in replacement }
        return .object(result)
    }
    private static func fold(_ text: String) -> [UInt32] {
        text.unicodeScalars.map {
            switch $0.value {
            case 97...122: $0.value - 32
            case 0x17f: 83
            case 0x212a: 75
            default: $0.value
            }
        }
    }
}

struct CredentialObject {
    var fields: [(String, CredentialJSONNode)] = []
    mutating func string(_ key: String, _ value: String, omitEmpty: Bool = true) {
        if !omitEmpty || !value.isEmpty { fields.append((key, .value(.string(value)))) }
    }
    mutating func strings(_ key: String, _ values: [String]) {
        if !values.isEmpty { fields.append((key, .array(values.map { .value(.string($0)) }))) }
    }
    mutating func interface(_ key: String, _ value: JSONValue?) {
        if let value, value != .null { fields.append((key, .value(value))) }
    }
    mutating func integer(_ key: String, _ value: Int64) {
        if value != 0 { fields.append((key, .value(.number(JSONNumber(integer: .init(value)))))) }
    }
    mutating func model(_ key: String, _ value: CredentialJSONNode?, omitNil: Bool = true) {
        if let value { fields.append((key, value)) } else if !omitNil { fields.append((key, .value(.null))) }
    }
    mutating func bytes(_ key: String, _ value: Data?) {
        fields.append((key, .value(value.map { .string(Base64.encode($0)) } ?? .null)))
    }
    mutating func models(_ key: String, _ values: [CredentialJSONNode?]) {
        if !values.isEmpty { fields.append((key, .array(values.map { $0 ?? .value(.null) }))) }
    }
    var node: CredentialJSONNode { .object(fields) }
}
