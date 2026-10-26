import Foundation
import OntCore

public enum NodeProtocol {
    public static let rpcVersion = "2.0"
    public static let restVersion = "1.0.0"
}

/// Standalone envelopes follow Go's zero-value rules. Network clients additionally
/// require an object, a matching RPC ID and a result on successful responses.
public struct RPCRequest: JSONModel, Equatable {
    public let version: String
    public let id: String
    public let method: String
    public let parameters: [JSONValue]?
    public let jsonValue: JSONValue
    public init(id: String, method: String, parameters: [JSONValue]? = [], version: String = NodeProtocol.rpcVersion) {
        self.id = id
        self.method = method
        self.parameters = parameters
        self.version = version
        jsonValue = .object([
            "jsonrpc": .string(version), "id": .string(id), "method": .string(method),
            "params": parameters.map(JSONValue.array) ?? .null,
        ])
    }
    public init(jsonValue: JSONValue) throws {
        let fields = try HTTPEnvelopeFields(jsonValue)
        version = try fields.string("jsonrpc")
        id = try fields.string("id")
        method = try fields.string("method")
        let value = try fields.value("params") ?? .null
        if value == .null {
            parameters = nil
        } else {
            guard let array = value.arrayValue else { throw HTTPClientError.invalidEnvelope }
            parameters = array
        }
        self.jsonValue = jsonValue
    }
    public var protocolJSONValue: JSONValue {
        RPCRequest(id: id, method: method, parameters: parameters, version: version).jsonValue
    }
}

public struct RPCResponse: JSONModel, Equatable {
    public let id: String
    public let errorCode: Int64
    public let message: String
    /// nil means absent; .null means the peer explicitly sent JSON null.
    public let result: JSONValue?
    public let jsonValue: JSONValue
    public init(id: String = "", errorCode: Int64 = 0, message: String = "", result: JSONValue? = nil) {
        self.id = id
        self.errorCode = errorCode
        self.message = message
        self.result = result
        jsonValue = .object([
            "id": .string(id), "error": .number(JSONNumber(integer: .init(errorCode))), "desc": .string(message),
            "result": result ?? .null,
        ])
    }
    public init(jsonValue: JSONValue) throws {
        let fields = try HTTPEnvelopeFields(jsonValue)
        id = try fields.string("id")
        result = try fields.value("result")
        errorCode = try fields.integer("error")
        message = try fields.string("desc")
        self.jsonValue = jsonValue
    }
    public var protocolJSONValue: JSONValue {
        RPCResponse(id: id, errorCode: errorCode, message: message, result: result).jsonValue
    }
}

public struct RESTRequest: JSONModel, Equatable {
    public let action: String
    public let version: String
    public let typeCode: Int64
    public let data: String
    public let jsonValue: JSONValue
    public init(
        action: String = RPCMethod.sendTransaction.rawValue, version: String = NodeProtocol.restVersion,
        typeCode: Int64 = 0, data: String
    ) {
        self.action = action
        self.version = version
        self.typeCode = typeCode
        self.data = data
        jsonValue = .object([
            "Action": .string(action), "Version": .string(version),
            "Type": .number(JSONNumber(integer: .init(typeCode))), "Data": .string(data),
        ])
    }
    public init(jsonValue: JSONValue) throws {
        let fields = try HTTPEnvelopeFields(jsonValue)
        action = try fields.string("action")
        version = try fields.string("version")
        typeCode = try fields.integer("type")
        data = try fields.string("data")
        self.jsonValue = jsonValue
    }
    public var protocolJSONValue: JSONValue {
        RESTRequest(action: action, version: version, typeCode: typeCode, data: data).jsonValue
    }
}

public struct RESTResponse: JSONModel, Equatable {
    public let action: String
    public let version: String
    public let errorCode: Int64
    public let message: String
    public let result: JSONValue?
    public let jsonValue: JSONValue
    public init(
        action: String = "", version: String = "", errorCode: Int64 = 0, message: String = "", result: JSONValue? = nil
    ) {
        self.action = action
        self.version = version
        self.errorCode = errorCode
        self.message = message
        self.result = result
        jsonValue = .object([
            "action": .string(action), "version": .string(version),
            "error": .number(JSONNumber(integer: .init(errorCode))), "desc": .string(message),
            "result": result ?? .null,
        ])
    }
    public init(jsonValue: JSONValue) throws {
        let fields = try HTTPEnvelopeFields(jsonValue)
        action = try fields.string("action")
        version = try fields.string("version")
        result = try fields.value("result")
        errorCode = try fields.integer("error")
        message = try fields.string("desc")
        self.jsonValue = jsonValue
    }
    public var protocolJSONValue: JSONValue {
        RESTResponse(action: action, version: version, errorCode: errorCode, message: message, result: result).jsonValue
    }
}

struct HTTPEnvelopeFields {
    let object: [String: JSONValue]
    init(_ value: JSONValue) throws {
        if value == .null {
            object = [:]
        } else if let object = value.objectValue {
            self.object = object
        } else {
            throw HTTPClientError.invalidEnvelope
        }
    }
    func value(_ name: String) throws -> JSONValue? {
        let keys = object.keys.filter { Self.folded($0) == Self.folded(name) }
        guard keys.count <= 1 else { throw HTTPClientError.invalidEnvelope }
        return keys.first.flatMap { object[$0] }
    }
    func string(_ name: String) throws -> String {
        guard let value = try value(name), value != .null else { return "" }
        guard let text = value.stringValue else { throw HTTPClientError.invalidEnvelope }
        return text
    }
    func integer(_ name: String) throws -> Int64 {
        guard let value = try value(name), value != .null else { return 0 }
        return try value.integer(Int64.self)
    }
    // Go Unicode SimpleFold has these two extra equivalents for ASCII schema fields.
    private static func folded(_ text: String) -> [UInt32] {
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
