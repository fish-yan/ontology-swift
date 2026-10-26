import Foundation
import OntCore
import OntCrypto

/// Complete encrypted Go wallet exchange data. Parsing validates metadata but
/// does not claim password knowledge; wallet import can additionally decrypt
/// every selected account/controller before committing a snapshot.
public struct WalletDocument: Sendable {
    public static let defaultName = "MyWallet"
    public static let defaultVersion = "1.1"
    public let name: String
    public let version: String
    public let extra: String
    public let scryptParameters: ScryptParameters
    public let accounts: [AccountData]
    public let identities: [Identity]
    public let jsonValue: JSONValue
    private let context: CryptoContext
    private static let names: Set<String> = ["name", "version", "extra", "scrypt", "accounts", "identities"]

    public init(
        name: String = WalletDocument.defaultName, version: String = WalletDocument.defaultVersion,
        parameters: ScryptParameters? = nil, context: CryptoContext = CryptoContext()
    ) throws {
        let parameters = try parameters ?? ScryptParameters()
        let scrypt = try JSONValue(json: JSONEncoder().encode(parameters))
        try self.init(
            jsonValue: .object(["name": .string(name), "version": .string(version), "scrypt": scrypt]), context: context
        )
    }

    public init(json: Data, context: CryptoContext = CryptoContext()) throws {
        try self.init(jsonValue: JSONValue(json: json), context: context)
    }

    public init(jsonValue: JSONValue, context: CryptoContext = CryptoContext()) throws {
        let fields = try WalletJSONFields(jsonValue, names: Self.names)
        guard let scrypt = fields.known["scrypt"] else { throw WalletError.invalidMetadata }
        let parameters = try WalletJSONFields(scrypt, names: ["n", "r", "p", "dklen"])
        func integer(_ key: String) throws -> Int {
            guard let value = parameters.known[key] else { throw WalletError.invalidMetadata }
            return try value.integer(Int.self)
        }
        let scryptParameters = try ScryptParameters(
            n: integer("n"), r: integer("r"), p: integer("p"), derivedKeyLength: integer("dklen"))
        func array(_ key: String) throws -> [JSONValue] {
            guard let value = fields.known[key], value != .null else { return [] }
            guard let array = value.arrayValue else { throw WalletError.invalidMetadata }
            return array
        }
        let accounts = try array("accounts").map {
            try AccountData(jsonValue: $0, parameters: scryptParameters, context: context)
        }
        let identities = try array("identities").map {
            try Identity(jsonValue: $0, parameters: scryptParameters, context: context)
        }
        guard Set(accounts.map(\.address)).count == accounts.count else { throw WalletError.duplicateAccount }
        guard Set(identities.map(\.id)).count == identities.count else { throw WalletError.duplicateIdentity }
        let accountLabels = accounts.map(\.label).filter { !$0.isEmpty }
        let identityLabels = identities.map(\.label).filter { !$0.isEmpty }
        guard Set(accountLabels).count == accountLabels.count else { throw WalletError.duplicateAccountLabel }
        guard Set(identityLabels).count == identityLabels.count else { throw WalletError.duplicateIdentityLabel }
        guard accounts.filter(\.isDefault).count <= 1 else { throw WalletError.multipleDefaultAccounts }
        guard identities.filter(\.isDefault).count <= 1 else { throw WalletError.multipleDefaultIdentities }
        name = try fields.string("name")
        version = try fields.string("version")
        extra = try fields.string("extra")
        self.scryptParameters = scryptParameters
        self.accounts = accounts
        self.identities = identities
        self.jsonValue = jsonValue
        self.context = context
    }

    /// Go chooses the first entry when imported data has no explicit default.
    /// Queries preserve the original exchange flags; edits enforce this choice.
    public var defaultAccount: AccountData? { accounts.first(where: \.isDefault) ?? accounts.first }
    public var defaultIdentity: Identity? { identities.first(where: \.isDefault) ?? identities.first }

    public func account(address: Address) throws -> AccountData {
        guard let account = accounts.first(where: { $0.address == address }) else { throw WalletError.accountNotFound }
        return account
    }

    public func account(label: String) throws -> AccountData {
        guard !label.isEmpty, let account = accounts.first(where: { $0.label == label }) else {
            throw WalletError.accountNotFound
        }
        return account
    }

    public func account(goIndex: Int) throws -> AccountData {
        guard goIndex > 0, goIndex <= accounts.count else { throw WalletError.indexOutOfRange }
        return accounts[goIndex - 1]
    }

    public func identity(id: IdentityID) throws -> Identity {
        guard let identity = identities.first(where: { $0.id == id }) else { throw WalletError.identityNotFound }
        return identity
    }

    public func identity(label: String) throws -> Identity {
        guard !label.isEmpty, let identity = identities.first(where: { $0.label == label }) else {
            throw WalletError.identityNotFound
        }
        return identity
    }

    public func identity(goIndex: Int) throws -> Identity {
        guard goIndex > 0, goIndex <= identities.count else { throw WalletError.indexOutOfRange }
        return identities[goIndex - 1]
    }

