import BigInt
import Foundation
import OntCore

/// Decodes notification data; producer-supplied party strings are preserved.
/// This does not authenticate the notification or validate its contract address.
public struct NativeTransferEvent: Sendable, Equatable {
    public let from: String
    public let to: String
    public let amount: BigInt
    public let format: NativeTransferFormat
    public var functionName: String { "transfer" }

    public var jsonValue: JSONValue {
        .object([
            "FuncName": .string(functionName), "From": .string(from), "To": .string(to),
            "Amount": .number(JSONNumber(integer: amount)),
        ])
    }

    public func encoded(limits: JSONLimits? = nil) throws -> Data {
        try jsonValue.encoded(limits: limits)
    }

    public init(notification: ContractNotification, format: NativeTransferFormat, maximumIntegerDigits: Int = 4096)
        throws
    {
        try self.init(states: notification.states, format: format, maximumIntegerDigits: maximumIntegerDigits)
    }

    public init(states: JSONValue, format: NativeTransferFormat, maximumIntegerDigits: Int = 4096) throws {
        guard (0...1024 * 1024).contains(maximumIntegerDigits) else { throw NativePayloadError.limitExceeded }
        guard case .array(let fields) = states,
            fields.count == 4 || (format == .v2 && fields.count == 5),
            fields[0] == .string("transfer"), let from = fields[1].stringValue, let to = fields[2].stringValue,
            case .number(let whole) = fields[3]
        else { throw NativePayloadError.unsupportedPayload }
        guard whole.rawValue.utf8.count <= maximumIntegerDigits else { throw NativePayloadError.limitExceeded }
        let amount: BigInt
        switch format {
        case .v1: amount = try BigInt(whole.integer(UInt64.self))
        case .v2:
            let whole = try whole.integer()
            if fields.count == 5 {
                guard case .number(let fraction) = fields[4] else { throw NativePayloadError.unsupportedPayload }
                guard fraction.rawValue.utf8.count <= maximumIntegerDigits else {
                    throw NativePayloadError.limitExceeded
                }
                amount = try whole * 1_000_000_000 + fraction.integer()
            } else {
                amount = whole
            }
        }
        self.from = from
        self.to = to
        self.amount = amount
        self.format = format
    }
}
