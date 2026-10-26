import Foundation

/// Typed scalar query results. Numeric conversions never use floating point.
public enum ResponseValue {
    public static func string(from json: Data, limits: JSONLimits? = nil) throws -> String {
        let value = try JSONValue(json: json, limits: limits)
        if value == .null { return "" }
        guard let string = value.stringValue else { throw JSONValueError.unexpectedType }
        return string
    }

    public static func integer<T: FixedWidthInteger>(
        _ type: T.Type, from json: Data, limits: JSONLimits? = nil
    ) throws -> T {
        let value = try JSONValue(json: json, limits: limits)
        if value == .null { return 0 }
        return try value.integer(type)
    }

    public static func hash(from json: Data, limits: JSONLimits? = nil) throws -> Hash256 {
        try Hash256(hex: string(from: json, limits: limits))
    }

    public static func bytes(from json: Data, limits: JSONLimits? = nil) throws -> Data {
        try Hex.decode(string(from: json, limits: limits))
    }
}

public enum ProtocolConstants {
    public static let transactionVersion: UInt8 = 0
}

public enum NativeAssetError: Error, Sendable, Equatable {
    case unsupportedSymbol
}

public enum NativeAsset: String, Sendable, CaseIterable {
    case ont = "ONT"
    case ong = "ONG"

    public init(symbol: String) throws {
        guard let asset = NativeAsset(rawValue: symbol.uppercased()) else { throw NativeAssetError.unsupportedSymbol }
        self = asset
    }

    public var address: Address {
        switch self {
        case .ont: .ont
        case .ong: .ong
        }
    }
}

public struct GlobalParameter: JSONModel, Equatable {
    public let key: String
    public let value: String
    public let jsonValue: JSONValue

    public init(key: String, value: String) {
        self.key = key
        self.value = value
        jsonValue = .object(["Key": .string(key), "Value": .string(value)])
    }

    public init(jsonValue: JSONValue) throws {
        let fields = try JSONFields(jsonValue)
        key = try fields.string("Key")
        value = try fields.string("Value")
        self.jsonValue = jsonValue
    }
}