    public func adding(_ account: AccountData) throws -> Self {
        guard account.scryptParameters == scryptParameters else { throw WalletError.scryptMismatch }
        if accounts.contains(where: { $0.address == account.address }) { return self }
        guard !account.isDefault || accounts.isEmpty else { throw WalletError.multipleDefaultAccounts }
        let account = try accounts.isEmpty ? account.updating(isDefault: true) : account
        return try replacing(accounts: accounts + [account])
    }

    public func adding(_ identity: Identity) throws -> Self {
        guard identity.scryptParameters == scryptParameters else { throw WalletError.scryptMismatch }
        guard !identities.contains(where: { $0.id == identity.id }) else { throw WalletError.duplicateIdentity }
        guard !identity.isDefault || identities.isEmpty else { throw WalletError.multipleDefaultIdentities }
        let identity = try identities.isEmpty ? identity.updating(isDefault: true) : identity
        return try replacing(identities: identities + [identity])
    }

    public func removingAccount(address: Address) throws -> Self {
        _ = try account(address: address)
        guard defaultAccount?.address != address else { throw WalletError.cannotDeleteDefault }
        return try replacing(accounts: accounts.filter { $0.address != address })
    }

    public func removingIdentity(id: IdentityID) throws -> Self {
        _ = try identity(id: id)
        guard defaultIdentity?.id != id else { throw WalletError.cannotDeleteDefault }
        return try replacing(identities: identities.filter { $0.id != id })
    }

    public func settingDefaultAccount(address: Address) throws -> Self {
        _ = try account(address: address)
        return try replacing(accounts: accounts.map { try $0.updating(isDefault: $0.address == address) })
    }

    public func settingDefaultIdentity(id: IdentityID) throws -> Self {
        _ = try identity(id: id)
        return try replacing(identities: identities.map { try $0.updating(isDefault: $0.id == id) })
    }

    public func updatingAccount(
        address: Address, label: String? = nil, isLocked: Bool? = nil, scheme: SignatureScheme? = nil
    ) throws -> Self {
        let original = try account(address: address)
        if let scheme, !original.publicKey.descriptor.canSign(with: scheme) { throw CryptoError.incompatibleScheme }
        return try replacing(
            accounts: accounts.map { data in
                guard data.address == address else { return data }
                return try data.updating(label: label, isLocked: isLocked, scheme: scheme)
            })
    }

    public func updatingIdentity(id: IdentityID, label: String? = nil, isLocked: Bool? = nil) throws -> Self {
        _ = try identity(id: id)
        return try replacing(
            identities: identities.map { data in
                guard data.id == id else { return data }
                return try data.updating(label: label, isLocked: isLocked)
            })
    }

    public func replacing(accounts: [AccountData]? = nil, identities: [Identity]? = nil) throws -> Self {
        var updates: [String: JSONValue] = [:]
        if let accounts {
            guard accounts.allSatisfy({ $0.scryptParameters == scryptParameters }) else {
                throw WalletError.scryptMismatch
            }
            updates["accounts"] = .array(accounts.map(\.jsonValue))
        }
        if let identities {
            guard identities.allSatisfy({ $0.scryptParameters == scryptParameters }) else {
                throw WalletError.scryptMismatch
            }
            updates["identities"] = .array(identities.map(\.jsonValue))
        }
        return try Self(jsonValue: WalletJSONFields(jsonValue, names: Self.names).replacing(updates), context: context)
    }

    public func updating(name: String? = nil, extra: String? = nil) throws -> Self {
        var updates: [String: JSONValue] = [:]
        if let name { updates["name"] = .string(name) }
        if let extra { updates["extra"] = .string(extra) }
        return try Self(jsonValue: WalletJSONFields(jsonValue, names: Self.names).replacing(updates), context: context)
    }

    public func encoded() throws -> Data { try jsonValue.encoded() }

    /// Passwords are transient validation inputs, never serialized or retained.
    public func validate(passwords: WalletImportPasswords, limits: ScryptLimits? = nil) throws {
        guard Set(passwords.accounts.keys) == Set(accounts.map(\.address)),
            Set(passwords.controllers.keys) == Set(identities.filter { !$0.controllers.isEmpty }.map(\.id))
        else { throw WalletError.passwordCountMismatch }
        for account in accounts {
            guard let password = passwords.accounts[account.address] else { throw WalletError.passwordCountMismatch }
            _ = try account.account(password: password, limits: limits)
        }
        for identity in identities where !identity.controllers.isEmpty {
            guard let controllerPasswords = passwords.controllers[identity.id],
                Set(controllerPasswords.keys) == Set(identity.controllers.map(\.id))
            else { throw WalletError.passwordCountMismatch }
            for controller in identity.controllers {
                guard let password = controllerPasswords[controller.id] else { throw WalletError.passwordCountMismatch }
                _ = try controller.controller(password: password, limits: limits)
            }
        }
    }
}
