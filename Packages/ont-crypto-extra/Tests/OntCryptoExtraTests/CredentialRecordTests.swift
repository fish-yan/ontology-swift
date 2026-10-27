import Foundation
import OntClient
import OntCore
import OntCredentials
import OntCrypto
import OntCryptoExtra
import Testing

private struct ExtraCredentialRecordVectors: Decodable {
    let contract, identity, holder: String
    let keys: [String]
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "credential-records", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

@Test func credentialRecordsExtraProvidersSignSponsoredTransactionsWithoutPrivateKeyExport() async throws {
    let fixture = try ExtraCredentialRecordVectors.load()
    let crypto = try CredentialSigningVectors.load()
    let context = CryptoContext(additionalProviders: [OpenSSLProvider()])
    let payer = try Account(privateKeyBytes: Hex.decode(fixture.keys[1]))
    var outputs: [JSONValue] = []
    for id in ["P224", "SM2"] {
        let vector = try #require(crypto.keys.first { $0.id == id })
        let key = try PrivateKey(serialized: Hex.decode(vector.serializedPrivateHex), context: context)
        let directory = try CredentialKeyDirectory(
            resolver: SigningCredentialKeys(key: vector, identities: [fixture.identity]), context: context)
        let service = try CredentialService(
            node: NodeClient(backend: CredentialUnusedNode()), recordContract: Address(hex: fixture.contract),
            keys: directory)
        let signer = KeySigner(privateKey: key)
        let prepared = try await service.prepareRecordTransaction(
            for: .commit(id: "extra-record", issuer: fixture.identity, holder: fixture.holder),
            publicKey: key.publicKey, gasPrice: 2500, gasLimit: 20000, nonce: 77)
        let signed = try await service.signRecordTransaction(prepared, using: signer, payer: payer)
        let authorizerAddress = try key.publicKey.address()
        #expect(signed.draft.payer == payer.address && signed.draft.extraSigners == [authorizerAddress])
        #expect(signed.witnesses.count == 2)
        #expect(try SignedTransaction(serialized: signed.serialized, context: context).hash == signed.hash)
        outputs.append(
            .object([
                "id": .string(id), "unsigned": .string(Hex.encode(prepared.draft.unsignedBytes)),
                "signed": .string(Hex.encode(signed.serialized)), "hash": .string(signed.hash.hex),
            ]))
    }
    if let path = ProcessInfo.processInfo.environment["ONT_CREDENTIAL_RECORDS_EXTRA"] {
        try JSONValue.array(outputs).encoded().write(to: URL(fileURLWithPath: path))
    }
}
