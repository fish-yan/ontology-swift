import Foundation
import OntClient
import OntCore
import OntCredentials
import OntCrypto
import OntCryptoExtra
import Testing

@Test func credentialServiceExtraSignaturesAndCreationMatchGoAcrossAllSupportedSchemes() async throws {
    try await verifyCredentialSigningCorpus(
        group: "extra", context: CryptoContext(additionalProviders: [OpenSSLProvider()]),
        environment: "ONT_CREDENTIAL_SIGNATURES_EXTRA")
}

private actor NativePublicKeyExtraSigner: TransactionSigner {
    let publicKey: PublicKey
    let scheme = SignatureScheme.ripemd160ECDSA
    private let key: PrivateKey
    init(key: PrivateKey) throws {
        self.key = key
        // Hardware or remote signers may expose a normally imported P256 key.
        publicKey = try PublicKey(serialized: key.publicKey.serialized)
    }
    func sign(_ input: SigningInput) throws -> Signature { try key.sign(input, scheme: scheme) }
}

@Test func credentialServiceUsesDirectoryProviderForOpaqueNativePublicKeys() async throws {
    let fixture = try CredentialSigningVectors.load()
    let vector = try #require(fixture.keys.first { $0.id == "P256" })
    let context = CryptoContext(additionalProviders: [OpenSSLProvider()])
    let key = try PrivateKey(serialized: Hex.decode(vector.serializedPrivateHex), context: context)
    let directory = try CredentialKeyDirectory(
        resolver: SigningCredentialKeys(key: vector, identities: [fixture.identity]), context: context)
    let service = try CredentialService(
        node: NodeClient(backend: CredentialUnusedNode()), recordContract: Address(hex: fixture.contract),
        keys: directory, clock: FixedCredentialClock(seconds: 1_700_000_000))
    let request = try await service.createSigningRequest(
        subject: nil, identity: fixture.identity, signer: NativePublicKeyExtraSigner(key: key))
    #expect(try await service.verifySigningRequest(request).signatureScheme == .ripemd160ECDSA)
}
