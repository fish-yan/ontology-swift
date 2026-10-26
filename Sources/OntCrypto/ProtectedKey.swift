import CryptoKit
import CryptoSwift
import Foundation
import OntCore
import Security

/// Go encrypted-key exchange data. Unknown fields remain in jsonValue.
/// This value performs no persistence and does not retain passwords/plaintext keys.
public struct ProtectedKey: Sendable, Equatable {
    public let address: String
    public let encryptionAlgorithm: String
    public let ciphertext: Data
    public let salt: Data
    public let descriptor: KeyDescriptor
    public let jsonValue: JSONValue

    public init(json: Data) throws { try self.init(jsonValue: JSONValue(json: json)) }

    public init(jsonValue: JSONValue) throws {
        let fields = try Self.fields(jsonValue)
        guard
            let address = fields["address"]?.stringValue,
            let encryption = fields["enc-alg"]?.stringValue,
            let algorithm = fields["algorithm"]?.stringValue,
            let encoded = fields["key"]?.stringValue,
            encoded.utf8.count <= 1024,
            let ciphertext = Self.base64(encoded), ciphertext.count <= 256,
            address.utf8.count <= 1024
        else { throw CryptoError.invalidProtectedKey }
        if let value = fields["hash"], value != .null, value.stringValue == nil {
            throw CryptoError.invalidProtectedKey
        }
        if let value = fields["parameters"], value != .null {
            guard let parameters = value.objectValue,
                parameters.values.allSatisfy({ $0 == .null || $0.stringValue != nil })
            else { throw CryptoError.invalidProtectedKey }
        }
        let suppliedSalt: Data?
        if let value = fields["salt"], value != .null {
            guard let text = value.stringValue, text.utf8.count <= 4096, let decoded = Self.base64(text) else {
                throw CryptoError.invalidProtectedKey
            }
            suppliedSalt = decoded
        } else {
            suppliedSalt = nil
        }
        let descriptor: KeyDescriptor
        switch algorithm {
        case "Ed25519": descriptor = .ed25519
        case "ECDSA", "SM2":
            let curveName = fields["parameters"]?.objectValue?["curve"]?.stringValue ?? ""
            let curve: KeyCurve
            switch curveName.uppercased() {
            case "P-224": curve = .p224
            case "P-256": curve = .p256
            case "P-384": curve = .p384
            case "P-521": curve = .p521
            case "SM2P256V1": curve = .sm2
            case "SECP256K1", "": curve = .secp256k1
            default: throw CryptoError.invalidProtectedKey
            }
            descriptor = try KeyDescriptor(algorithm: algorithm == "ECDSA" ? .ecdsa : .sm2, curve: curve)
        default: throw CryptoError.invalidProtectedKey
        }
        let salt: Data
        switch encryption {
        case "aes-256-gcm":
            guard let decoded = suppliedSalt,
                !decoded.isEmpty, decoded.count <= 1024, ciphertext.count >= 17
            else { throw CryptoError.invalidProtectedKey }
            salt = decoded
        case "aes-256-ctr":
            guard !ciphertext.isEmpty else { throw CryptoError.invalidProtectedKey }
            salt = Data(Hashing.doubleSHA256(Data(address.utf8)).wireBytes.prefix(4))
        default: throw CryptoError.invalidProtectedKey
        }
        self.address = address
        encryptionAlgorithm = encryption
        self.ciphertext = ciphertext
        self.salt = salt
        self.descriptor = descriptor
        self.jsonValue = jsonValue
    }

