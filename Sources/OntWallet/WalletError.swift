import Foundation
import OntCore

public enum WalletError: Error, Equatable, Sendable {
    case invalidMetadata
    case emptyControllerID
    case duplicateControllerID
    case duplicateControllerKey
    case controllerNotFound
    case indexOutOfRange
    case scryptMismatch
    case duplicateAccount
    case duplicateAccountLabel
    case duplicateIdentity
    case duplicateIdentityLabel
    case multipleDefaultAccounts
    case multipleDefaultIdentities
    case accountNotFound
    case identityNotFound
    case cannotDeleteDefault
    case walletClosed
    case passwordCountMismatch
}

/// Go JSON field folding, rejecting ambiguous aliases rather than depending on
/// map iteration order. Unknown fields remain in the original JSON value.
struct WalletJSONFields {
    let original: [String: JSONValue]
    let known: [String: JSONValue]

    init(_ value: JSONValue, names: Set<String>) throws {
        guard let original = value.objectValue else { throw WalletError.invalidMetadata }
        var known: [String: JSONValue] = [:]
        for (name, value) in original {
            let key = Self.fold(name)
            guard names.contains(key) else { continue }
            guard known[key] == nil else { throw WalletError.invalidMetadata }
            known[key] = value
        }
        self.original = original
        self.known = known
    }

    static func fold(_ key: String) -> String {
        key.replacingOccurrences(of: "ſ", with: "s").replacingOccurrences(of: "K", with: "k").lowercased()
    }

    func string(_ name: String, required: Bool = false) throws -> String {
        guard let value = known[name], value != .null else {
            guard !required else { throw WalletError.invalidMetadata }
            return ""
        }
        guard let string = value.stringValue else { throw WalletError.invalidMetadata }
        return string
    }

    func boolean(_ name: String) throws -> Bool {
        guard let value = known[name], value != .null else { return false }
        guard case .boolean(let result) = value else { throw WalletError.invalidMetadata }
        return result
    }

    func replacing(_ updates: [String: JSONValue]) -> JSONValue {
        let replacedNames = Set(updates.keys.map(Self.fold))
        var result = original.filter { !replacedNames.contains(Self.fold($0.key)) }
        result.merge(updates) { _, new in new }
        return .object(result)
    }
}
