import Foundation
import OntCrypto

/// Explicitly owned software controller. TransactionSigner does not require
/// clients using external signing services to export a private key.
public struct Controller: TransactionSigner, CustomReflectable {
    public let id: String
    public let publicKey: PublicKey
    public let scheme: SignatureScheme
    private let account: Account

    public init(id: String, privateKey: PrivateKey, scheme: SignatureScheme? = nil) throws {
        guard !id.isEmpty else { throw WalletError.emptyControllerID }
        try self.init(id: id, account: Account(privateKey: privateKey, scheme: scheme))
    }

    init(id: String, account: Account) throws {
        guard !id.isEmpty else { throw WalletError.emptyControllerID }
        self.id = id
        self.account = account
        publicKey = account.publicKey
        scheme = account.scheme
    }

    public func signature(for input: SigningInput) throws -> Signature { try account.signature(for: input) }
    public func sign(_ input: SigningInput) async throws -> Signature { try await account.sign(input) }
    public func exportPrivateKey() -> PrivateKey { account.exportPrivateKey() }
    public func makeSigner() -> KeySigner { account.makeSigner() }
    public var customMirror: Mirror { Mirror(self, children: ["id": id, "publicKey": publicKey, "scheme": scheme]) }
}
