import Foundation
import OntCore
import OntCrypto

/// Go-compatible encrypted controller, retaining unknown fields without
/// retaining passwords or decrypted private keys.
public struct ControllerData: Sendable, CustomReflectable {
    public let id: String
    public let publicKey: PublicKey
    public let scheme: SignatureScheme
    public let protectedKey: ProtectedKey
    public private(set) var scryptParameters: ScryptParameters
    public let jsonValue: JSONValue
    private let context: CryptoContext
    private static let metadataNames: Set<String> = ["id", "publickey", "signaturescheme"]

    public init(json: Data, parameters: ScryptParameters? = nil, context: CryptoContext = CryptoContext()) throws {
        try self.init(jsonValue: JSONValue(json: json), parameters: parameters, context: context)
    }

    public init(jsonValue: JSONValue, parameters: ScryptParameters? = nil, context: CryptoContext = CryptoContext())
        throws
    {
        let fields = try WalletJSONFields(jsonValue, names: Self.metadataNames)
        let id = try fields.string("id", required: true)
        guard !id.isEmpty else { throw WalletError.emptyControllerID }
        let publicKey = try PublicKey(
            serialized: Hex.decode(fields.string("publickey", required: true)), context: context)
        let scheme = try SignatureScheme(goName: fields.string("signaturescheme", required: true))
        let protected = fields.original.filter { !Self.metadataNames.contains(WalletJSONFields.fold($0.key)) }
        let protectedKey = try ProtectedKey(jsonValue: .object(protected))
        guard publicKey.descriptor == protectedKey.descriptor,
            publicKey.descriptor.canSign(with: scheme),
            try publicKey.address().base58 == protectedKey.address
        else { throw WalletError.invalidMetadata }
        self.id = id
        self.publicKey = publicKey
        self.scheme = scheme
        self.protectedKey = protectedKey
        scryptParameters = try parameters ?? ScryptParameters()
        self.jsonValue = jsonValue
        self.context = context
    }

    public init(
        id: String, publicKey: PublicKey, protectedKey: ProtectedKey, scheme: SignatureScheme,
        parameters: ScryptParameters? = nil, context: CryptoContext = CryptoContext()
    ) throws {
        var fields = protectedKey.jsonValue.objectValue ?? [:]
        fields = fields.filter { !Self.metadataNames.contains(WalletJSONFields.fold($0.key)) }
        fields["id"] = .string(id)
        fields["publicKey"] = .string(Hex.encode(publicKey.serialized))
        fields["signatureScheme"] = .string(scheme.goName)
        try self.init(jsonValue: .object(fields), parameters: parameters, context: context)
    }

    public init(
        protecting controller: Controller, password: Data, parameters: ScryptParameters? = nil,
        limits: ScryptLimits? = nil, context: CryptoContext = CryptoContext()
    ) throws {
        let parameters = try parameters ?? ScryptParameters()
        let protected = try ProtectedKey.encrypt(
            controller.exportPrivateKey(), password: password, parameters: parameters, limits: limits)
        var fields = protected.jsonValue.objectValue ?? [:]
        fields["id"] = .string(controller.id)
        fields["publicKey"] = .string(Hex.encode(controller.publicKey.serialized))
        fields["signatureScheme"] = .string(controller.scheme.goName)
        try self.init(jsonValue: .object(fields), parameters: parameters, context: context)
    }

    public static func generate(
        id: String, descriptor: KeyDescriptor = .p256, scheme: SignatureScheme? = nil,
        password: Data, parameters: ScryptParameters? = nil, limits: ScryptLimits? = nil,
        context: CryptoContext = CryptoContext()
    ) throws -> Self {
        guard !id.isEmpty else { throw WalletError.emptyControllerID }
        guard !password.isEmpty else { throw CryptoError.invalidPassword }
        let scheme = scheme ?? descriptor.defaultScheme
        guard descriptor.supportsAccountCreation, scheme.supportsAccountCreation(algorithm: descriptor.algorithm) else {
            throw CryptoError.incompatibleScheme
        }
        let controller = try Controller(
            id: id, privateKey: PrivateKey.generate(descriptor: descriptor, context: context), scheme: scheme)
        return try Self(
            protecting: controller, password: password, parameters: parameters, limits: limits, context: context)
    }

    public func controller(password: Data, limits: ScryptLimits? = nil) throws -> Controller {
        let key = try protectedKey.decrypt(
            password: password, parameters: scryptParameters, limits: limits, context: context)
        guard key.publicKey == publicKey, try key.publicKey.address().base58 == protectedKey.address else {
            throw WalletError.invalidMetadata
        }
        return try Controller(id: id, privateKey: key, scheme: scheme)
    }

    public func withScryptParameters(_ parameters: ScryptParameters) -> Self {
        var copy = self
        copy.scryptParameters = parameters
        return copy
    }

    public func replacingProtectedKey(_ replacement: ProtectedKey) throws -> Self {
        let names: Set<String> = ["address", "enc-alg", "key", "algorithm", "salt", "hash", "parameters"]
        var fields = jsonValue.objectValue ?? [:]
        fields = fields.filter { !names.contains(WalletJSONFields.fold($0.key)) }
        for (name, value) in replacement.jsonValue.objectValue ?? [:]
        where !Self.metadataNames.contains(WalletJSONFields.fold(name)) { fields[name] = value }
        return try Self(jsonValue: .object(fields), parameters: scryptParameters, context: context)
    }

    public func reencrypted(
        oldPassword: Data, newPassword: Data, newParameters: ScryptParameters? = nil, limits: ScryptLimits? = nil
    ) throws -> Self {
        let controller = try controller(password: oldPassword, limits: limits)
        let parameters = newParameters ?? scryptParameters
        let replacement = try ProtectedKey.encrypt(
            controller.exportPrivateKey(), password: newPassword, address: protectedKey.address,
            parameters: parameters, limits: limits)
        var fields = protectedKey.jsonValue.objectValue ?? [:]
        let previousParameters =
            fields.first { WalletJSONFields.fold($0.key) == "parameters" }?.value.objectValue ?? [:]
        let names: Set<String> = ["address", "enc-alg", "key", "algorithm", "salt", "parameters"]
        fields = fields.filter { !names.contains(WalletJSONFields.fold($0.key)) }
        fields.merge(replacement.jsonValue.objectValue ?? [:]) { _, new in new }
        var keyParameters = previousParameters
        keyParameters.merge(fields["parameters"]?.objectValue ?? [:]) { _, new in new }
        fields["parameters"] = .object(keyParameters)
        return try replacingProtectedKey(ProtectedKey(jsonValue: .object(fields))).withScryptParameters(parameters)
    }

    public func encoded() throws -> Data { try jsonValue.encoded() }
    public var customMirror: Mirror { Mirror(self, children: ["id": id, "publicKey": publicKey, "scheme": scheme]) }
}
