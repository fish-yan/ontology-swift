import Foundation

public struct ContractNotification: JSONModel, Equatable {
    public let contractAddress: String
    public let states: JSONValue
    public let jsonValue: JSONValue

    public init(jsonValue: JSONValue) throws {
        let fields = try JSONFields(jsonValue)
        contractAddress = try fields.string("ContractAddress")
        states = try fields.value("States") ?? .null
        self.jsonValue = jsonValue
    }
}

public struct SmartContractEvent: JSONModel, Equatable {
    /// Preserved as received: event producers may use different hash/address notation.
    public let transactionHash: String
    public let state: UInt8
    public let gasConsumed: UInt64
    public let notifications: [ContractNotification?]
    public let jsonValue: JSONValue

    public init(jsonValue: JSONValue) throws {
        let fields = try JSONFields(jsonValue)
        transactionHash = try fields.string("TxHash")
        state = try fields.integer("State", as: UInt8.self)
        gasConsumed = try fields.integer("GasConsumed", as: UInt64.self)
        notifications = try fields.array("Notify").map {
            $0 == .null ? nil : try ContractNotification(jsonValue: $0)
        }
        self.jsonValue = jsonValue
    }
}

public struct ContractLog: JSONModel, Equatable {
    public let transactionHash: String
    public let contractAddress: String
    public let message: String
    public let jsonValue: JSONValue

    public init(jsonValue: JSONValue) throws {
        let fields = try JSONFields(jsonValue)
        transactionHash = try fields.string("TxHash")
        contractAddress = try fields.string("ContractAddress")
        message = try fields.string("Message")
        self.jsonValue = jsonValue
    }
}

public struct BlockTransactionHashes: JSONModel, Equatable {
    public let hash: Hash256
    public let height: UInt32
    public let transactions: [Hash256]
    public let jsonValue: JSONValue

    public init(jsonValue: JSONValue) throws {
        let fields = try JSONFields(jsonValue)
        hash = try Hash256(hex: fields.string("Hash"))
        height = try fields.integer("Height", as: UInt32.self)
        transactions = try fields.array("Transactions").map {
            guard let text = $0.stringValue else { throw JSONValueError.unexpectedType }
            return try Hash256(hex: text)
        }
        self.jsonValue = jsonValue
    }
}

/// The unvalidated string representation is useful when retaining server metadata.
public struct BlockTransactionHashStrings: JSONModel, Equatable {
    public let hash: String
    public let height: UInt32
    public let transactions: [String]
    public let jsonValue: JSONValue

    public init(jsonValue: JSONValue) throws {
        let fields = try JSONFields(jsonValue)
        hash = try fields.string("Hash")
        height = try fields.integer("Height", as: UInt32.self)
        transactions = try fields.strings("Transactions")
        self.jsonValue = jsonValue
    }

    public func validated() throws -> BlockTransactionHashes {
        try BlockTransactionHashes(jsonValue: jsonValue)
    }
}

public struct MempoolStateItem: JSONModel, Equatable {
    public let height: UInt32
    public let validatorType: Int64
    public let errorCode: Int64
    public let jsonValue: JSONValue

    public init(jsonValue: JSONValue) throws {
        let fields = try JSONFields(jsonValue)
        height = try fields.integer("Height", as: UInt32.self)
        validatorType = try fields.integer("Type", as: Int64.self)
        errorCode = try fields.integer("ErrCode", as: Int64.self)
        self.jsonValue = jsonValue
    }
}

public struct MempoolTransactionState: JSONModel, Equatable {
    public let items: [MempoolStateItem?]
    public let jsonValue: JSONValue

    public init(jsonValue: JSONValue) throws {
        let fields = try JSONFields(jsonValue)
        items = try fields.array("State").map { $0 == .null ? nil : try MempoolStateItem(jsonValue: $0) }
        self.jsonValue = jsonValue
    }
}

/// The RPC count result is a pair [verified, verifying], not the Go struct's JSON object.
public struct MempoolTransactionCount: JSONModel, Equatable {
    public let verified: UInt32
    public let verifying: UInt32
    public let jsonValue: JSONValue

    public init(jsonValue: JSONValue) throws {
        guard let values = jsonValue.arrayValue, values.count == 2 else { throw JSONValueError.unexpectedType }
        // Go decodes null uint32 array members as zero.
        verified = try values[0] == .null ? 0 : values[0].integer(UInt32.self)
        verifying = try values[1] == .null ? 0 : values[1].integer(UInt32.self)
        self.jsonValue = jsonValue
    }
}
