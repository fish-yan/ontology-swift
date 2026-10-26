/// A proof query response, not a cryptographically verified proof or trusted root.
public struct MerkleProofResponse: JSONModel, Equatable {
    public let type: String
    public let transactionsRoot: String
    public let blockHeight: UInt32
    public let currentBlockRoot: String
    public let currentBlockHeight: UInt32
    public let targetHashes: [String]
    public let jsonValue: JSONValue

    public init(jsonValue: JSONValue) throws {
        let fields = try JSONFields(jsonValue)
        type = try fields.string("Type")
        transactionsRoot = try fields.string("TransactionsRoot")
        blockHeight = try fields.integer("BlockHeight", as: UInt32.self)
        currentBlockRoot = try fields.string("CurBlockRoot")
        currentBlockHeight = try fields.integer("CurBlockHeight", as: UInt32.self)
        targetHashes = try fields.strings("TargetHashes")
        self.jsonValue = jsonValue
    }
}

/// Preserves the server's audit-path encoding; decoding does not authenticate it.
public struct CrossStatesProofResponse: JSONModel, Equatable {
    public let type: String
    public let auditPath: String
    public let jsonValue: JSONValue

    public init(jsonValue: JSONValue) throws {
        let fields = try JSONFields(jsonValue)
        type = try fields.string("Type")
        auditPath = try fields.string("AuditPath")
        self.jsonValue = jsonValue
    }
}
