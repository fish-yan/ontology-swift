import Foundation
import OntSDK
import Testing

private struct CredentialRecordVectors: Decodable {
    struct Draft: Decodable {
        let id, operation, credentialID, identity, holder: String
        let index: UInt32
        let gasPrice, gasLimit: UInt64
        let unsigned: String
        func value() throws -> CredentialRecordOperation {
            switch operation {
            case "Commit": .commit(id: credentialID, issuer: identity, keyIndex: index, holder: holder)
            case "Revoke": .revoke(id: credentialID, identity: identity, keyIndex: index)
            case "Remove": .remove(id: credentialID, identity: identity, keyIndex: index)
            default: throw CredentialError.invalidModel
            }
        }
    }
    struct Lifecycle: Decodable {
        let id, operation, identity, holder, credentialID: String
        let index: UInt32
        let sponsored: Bool
        let goUnsigned, unsigned, signedUnsigned, hash: String
    }
    struct Status: Decodable {
        let id, kind, input, response, goUnsigned, value: String
        let swiftAccepted, swiftQueries: Bool
    }
    let goSDKRevision, contract, otherContract, identity, holder: String
    let keys: [String]
    let drafts: [Draft]
    let lifecycle: [Lifecycle]
    let statuses: [Status]
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "credential-records", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

private struct CredentialRecordKeys: CredentialKeyResolver {
    let publicKey: PublicKey
    let index: UInt32
    func publicKeys(for identity: String) throws -> [CredentialVerificationKey] {
        try [
            CredentialVerificationKey(
                id: identity + "#keys-" + String(index), type: "EcdsaSecp256r1VerificationKey2019",
                publicKeyHex: Hex.encode(publicKey.serialized))
        ]
    }
}

private actor CredentialRecordNode: NodeQueryClient {
    let response: JSONValue
    let failsBroadcast: Bool
    private(set) var queries: [Data] = []
    private(set) var broadcasts: [Data] = []
    init(response: JSONValue = .null, failsBroadcast: Bool = false) {
        self.response = response
        self.failsBroadcast = failsBroadcast
    }
    func query(_ query: NodeQuery) throws -> JSONValue { throw NodeClientError.invalidResult }
    func submit(serializedTransaction: Data, preExecute: Bool) throws -> JSONValue {
        if preExecute {
            queries.append(serializedTransaction)
            return response
        }
        broadcasts.append(serializedTransaction)
        if failsBroadcast { throw URLError(.timedOut) }
        return .string(try TransactionDocument(serialized: serializedTransaction).hash.hex)
    }
}

private func recordService(_ fixture: CredentialRecordVectors, backend: CredentialRecordNode, index: UInt32 = 5) throws
    -> (CredentialService, Account, Account)
{
    let authorizer = try Account(privateKeyBytes: Hex.decode(fixture.keys[0]))
    let payer = try Account(privateKeyBytes: Hex.decode(fixture.keys[1]))
    let directory = try CredentialKeyDirectory(
        resolver: CredentialRecordKeys(publicKey: authorizer.publicKey, index: index))
    let service = try CredentialService(
        node: NodeClient(backend: backend), recordContract: Address(hex: fixture.contract), keys: directory)
    return (service, authorizer, payer)
}

private func prepareRecord(
    _ row: CredentialRecordVectors.Lifecycle, fixture: CredentialRecordVectors, service: CredentialService,
    key: PublicKey
) async throws -> PreparedCredentialRecord {
    let status = try CredentialStatus(id: fixture.contract, type: .attestContract)
    let credential = try VerifiableCredential(id: row.credentialID, status: status)
    let jwt = try CredentialJWT(
        header: CredentialJWTHeader(),
        payload: CredentialJWTClaims(id: row.credentialID, credential: CredentialJWTVC(status: status)))
    switch row.operation {
    case "commit":
        return try await service.prepareRecordTransaction(
            for: .commit(id: row.credentialID, issuer: row.identity, holder: row.holder), publicKey: key,
            gasPrice: 2500, gasLimit: 20000, nonce: 77)
    case "revokeIssuer":
        return try await service.prepareRecordTransaction(
            for: .revoke(id: row.credentialID, identity: row.identity), publicKey: key, gasPrice: 2500, gasLimit: 20000,
            nonce: 77)
    case "revokeJSON":
        return try await service.prepareRevocation(
            of: credential, by: row.identity, publicKey: key, gasPrice: 2500, gasLimit: 20000, nonce: 77)
    case "revokeJWT":
        return try await service.prepareRevocation(
            of: jwt, by: row.identity, publicKey: key, gasPrice: 2500, gasLimit: 20000, nonce: 77)
    case "removeJSON":
        return try await service.prepareRemoval(
            of: credential, by: row.identity, publicKey: key, gasPrice: 2500, gasLimit: 20000, nonce: 77)
    case "removeJWT":
        return try await service.prepareRemoval(
            of: jwt, by: row.identity, publicKey: key, gasPrice: 2500, gasLimit: 20000, nonce: 77)
    default: throw CredentialError.invalidModel
    }
}

@Test func credentialRecordsDraftLifecycleAndStatusMatchGoWithPinnedContractAndExactIntegers() async throws {
    let fixture = try CredentialRecordVectors.load()
    #expect(fixture.goSDKRevision == OntBaseline.goSDKRevision)
    #expect(fixture.drafts.count == 48 && fixture.lifecycle.count == 24 && fixture.statuses.count == 34)
    var draftOutputs: [JSONValue] = []
    for row in fixture.drafts {
        let backend = CredentialRecordNode()
        let (service, _, _) = try recordService(fixture, backend: backend)
        let draft: TransactionDraft
        if row.operation == "GetStatus" {
            draft = try service.statusDraft(for: row.credentialID, nonce: 77)
        } else {
            draft = try service.recordDraft(for: row.value(), gasPrice: row.gasPrice, gasLimit: row.gasLimit, nonce: 77)
        }
        #expect(Hex.encode(draft.unsignedBytes) == row.unsigned)
        #expect(await backend.queries.isEmpty)
        #expect(await backend.broadcasts.isEmpty)
        draftOutputs.append(.object(["id": .string(row.id), "unsigned": .string(Hex.encode(draft.unsignedBytes))]))
    }
    var lifecycleOutputs: [JSONValue] = []
    for row in fixture.lifecycle {
        let backend = CredentialRecordNode()
        let (service, signer, payer) = try recordService(fixture, backend: backend, index: row.index)
        let prepared = try await prepareRecord(row, fixture: fixture, service: service, key: signer.publicKey)
        #expect(prepared.authorization.index == row.index && Hex.encode(prepared.draft.unsignedBytes) == row.unsigned)
        let signed = try await service.signRecordTransaction(
            prepared, using: signer, payer: row.sponsored ? payer : nil)
        #expect(Hex.encode(signed.draft.unsignedBytes) == row.signedUnsigned && signed.hash.hex == row.hash)
        #expect(signed.draft.payer == (row.sponsored ? payer.address : signer.address))
        #expect(signed.draft.extraSigners == (row.sponsored ? [signer.address] : []))
        #expect(await backend.queries.isEmpty)
        #expect(await backend.broadcasts.isEmpty)
        #expect((row.index == 1) == (row.goUnsigned == row.signedUnsigned))
        #expect(
            try await service.broadcastRecordTransaction(prepared, using: signer, payer: row.sponsored ? payer : nil)
                .hex == row.hash)
        #expect(await backend.broadcasts.count == 1)
        lifecycleOutputs.append(
            .object([
                "id": .string(row.id), "unsigned": .string(Hex.encode(prepared.draft.unsignedBytes)),
                "signed": .string(Hex.encode(signed.serialized)), "hash": .string(signed.hash.hex),
            ]))
    }
    var statusOutputs: [JSONValue] = []
    for row in fixture.statuses {
        let backend = CredentialRecordNode(response: try JSONValue(json: Data(row.response.utf8)))
        let (service, _, _) = try recordService(fixture, backend: backend)
        var accepted = false
        do {
            if row.kind == "json" {
                try await service.verifyStatus(VerifiableCredential(json: Data(row.input.utf8)), nonce: 77)
            } else {
                try await service.verifyStatus(CredentialJWT(compact: row.input), nonce: 77)
            }
            accepted = true
        } catch { #expect(!row.swiftAccepted, "status \(row.id): \(error)") }
        #expect(accepted == row.swiftAccepted)
        let queries = await backend.queries
        #expect(queries.count == (row.swiftQueries ? 1 : 0))
        var unsigned: [JSONValue] = []
        for bytes in queries {
            let document = try TransactionDocument(serialized: bytes)
            let envelope = try #require(document.standard)
            let hex = Hex.encode(envelope.draft.unsignedBytes)
            #expect(hex == row.goUnsigned)
            unsigned.append(.string(hex))
        }
        statusOutputs.append(
            .object(["id": .string(row.id), "accepted": .boolean(accepted), "unsigned": .array(unsigned)]))
        #expect(await backend.broadcasts.isEmpty)
        if row.swiftQueries, !row.value.isEmpty {
            let exactBackend = CredentialRecordNode(response: try JSONValue(json: Data(row.response.utf8)))
            let (exactService, _, _) = try recordService(fixture, backend: exactBackend)
            #expect(try await exactService.status(for: "id", nonce: 77).description == row.value)
        }
    }
    if let path = ProcessInfo.processInfo.environment["ONT_CREDENTIAL_RECORDS"] {
        try JSONValue.object([
            "drafts": .array(draftOutputs), "lifecycle": .array(lifecycleOutputs), "statuses": .array(statusOutputs),
        ]).encoded().write(to: URL(fileURLWithPath: path))
    }
}

private actor RotatingCredentialRecordSigner: TransactionSigner {
    let first: PrivateKey
    let second: PrivateKey
    let scheme = SignatureScheme.sha256ECDSA
    private(set) var reads = 0
    init(first: PrivateKey, second: PrivateKey) {
        self.first = first
        self.second = second
    }
    var publicKey: PublicKey {
        reads += 1
        return reads == 1 ? first.publicKey : second.publicKey
    }
    func sign(_ input: SigningInput) throws -> Signature { try second.sign(input) }
}

@Test func credentialRecordsSignerSnapshotCannotRotateContractAuthorization() async throws {
    let fixture = try CredentialRecordVectors.load()
    let backend = CredentialRecordNode()
    let (service, account, _) = try recordService(fixture, backend: backend)
    let first = try PrivateKey(rawRepresentation: Hex.decode(fixture.keys[0]))
    let second = try PrivateKey(rawRepresentation: Hex.decode(fixture.keys[1]))
    let rotating = RotatingCredentialRecordSigner(first: first, second: second)
    let prepared = try await service.prepareRecordTransaction(
        for: .revoke(id: "id", identity: fixture.identity), publicKey: account.publicKey, gasPrice: 0, gasLimit: 0,
        nonce: 77)
    await #expect(throws: TransactionError.invalidTransactionSignature) {
        try await service.broadcastRecordTransaction(prepared, using: rotating)
    }
    #expect(await rotating.reads == 1)
    #expect(await backend.broadcasts.isEmpty)
}