    public static func encrypt(
        _ key: PrivateKey, password: Data, address: String? = nil,
        parameters: ScryptParameters? = nil, limits: ScryptLimits? = nil
    ) throws -> Self {
        var salt = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, salt.count, &salt) == errSecSuccess else {
            throw CryptoError.backendFailure
        }
        return try encrypt(
            key, password: password, address: address ?? key.publicKey.address().base58,
            parameters: parameters ?? ScryptParameters(), salt: Data(salt), limits: limits)
    }

    // Fixed salt is intentionally internal, only available to deterministic tests.
    static func encrypt(
        _ key: PrivateKey, password: Data, address: String,
        parameters: ScryptParameters, salt: Data, limits: ScryptLimits? = nil
    ) throws -> Self {
        guard !password.isEmpty else { throw CryptoError.invalidPassword }
        guard key.descriptor.algorithm != .ethereum else { throw CryptoError.unsupportedKey }
        guard salt.count == 16, address.utf8.count <= 1024 else { throw CryptoError.invalidProtectedKey }
        let derived = try parameters.deriveKey(password: password, salt: salt, limits: limits)
        let plaintext: Data
        if key.descriptor == .ed25519 {
            plaintext = key.exportRawRepresentation() + key.publicKey.rawRepresentation
        } else {
            plaintext = Data(key.exportRawRepresentation().drop(while: { $0 == 0 }))
        }
        let nonce = try AES.GCM.Nonce(data: derived.prefix(12))
        let sealed = try AES.GCM.seal(
            plaintext, using: SymmetricKey(data: derived.suffix(32)),
            nonce: nonce, authenticating: Data(address.utf8))
        var fields: [String: JSONValue] = [
            "address": .string(address), "enc-alg": .string("aes-256-gcm"),
            "key": .string((sealed.ciphertext + sealed.tag).base64EncodedString()),
            "salt": .string(salt.base64EncodedString()),
            "algorithm": .string(
                key.descriptor.algorithm == .eddsa ? "Ed25519" : key.descriptor.algorithm == .sm2 ? "SM2" : "ECDSA"),
        ]
        if key.descriptor.algorithm != .eddsa {
            fields["parameters"] = .object(["curve": .string(Self.curveName(key.descriptor.curve))])
        }
        return try Self(jsonValue: .object(fields))
    }

    public func decrypt(
        password: Data, parameters: ScryptParameters? = nil,
        limits: ScryptLimits? = nil, context: CryptoContext = CryptoContext()
    ) throws -> PrivateKey {
        guard !password.isEmpty else { throw CryptoError.invalidPassword }
        let derived = try (parameters ?? ScryptParameters()).deriveKey(password: password, salt: salt, limits: limits)
        let plaintext: Data
        if encryptionAlgorithm == "aes-256-gcm" {
            do {
                let box = try AES.GCM.SealedBox(
                    nonce: AES.GCM.Nonce(data: derived.prefix(12)),
                    ciphertext: ciphertext.dropLast(16), tag: ciphertext.suffix(16))
                plaintext = try AES.GCM.open(
                    box, using: SymmetricKey(data: derived.suffix(32)), authenticating: Data(address.utf8))
            } catch { throw CryptoError.decryptionFailed }
        } else {
            plaintext = Data(
                try CryptoSwift.AES(
                    key: Array(derived.suffix(32)),
                    blockMode: CTR(iv: Array(derived.prefix(16))), padding: .noPadding
                ).decrypt(Array(ciphertext)))
        }
        let key: PrivateKey
        do {
            if descriptor == .ed25519 {
                guard plaintext.count == 64 else { throw CryptoError.invalidPrivateKey }
                key = try PrivateKey(
                    rawRepresentation: Data(plaintext.prefix(32)), descriptor: descriptor, context: context)
                guard key.publicKey.rawRepresentation == plaintext.suffix(32) else {
                    throw CryptoError.invalidPrivateKey
                }
            } else {
                guard !plaintext.isEmpty, plaintext.count <= descriptor.curve.scalarByteCount else {
                    throw CryptoError.invalidPrivateKey
                }
                let padded = Data(repeating: 0, count: descriptor.curve.scalarByteCount - plaintext.count) + plaintext
                key = try PrivateKey(rawRepresentation: padded, descriptor: descriptor, context: context)
            }
        } catch CryptoError.unsupportedKey { throw CryptoError.unsupportedKey } catch {
            throw CryptoError.decryptionFailed
        }
        if encryptionAlgorithm == "aes-256-ctr", try key.publicKey.address().base58 != address {
            throw CryptoError.decryptionFailed
        }
        return key
    }

    public func reencrypted(
        oldPassword: Data, newPassword: Data,
        oldParameters: ScryptParameters? = nil, newParameters: ScryptParameters? = nil,
        limits: ScryptLimits? = nil, context: CryptoContext = CryptoContext()
    ) throws -> Self {
        let key = try decrypt(password: oldPassword, parameters: oldParameters, limits: limits, context: context)
        let replacement = try Self.encrypt(
            key, password: newPassword, address: address, parameters: newParameters, limits: limits)
        return try replacingEncryptionFields(with: replacement)
    }

    func replacingEncryptionFields(with replacement: ProtectedKey) throws -> Self {
        var fields = jsonValue.objectValue ?? [:]
        let previousKeyParameters = try Self.fields(jsonValue)["parameters"]?.objectValue ?? [:]
        for name in fields.keys
        where ["address", "enc-alg", "key", "algorithm", "salt", "parameters"].contains(Self.fold(name)) {
            fields.removeValue(forKey: name)
        }
        for (name, value) in replacement.jsonValue.objectValue ?? [:] { fields[name] = value }
        var parameters = previousKeyParameters
        for (name, value) in fields["parameters"]?.objectValue ?? [:] { parameters[name] = value }
        if !parameters.isEmpty {
            fields["parameters"] = .object(parameters)
        }
        return try Self(jsonValue: .object(fields))
    }

    public func encoded() throws -> Data { try jsonValue.encoded() }

    private static func base64(_ string: String) -> Data? {
        Data(base64Encoded: string.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: ""))
    }
    private static func fold(_ name: String) -> String {
        name.replacingOccurrences(of: "ſ", with: "s").replacingOccurrences(of: "K", with: "k").lowercased()
    }
    private static func fields(_ json: JSONValue) throws -> [String: JSONValue] {
        guard let object = json.objectValue else { throw CryptoError.invalidProtectedKey }
        var result: [String: JSONValue] = [:]
        for (name, value) in object {
            let canonical = fold(name)
            guard ["address", "enc-alg", "key", "algorithm", "salt", "hash", "parameters"].contains(canonical) else {
                continue
            }
            guard result[canonical] == nil else { throw CryptoError.invalidProtectedKey }
            result[canonical] = value
        }
        return result
    }
    private static func curveName(_ curve: KeyCurve) -> String {
        switch curve {
        case .p224: "P-224"
        case .p256: "P-256"
        case .p384: "P-384"
        case .p521: "P-521"
        case .secp256k1: "secp256k1"
        case .sm2: "sm2p256v1"
        case .ed25519: ""
        }
    }
}
