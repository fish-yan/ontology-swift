import Foundation
import OntClient
import OntCore
import OntCrypto
import OntCryptoExtra
import Testing

private actor SignedPreExecutionNode: NodeQueryClient {
    private(set) var requests: [Data] = []
    func query(_ query: NodeQuery) throws -> JSONValue { throw NodeClientError.invalidResult }
    func submit(serializedTransaction: Data, preExecute: Bool) throws -> JSONValue {
        #expect(preExecute)
        requests.append(serializedTransaction)
        return try JSONValue(json: Data(#"{"State":1,"Gas":0,"Result":"01"}"#.utf8))
    }
}

@Test func signedPreExecutionPreservesP224AndSM2ProvidersWithoutRedecodingKeys() async throws {
    let context = CryptoContext(additionalProviders: [OpenSSLProvider()])
    for descriptor in [KeyDescriptor.p224, .sm2] {
        let key = try PrivateKey(
            rawRepresentation: Data(repeating: 0, count: descriptor.curve.scalarByteCount - 1) + Data([1]),
            descriptor: descriptor, context: context)
        let account = try Account(privateKey: key)
        let draft = try TransactionDraft.invokeNeo(code: Data([0x51]), gasPrice: 0, gasLimit: 0, nonce: 1)
        let signed = try await draft.signAll(using: [account])
        let backend = SignedPreExecutionNode()
        // The node needs no second crypto provider to submit an already validated transaction.
        let node = try NodeClient(backend: backend)
        #expect(try await node.preExecute(signed).result?.boolean() == true)
        #expect(await backend.requests == [signed.serialized])
        let wrongDomain = try NodeClient(backend: backend, signingDomain: .layer2)
        await #expect(throws: NodeClientError.incompatibleSigningDomain) { try await wrongDomain.preExecute(signed) }
        #expect(await backend.requests.count == 1)
    }
}
