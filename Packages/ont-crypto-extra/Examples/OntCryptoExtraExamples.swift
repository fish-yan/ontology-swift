import Foundation
import OntCryptoExtra
import OntSDK

public enum OntCryptoExtraExamples {
    /// Explicit context injection preserves native CryptoKit and secp256k1
    /// preference while filling the algorithms unavailable in the main package.
    public static func context() -> CryptoContext {
        CryptoContext(additionalProviders: [OpenSSLProvider()])
    }

    public static func p224Signer(privateBytes: Data) throws -> KeySigner {
        let key = try PrivateKey(rawRepresentation: privateBytes, descriptor: .p224, context: context())
        return KeySigner(privateKey: key, scheme: .sha224ECDSA)
    }

    public static func sm2Signer(privateBytes: Data) throws -> KeySigner {
        let key = try PrivateKey(rawRepresentation: privateBytes, descriptor: .sm2, context: context())
        return KeySigner(privateKey: key, scheme: .sm3SM2)
    }

    public static func publicHDChild(xpub: String, index: UInt32) throws -> HDPublicKey {
        // This is the Ontology P256 HD fork; hardened public children are rejected.
        try HDPublicKey(extendedPublicKey: xpub, context: context()).child(at: index)
    }

    public static func extendedCredentialService(sdk: OntologySDK, contract: Address) throws -> CredentialService {
        try sdk.credentials(at: contract, context: context())
    }
}
