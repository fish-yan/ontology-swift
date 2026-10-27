import Foundation
import OntCore

public struct CredentialStatusType: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let attestContract = Self(rawValue: "AttestContract")
}
public struct CredentialProofPurpose: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let assertionMethod = Self(rawValue: "assertionMethod")
}
public enum CredentialProtocol {
    public static let uuidPrefix = "urn:uuid:"
    public static let defaultContexts = [
        "https://www.w3.org/2018/credentials/v1", "https://ontid.ont.io/credentials/v1",
    ]
    public static let defaultCredentialTypes = ["VerifiableCredential"]
    public static let defaultPresentationTypes = ["VerifiablePresentation"]
    public static let jwtHeaderType = "JWT"
    public static let jwtSignTypes = [
        "EcdsaSecp224r1VerificationKey2019": "ES224", "EcdsaSecp256r1VerificationKey2019": "ES256",
        "EcdsaSecp384r1VerificationKey2019": "ES384", "EcdsaSecp521r1VerificationKey2019": "ES512",
        "EcdsaSecp256k1VerificationKey2019": "ES256K", "Ed25519VerificationKey2018": "EdDSA",
        "SM2VerificationKey2019": "SM",
    ]
    public static let jsonSignTypes = Dictionary(uniqueKeysWithValues: jwtSignTypes.map { ($0.value, $0.key) })
}
