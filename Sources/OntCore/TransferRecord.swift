import BigInt
import Foundation

/// One value model for the SDK's string/address transfer records. Delegated
/// records have a sender; missing big-integer values retain Go's nil semantics.
public struct TransferRecord<Party: Sendable & Equatable, Amount: Sendable & Equatable>: Sendable, Equatable {
    public let from: Party
    public let to: Party
    public let amount: Amount
    public let sender: Party?
    public let jsonValue: JSONValue

    public func encoded(limits: JSONLimits? = nil) throws -> Data {
        try jsonValue.encoded(limits: limits)
    }

    private init(
        jsonValue: JSONValue, delegated: Bool,
        party: (JSONValue?) throws -> Party, quantity: (JSONValue?) throws -> Amount
    ) throws {
        let fields = try JSONFields(jsonValue)
        from = try party(fields.value("From"))
        to = try party(fields.value("To"))
        amount = try quantity(fields.value("Value"))
        sender = try delegated ? party(fields.value("Sender")) : nil
        self.jsonValue = jsonValue
    }

    private init(
        from: Party, to: Party, amount: Amount, sender: Party?,
        encodeParty: (Party) -> JSONValue, encodeAmount: (Amount) -> JSONValue
    ) {
        self.from = from
        self.to = to
        self.amount = amount
        self.sender = sender
        var fields = ["From": encodeParty(from), "To": encodeParty(to), "Value": encodeAmount(amount)]
        if let sender { fields["Sender"] = encodeParty(sender) }
        jsonValue = .object(fields)
    }
}

public typealias TokenTransferInfo = TransferRecord<String, UInt64>
public typealias TokenTransferInfoV2 = TransferRecord<String, BigInt?>
public typealias TokenTransfer = TransferRecord<Address, UInt64>
public typealias TokenTransferV2 = TransferRecord<Address, BigInt?>

extension TransferRecord where Party == String, Amount == UInt64 {
    public init(json: Data, delegated: Bool = false, limits: JSONLimits? = nil) throws {
        try self.init(
            jsonValue: JSONValue(json: json, limits: limits), delegated: delegated,
            party: transferString, quantity: transferUInt64)
    }

    public init(from: String, to: String, amount: UInt64, sender: String? = nil) {
        self.init(
            from: from, to: to, amount: amount, sender: sender,
            encodeParty: JSONValue.string, encodeAmount: { .number(JSONNumber(integer: BigInt($0))) })
    }
}

extension TransferRecord where Party == String, Amount == BigInt? {
    public init(json: Data, delegated: Bool = false, limits: JSONLimits? = nil) throws {
        try self.init(
            jsonValue: JSONValue(json: json, limits: limits), delegated: delegated,
            party: transferString, quantity: transferBigInt)
    }

    public init(from: String, to: String, amount: BigInt?, sender: String? = nil) {
        self.init(
            from: from, to: to, amount: amount, sender: sender,
            encodeParty: JSONValue.string, encodeAmount: encodeTransferBigInt)
    }
}

extension TransferRecord where Party == Address, Amount == UInt64 {
    public init(json: Data, delegated: Bool = false, limits: JSONLimits? = nil) throws {
        try self.init(
            jsonValue: JSONValue(json: json, limits: limits), delegated: delegated,
            party: transferAddress, quantity: transferUInt64)
    }

    public init(from: Address, to: Address, amount: UInt64, sender: Address? = nil) {
        self.init(
            from: from, to: to, amount: amount, sender: sender,
            encodeParty: encodeTransferAddress, encodeAmount: { .number(JSONNumber(integer: BigInt($0))) })
    }
}

extension TransferRecord where Party == Address, Amount == BigInt? {
    public init(json: Data, delegated: Bool = false, limits: JSONLimits? = nil) throws {
        try self.init(
            jsonValue: JSONValue(json: json, limits: limits), delegated: delegated,
            party: transferAddress, quantity: transferBigInt)
    }

    public init(from: Address, to: Address, amount: BigInt?, sender: Address? = nil) {
        self.init(
            from: from, to: to, amount: amount, sender: sender,
            encodeParty: encodeTransferAddress, encodeAmount: encodeTransferBigInt)
    }
}

private func transferString(_ value: JSONValue?) throws -> String {
    guard let value, value != .null else { return "" }
    guard let string = value.stringValue else { throw JSONValueError.unexpectedType }
    return string
}

private func transferUInt64(_ value: JSONValue?) throws -> UInt64 {
    guard let value, value != .null else { return 0 }
    return try value.integer(UInt64.self)
}

private func transferBigInt(_ value: JSONValue?) throws -> BigInt? {
    guard let value, value != .null else { return nil }
    return try value.integer()
}

private func transferAddress(_ value: JSONValue?) throws -> Address {
    guard let value, value != .null else { return .zero }
    guard let values = value.arrayValue else { throw JSONValueError.unexpectedType }
    // Go's fixed byte arrays zero-fill short inputs and ignore excess elements.
    var bytes = [UInt8](repeating: 0, count: 20)
    for (index, byte) in values.prefix(20).enumerated() {
        bytes[index] = try byte == .null ? 0 : byte.integer(UInt8.self)
    }
    return try Address(wireBytes: Data(bytes))
}

private func encodeTransferAddress(_ address: Address) -> JSONValue {
    .array(address.wireBytes.map { .number(JSONNumber(integer: BigInt($0))) })
}

private func encodeTransferBigInt(_ amount: BigInt?) -> JSONValue {
    amount.map { .number(JSONNumber(integer: $0)) } ?? .null
}
