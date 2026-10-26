import Foundation
import OntCore

/// Encrypted account exchange data. Copies use Swift value semantics, including
/// unknown metadata; no password or decrypted account is retained.
public struct AccountData: Sendable, CustomReflectable {
    public let protectedKey: ProtectedKey
    public let publicKey: PublicKey
    public let address: Address
    public let scheme: SignatureScheme
    public let label: String
    public let isDefault: Bool
    public let isLocked: Bool
    public private(set) var scryptParameters: ScryptParameters
    public let jsonValue: JSONValue
    private let context: CryptoContext

    public init(
        json: Data, parameters: ScryptParameters? = nil,
        context: CryptoContext = CryptoContext()
    ) throws {
        try self.init(jsonValue: JSONValue(json: json), parameters: parameters, context: context)
    }

    public init(
        jsonValue: JSONValue, parameters: ScryptParameters? = nil,
        context: CryptoContext = CryptoContext()
    ) throws {
        guard var object = jsonValue.objectValue else { throw CryptoError.invalidAccountMetadata }
        var metadata: [String: JSONValue] = [:]
        for (name, value) in object {
            let folded = Self.fold(name)
            guard Self.metadataNames.contains(folded) else { continue }
            guard metadata[folded] == nil else { throw CryptoError.invalidAccountMetadata }
            metadata[folded] = value
            object.removeValue(forKey: name)
        }
        guard let publicHex = metadata["publickey"]?.stringValue,
            let schemeName = metadata["signaturescheme"]?.stringValue
        else { throw CryptoError.invalidAccountMetadata }
        let protectedKey = try ProtectedKey(jsonValue: .object(object))
        let publicKey = try PublicKey(serialized: Hex.decode(publicHex), context: context)
        let scheme = try SignatureScheme(goName: schemeName)
        let address = try publicKey.address()
        guard publicKey.descriptor == protectedKey.descriptor,
            publicKey.descriptor.canSign(with: scheme),
            address.base58 == protectedKey.address
        else { throw CryptoError.invalidAccountMetadata }
        self.protectedKey = protectedKey
        self.publicKey = publicKey
        self.address = address
        self.scheme = scheme
        label = try Self.string(metadata["label"])
        isDefault = try Self.boolean(metadata["isdefault"])
        isLocked = try Self.boolean(metadata["lock"])
        scryptParameters = try parameters ?? ScryptParameters()
        self.jsonValue = jsonValue
        self.context = context
    }

    public init(
        protecting account: Account, password: Data, label: String = "", isDefault: Bool = false,
        isLocked: Bool = false, parameters: ScryptParameters? = nil, limits: ScryptLimits? = nil,
        context: CryptoContext = CryptoContext()
    ) throws {
        let parameters = try parameters ?? ScryptParameters()
        let protected = try ProtectedKey.encrypt(
            account.exportPrivateKey(), password: password,
            parameters: parameters, limits: limits)
        var fields = protected.jsonValue.objectValue ?? [:]
        fields["publicKey"] = .string(Hex.encode(account.publicKey.serialized))
        fields["signatureScheme"] = .string(account.scheme.goName)
        fields["label"] = .string(label)
        fields["isDefault"] = .boolean(isDefault)
        fields["lock"] = .boolean(isLocked)
        try self.init(jsonValue: .object(fields), parameters: parameters, context: context)
    }

    public static func generate(
        descriptor: KeyDescriptor = .p256, scheme: SignatureScheme? = nil,
        password: Data, parameters: ScryptParameters? = nil, limits: ScryptLimits? = nil,
        context: CryptoContext = CryptoContext()
    ) throws -> Self {
        guard !password.isEmpty else { throw CryptoError.invalidPassword }
        let scheme = scheme ?? descriptor.defaultScheme
        guard descriptor.supportsAccountCreation, scheme.supportsAccountCreation(algorithm: descriptor.algorithm) else {
            throw CryptoError.incompatibleScheme
        }
        let account = try Account(
            privateKey: PrivateKey.generate(descriptor: descriptor, context: context), scheme: scheme)
        return try Self(
            protecting: account, password: password, parameters: parameters, limits: limits, context: context)
    }

    public func account(password: Data, limits: ScryptLimits? = nil) throws -> Account {
        let key = try protectedKey.decrypt(
            password: password, parameters: scryptParameters, limits: limits, context: context)
        guard key.publicKey == publicKey, try key.publicKey.address().base58 == protectedKey.address else {
            throw CryptoError.invalidAccountMetadata
        }
        return try Account(privateKey: key, scheme: scheme)
    }

    public func withScryptParameters(_ parameters: ScryptParameters) -> Self {
        var copy = self
        copy.scryptParameters = parameters
        return copy
    }

    public func replacingProtectedKey(_ replacement: ProtectedKey) throws -> Self {
        var fields = jsonValue.objectValue ?? [:]
        let names: Set<String> = ["address", "enc-alg", "key", "algorithm", "salt", "hash", "parameters"]
        for name in fields.keys where names.contains(Self.fold(name)) { fields.removeValue(forKey: name) }
        for (name, value) in replacement.jsonValue.objectValue ?? [:]
        where !Self.metadataNames.contains(Self.fold(name)) { fields[name] = value }
        return try Self(jsonValue: .object(fields), parameters: scryptParameters, context: context)
    }

    public func updating(
        label: String? = nil, isDefault: Bool? = nil, isLocked: Bool? = nil,
        scheme: SignatureScheme? = nil
    ) throws -> Self {
        var fields = jsonValue.objectValue ?? [:]
        for name in fields.keys where Self.metadataNames.contains(Self.fold(name)) { fields.removeValue(forKey: name) }
        fields["publicKey"] = .string(Hex.encode(publicKey.serialized))
        fields["signatureScheme"] = .string((scheme ?? self.scheme).goName)
        fields["label"] = .string(label ?? self.label)
        fields["isDefault"] = .boolean(isDefault ?? self.isDefault)
        fields["lock"] = .boolean(isLocked ?? self.isLocked)
        return try Self(jsonValue: .object(fields), parameters: scryptParameters, context: context)
    }

    public func reencrypted(
        oldPassword: Data, newPassword: Data, newParameters: ScryptParameters? = nil,
        limits: ScryptLimits? = nil
    ) throws -> Self {
        let account = try account(password: oldPassword, limits: limits)
        let newParameters = try newParameters ?? ScryptParameters()
        let replacement = try ProtectedKey.encrypt(
            account.exportPrivateKey(), password: newPassword,
            address: protectedKey.address, parameters: newParameters, limits: limits)
        let key = try protectedKey.replacingEncryptionFields(with: replacement)
        return try replacingProtectedKey(key).withScryptParameters(newParameters)
    }

    public func encoded() throws -> Data { try jsonValue.encoded() }
    public var customMirror: Mirror { Mirror(self, children: ["publicKey": publicKey, "scheme": scheme]) }

    private static let metadataNames: Set<String> = ["publickey", "signaturescheme", "label", "isdefault", "lock"]
    private static func fold(_ key: String) -> String {
        key.replacingOccurrences(of: "ſ", with: "s").replacingOccurrences(of: "K", with: "k").lowercased()
    }
    private static func string(_ value: JSONValue?) throws -> String {
        guard let value, value != .null else { return "" }
        guard let string = value.stringValue else { throw CryptoError.invalidAccountMetadata }
        return string
    }
    private static func boolean(_ value: JSONValue?) throws -> Bool {
        guard let value, value != .null else { return false }
        guard case .boolean(let flag) = value else { throw CryptoError.invalidAccountMetadata }
        return flag
    }
}