@Test func credentialRecordsRejectForeignContractWrongSignerAndPreserveFailureHash() async throws {
    let fixture = try CredentialRecordVectors.load()
    let backend = CredentialRecordNode(failsBroadcast: true)
    let (service, signer, other) = try recordService(fixture, backend: backend)
    let prepared = try await service.prepareRecordTransaction(
        for: .revoke(id: "id", identity: fixture.identity), publicKey: signer.publicKey, gasPrice: 2500,
        gasLimit: 20000, nonce: 77)
    await #expect(throws: CredentialStatusError.signerMismatch) {
        try await service.signRecordTransaction(prepared, using: other)
    }
    let foreign = try CredentialService(
        node: service.node, recordContract: Address(hex: fixture.otherContract), keys: service.keys)
    await #expect(
        throws: CredentialStatusError.unexpectedContract(
            expected: foreign.recordContract, received: service.recordContract)
    ) { try await foreign.signRecordTransaction(prepared, using: signer) }
    #expect(await backend.broadcasts.isEmpty)
    let signed = try await service.signRecordTransaction(prepared, using: signer)
    do {
        _ = try await service.broadcastRecordTransaction(prepared, using: signer)
        Issue.record("Expected timeout")
    } catch let failure as BroadcastFailure { #expect(failure.transactionHash == signed.hash) }
    #expect(await backend.broadcasts.count == 1)
    let status = try CredentialStatus(id: fixture.otherContract, type: .attestContract)
    let credential = try VerifiableCredential(id: "id", status: status)
    await #expect(
        throws: CredentialStatusError.unexpectedContract(
            expected: service.recordContract, received: foreign.recordContract)
    ) {
        try await service.prepareRevocation(
            of: credential, by: fixture.holder, publicKey: signer.publicKey, gasPrice: 0, gasLimit: 0)
    }
    #expect(await backend.queries.isEmpty)
}

@Test func credentialRecordsSDKFactoryIsImmutableAndPropagatesNodeAndLimits() async throws {
    let fixture = try CredentialRecordVectors.load()
    let response = try JSONValue(json: Data(#"{"State":1,"Gas":0,"Result":"01"}"#.utf8))
    let backend = CredentialRecordNode(response: response)
    let sdk = OntologySDK(node: try NodeClient(backend: backend))
    let service = try sdk.credentials(at: Address(hex: fixture.contract))
    let other = try sdk.credentials(at: Address(hex: fixture.otherContract))
    #expect(service.recordContract != other.recordContract)
    #expect(await backend.queries.isEmpty)
    #expect(try await service.status(for: "id", nonce: 77) == 1)
    let limited = OntologySDK(node: sdk.node, parameterLimits: try ContractParameterLimits(maximumBytes: 1))
    #expect(throws: ContractParameterError.limitExceeded) {
        try limited.credentials(at: service.recordContract).statusDraft(for: "id")
    }
    #expect(await backend.queries.count == 1)
    #expect(await backend.broadcasts.isEmpty)
}
