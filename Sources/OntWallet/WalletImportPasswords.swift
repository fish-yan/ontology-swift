import Foundation
import OntCore

/// Explicit transient passwords for validating an imported wallet. Metadata-only
/// import is also available, but cannot authenticate encrypted payloads.
public struct WalletImportPasswords: Sendable, CustomReflectable {
    public let accounts: [Address: Data]
    public let controllers: [IdentityID: [String: Data]]

    public init(accounts: [Address: Data] = [:], controllers: [IdentityID: [String: Data]] = [:]) {
        self.accounts = accounts
        self.controllers = controllers
    }

    public var customMirror: Mirror {
        Mirror(self, children: ["accountCount": accounts.count, "identityCount": controllers.count])
    }
}
