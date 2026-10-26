import Foundation

/// A signer exposes identity and signatures, never mandatory private-key access.
/// Implementations can keep keys in hardware or an external signing service.
public protocol TransactionSigner: Sendable {
    var publicKey: PublicKey { get async throws }
    var scheme: SignatureScheme { get async throws }
    func sign(_ input: SigningInput) async throws -> Signature
}

/// An explicitly owned in-memory key signer. Wallet storage does not implicitly
/// create or cache one of these actors.
public actor KeySigner: TransactionSigner {
    public let publicKey: PublicKey
    public let scheme: SignatureScheme
    private let key: PrivateKey

    public init(privateKey: PrivateKey, scheme: SignatureScheme? = nil) {
        key = privateKey
        publicKey = privateKey.publicKey
        self.scheme = scheme ?? privateKey.descriptor.defaultScheme
    }

    public func sign(_ input: SigningInput) async throws -> Signature {
        try Task.checkCancellation()
        let signature = try key.sign(input, scheme: scheme)
        try Task.checkCancellation()
        return signature
    }
}
