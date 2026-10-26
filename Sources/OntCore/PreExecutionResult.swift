import BigInt
import Foundation

/// NeoVM pre-execution values are hex strings or nested arrays of values.
public indirect enum VMResult: Sendable, Equatable {
    case scalar(String)
    case array([VMResult])

    public init(jsonValue: JSONValue, maximumDepth: Int = 128) throws {
        guard maximumDepth >= 0 else { throw JSONValueError.limitExceeded }
        switch jsonValue {
        case .string(let value): self = .scalar(value)
        case .array(let values):
            guard maximumDepth > 0 else { throw JSONValueError.limitExceeded }
            self = .array(try values.map { try VMResult(jsonValue: $0, maximumDepth: maximumDepth - 1) })
        default: throw JSONValueError.unexpectedType
        }
    }

    public func array() throws -> [VMResult] {
        guard case .array(let values) = self else { throw JSONValueError.unexpectedType }
        return values
    }

    /// Matches Go ResultItem.ToBool exactly: only the scalar "01" is true.
    public func boolean() throws -> Bool {
        guard case .scalar(let value) = self else { throw JSONValueError.unexpectedType }
        return value == "01"
    }

    public func bytes() throws -> Data {
        guard case .scalar(let value) = self else { throw JSONValueError.unexpectedType }
        return try Hex.decode(value)
    }

    public func integer(maximumBytes: Int = 4096) throws -> BigInt {
        try NeoInteger.decode(bytes(), maximumBytes: maximumBytes)
    }

    public func string() throws -> String {
        guard let string = String(data: try bytes(), encoding: .utf8) else { throw EncodingError.invalidUTF8 }
        return string
    }
}

public struct PreExecutionResult: Sendable, Equatable {
    public let state: UInt8
    public let gas: UInt64
    public let result: VMResult?

    public init(state: UInt8, gas: UInt64, result: VMResult?) {
        self.state = state
        self.gas = gas
        self.result = result
    }

    public init(json: Data, limits: JSONLimits? = nil) throws {
        try self.init(jsonValue: JSONValue(json: json, limits: limits))
    }

    public init(jsonValue: JSONValue) throws {
        guard let object = jsonValue.objectValue else { throw JSONValueError.unexpectedType }
        guard let state = object["State"] else { throw JSONValueError.missingField("State") }
        guard let gas = object["Gas"] else { throw JSONValueError.missingField("Gas") }
        self.init(
            state: try state.integer(UInt8.self), gas: try gas.integer(UInt64.self),
            result: try object["Result"].map { try VMResult(jsonValue: $0) })
    }
}
