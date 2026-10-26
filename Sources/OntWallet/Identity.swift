import Foundation
import OntCore
import OntCrypto

/// An encrypted identity document with value semantics. Editing produces a new
/// value; wallet services persist that value before publishing new actor state.
public struct Identity: Sendable {
    public let id: IdentityID
    public let label: String
    public let isLocked: Bool
    public let isDefault: Bool
    public let controllers: [ControllerData]
    public let scryptParameters: ScryptParameters
    public let jsonValue: JSONValue
    public var extra: JSONValue? { jsonValue.objectValue?.first { WalletJSONFields.fold($0.key) == "extra" }?.value }
    private let context: CryptoContext
    private static let metadataNames: Set<String> = ["ontid", "label", "lock", "isdefault", "controls", "extra"]

    public init(id: IdentityID, parameters: ScryptParameters? = nil, context: CryptoContext = CryptoContext()) throws {
        try self.init(
            jsonValue: .object([
                "ontid": .string(id.rawValue), "lock": .boolean(false), "isDefault": .boolean(false),
            ]), parameters: parameters, context: context)
    }

    public static func generate(parameters: ScryptParameters? = nil, context: CryptoContext = CryptoContext()) throws
        -> Self
    {
        try Self(id: IdentityID.generate(), parameters: parameters, context: context)
    }

    public init(json: Data, parameters: ScryptParameters? = nil, context: CryptoContext = CryptoContext()) throws {
        try self.init(jsonValue: JSONValue(json: json), parameters: parameters, context: context)
    }

    public init(jsonValue: JSONValue, parameters: ScryptParameters? = nil, context: CryptoContext = CryptoContext())
        throws
    {
        let fields = try WalletJSONFields(jsonValue, names: Self.metadataNames)
        let parameters = try parameters ?? ScryptParameters()
        var controllers: [ControllerData] = []
        if let controls = fields.known["controls"], controls != .null {
            guard let array = controls.arrayValue else { throw WalletError.invalidMetadata }
            controllers = try array.map { try ControllerData(jsonValue: $0, parameters: parameters, context: context) }
        }
        guard Set(controllers.map(\.id)).count == controllers.count else { throw WalletError.duplicateControllerID }
        guard Set(controllers.map(\.publicKey)).count == controllers.count else {
            throw WalletError.duplicateControllerKey
        }
        id = try IdentityID(fields.string("ontid", required: true))
        label = try fields.string("label")
        isLocked = try fields.boolean("lock")
        isDefault = try fields.boolean("isdefault")
        self.controllers = controllers
        scryptParameters = parameters
        self.jsonValue = jsonValue
        self.context = context
    }

    public func controllerData(id: String) throws -> ControllerData {
        guard let controller = controllers.first(where: { $0.id == id }) else { throw WalletError.controllerNotFound }
        return controller
    }

    public func controllerData(publicKey: PublicKey) throws -> ControllerData {
        guard let controller = controllers.first(where: { $0.publicKey == publicKey }) else {
            throw WalletError.controllerNotFound
        }
        return controller
    }

    /// Swift collection indices are zero based. Use goIndex for Go's 1-based API.
    public func controllerData(at index: Int) throws -> ControllerData {
        guard controllers.indices.contains(index) else { throw WalletError.indexOutOfRange }
        return controllers[index]
    }

    public func controllerData(goIndex: Int) throws -> ControllerData {
        guard goIndex > 0 else { throw WalletError.indexOutOfRange }
        return try controllerData(at: goIndex - 1)
    }

    public func adding(_ controller: ControllerData) throws -> Self {
        guard controller.scryptParameters == scryptParameters else { throw WalletError.scryptMismatch }
        guard !controllers.contains(where: { $0.id == controller.id }) else { throw WalletError.duplicateControllerID }
        guard !controllers.contains(where: { $0.publicKey == controller.publicKey }) else {
            throw WalletError.duplicateControllerKey
        }
        return try replacingControllers(controllers + [controller])
    }

    public func removingController(id: String) throws -> Self {
        _ = try controllerData(id: id)
        return try replacingControllers(controllers.filter { $0.id != id })
    }

    public func addingNewController(
        id: String, password: Data, descriptor: KeyDescriptor = .p256, scheme: SignatureScheme? = nil,
        limits: ScryptLimits? = nil
    ) throws -> (identity: Self, controller: Controller) {
        let data = try ControllerData.generate(
            id: id, descriptor: descriptor, scheme: scheme, password: password, parameters: scryptParameters,
            limits: limits, context: context)
        return try (adding(data), data.controller(password: password, limits: limits))
    }

    public func updating(label: String? = nil, isDefault: Bool? = nil, isLocked: Bool? = nil, extra: JSONValue? = nil)
        throws -> Self
    {
        var updates: [String: JSONValue] = [:]
        if let label { updates["label"] = .string(label) }
        if let isDefault { updates["isDefault"] = .boolean(isDefault) }
        if let isLocked { updates["lock"] = .boolean(isLocked) }
        if let extra { updates["extra"] = extra }
        let fields = try WalletJSONFields(jsonValue, names: Self.metadataNames)
        return try Self(jsonValue: fields.replacing(updates), parameters: scryptParameters, context: context)
    }

    public func replacingControllers(_ controllers: [ControllerData]) throws -> Self {
        guard controllers.allSatisfy({ $0.scryptParameters == scryptParameters }) else {
            throw WalletError.scryptMismatch
        }
        let fields = try WalletJSONFields(jsonValue, names: Self.metadataNames)
        return try Self(
            jsonValue: fields.replacing(["controls": .array(controllers.map(\.jsonValue))]),
            parameters: scryptParameters, context: context)
    }

    public func encoded() throws -> Data { try jsonValue.encoded() }
}
