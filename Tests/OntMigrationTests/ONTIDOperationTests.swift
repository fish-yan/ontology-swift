import Foundation
import OntSDK
import Testing

private struct ONTIDOperationVectors: Decodable {
    struct Attribute: Decodable {
        let keyHex: String
        let valueTypeHex: String
        let valueHex: String
        func value() throws -> ONTIDAttribute {
            try ONTIDAttribute(
                key: Hex.decode(keyHex), valueType: Hex.decode(valueTypeHex), value: Hex.decode(valueHex))
        }
    }
    struct Record: Decodable {
        let id: String
        let operation: String
        let identityHex: String
        let attributes: [Attribute]
        let selectorHex: String
        let newKeyHex: String
        let controllerHex: String
        let index: UInt32
        let profile: String
        let chainID: UInt32
        let nonce: UInt32
        let unsignedHex: String
        let signedUnsignedHex: String
        let hashHex: String

        func value(publicKey: PublicKey) throws -> ONTIDOperation {
            let identity = try Hex.decode(identityHex)
            let attributes = try attributes.map { try $0.value() }
            let key = try Hex.decode(newKeyHex)
            let selector = try Hex.decode(selectorHex)
            let controller = try Hex.decode(controllerHex)
            let authorization: ONTIDKeyAuthorization =
                operation.hasSuffix("ByIndex") ? .index(index) : .publicKey(publicKey)
            switch operation {
            case "register": return .register(identity: identity, publicKey: publicKey)
            case "registerWithAttributes":
                return .registerWithAttributes(identity: identity, publicKey: publicKey, attributes: attributes)
            case "revoke": return .revoke(identity: identity, index: index)
            case "addKey", "addKeyByIndex":
                return .addKey(
                    identity: identity, newPublicKey: key, authorization: authorization, controller: controller)
            case "removeKey", "removeKeyByIndex":
                return .removeKey(identity: identity, publicKey: key, authorization: authorization)
            case "addAttributes", "addAttributesByIndex":
                return .addAttributes(identity: identity, attributes: attributes, authorization: authorization)
            case "removeAttribute", "removeAttributeByIndex":
                return .removeAttribute(identity: identity, key: selector, authorization: authorization)
            default: throw NodeClientError.invalidResult
            }
        }
    }
    let publishedTestKeys: [String]
    let records: [Record]

    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "ontid-operations", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

private actor ONTIDOperationNode: NodeQueryClient {
    let domain: TransactionSigningDomain
    let fail: Bool
    private(set) var requests: [Data] = []

    init(domain: TransactionSigningDomain = .ontology, fail: Bool = false) {
        self.domain = domain
        self.fail = fail
    }

    func query(_ query: NodeQuery) throws -> JSONValue { throw NodeClientError.invalidResult }

    func submit(serializedTransaction: Data, preExecute: Bool) throws -> JSONValue {
        #expect(!preExecute)
        requests.append(serializedTransaction)
        if fail { throw URLError(.timedOut) }
        return .string(try SignedTransaction(serialized: serializedTransaction, domain: domain).hash.hex)
    }
}

/// The service receives only TransactionSigner; no private key export API exists here.
private actor ONTIDTestSigner: TransactionSigner {
    private let account: Account
    let publicKey: PublicKey
    let scheme: SignatureScheme
    let fail: Bool
    private(set) var signatures = 0

    init(account: Account, fail: Bool = false) {
        self.account = account
        publicKey = account.publicKey
        scheme = account.scheme
        self.fail = fail
    }

    func sign(_ input: SigningInput) async throws -> Signature {
        if fail { throw CryptoError.backendFailure }
        signatures += 1
        return try await account.sign(input)
    }
}

@Test func ontIDOperationsMatchGoAndFreshSignaturesVerifyInBothDomains() async throws {
    let fixture = try ONTIDOperationVectors.load()
    #expect(fixture.records.count == 132)
    let accounts = try fixture.publishedTestKeys.map { try Account(privateKeyBytes: Hex.decode($0)) }
    let authorizer = try #require(accounts.first)
    var outputs: [JSONValue] = []
    for record in fixture.records {
        let domain: TransactionSigningDomain = record.chainID == 1 ? .layer2 : .ontology
        let backend = ONTIDOperationNode(domain: domain)
        let service = try OntologySDK(node: NodeClient(backend: backend, signingDomain: domain)).ontID
        let operation = try record.value(publicKey: authorizer.publicKey)
        let draft = try service.transactionDraft(for: operation, gasPrice: 500, gasLimit: 20000, nonce: record.nonce)
        #expect(Hex.encode(draft.unsignedBytes) == record.unsignedHex, Comment(rawValue: record.id))
        #expect(await backend.requests.isEmpty)
        let payer: Account? =
            record.profile == "single" ? nil : record.profile == "samePayer" ? authorizer : accounts[1]
        let hash = try await service.invoke(
            operation, gasPrice: 500, gasLimit: 20000, signers: [authorizer], payer: payer, nonce: record.nonce)
        #expect(hash.hex == record.hashHex, Comment(rawValue: record.id))
        let requests = await backend.requests
        #expect(requests.count == 1)
        let serialized = try #require(requests.first)
        let signed = try SignedTransaction(serialized: serialized, domain: domain)
        #expect(Hex.encode(signed.draft.unsignedBytes) == record.signedUnsignedHex, Comment(rawValue: record.id))
        #expect(signed.draft.payer == (payer ?? authorizer).address)
        let separatePayer = record.profile == "separatePayer" || record.profile == "layer2"
        #expect(signed.draft.extraSigners == (separatePayer ? [authorizer.address] : []))
        #expect(signed.witnesses.count == (separatePayer ? 2 : 1))
        outputs.append(
            .object([
                "id": .string(record.id), "unsignedHex": .string(Hex.encode(draft.unsignedBytes)),
                "signedHex": .string(Hex.encode(serialized)), "hashHex": .string(hash.hex),
            ]))
    }
    if let path = ProcessInfo.processInfo.environment["ONT_ONTID_OPERATION_RECORDS"] {
        try JSONValue.array(outputs).encoded().write(to: URL(fileURLWithPath: path))
    }
}

@Test func ontIDOperationsUseOpaqueSignersAndDoNotBroadcastFailedSigning() async throws {
    let account = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([1]))
    let signer = ONTIDTestSigner(account: account)
    let operation = ONTIDOperation.register(identity: Data("did:ont:test".utf8), publicKey: account.publicKey)
    let backend = ONTIDOperationNode()
    let service = try ONTIDContract(node: NodeClient(backend: backend))
    _ = try await service.invoke(operation, gasPrice: 500, gasLimit: 20000, signers: [signer], payer: signer, nonce: 1)
    #expect(await backend.requests.count == 1)
    #expect(await signer.signatures == 1)
    let failing = ONTIDTestSigner(account: account, fail: true)
    await #expect(throws: CryptoError.backendFailure) {
        try await service.invoke(operation, gasPrice: 500, gasLimit: 20000, signers: [failing])
    }
    await #expect(throws: TransactionError.emptySignerSet) {
        try await service.invoke(operation, gasPrice: 500, gasLimit: 20000, signers: [])
    }
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        await #expect(throws: CancellationError.self) {
            try await service.invoke(operation, gasPrice: 500, gasLimit: 20000, signers: [signer])
        }
    }
    await cancelled.value
    #expect(await backend.requests.count == 1)
}

@Test func ontIDOperationsPreserveBroadcastUncertaintyAndApplyEncodingLimits() async throws {
    let account = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([1]))
    let backend = ONTIDOperationNode(fail: true)
    let service = try ONTIDContract(node: NodeClient(backend: backend))
    let operation = ONTIDOperation.revoke(identity: Data("did:ont:test".utf8), index: 1)
    let draft = try service.transactionDraft(for: operation, gasPrice: 500, gasLimit: 20000, nonce: 7)
    let expectedHash = try draft.settingSignerAddresses([account.address]).hash
    do {
        _ = try await service.invoke(operation, gasPrice: 500, gasLimit: 20000, signers: [account], nonce: 7)
        Issue.record("Timed out broadcast succeeded")
    } catch let failure as BroadcastFailure {
        #expect(failure.transactionHash == expectedHash)
        #expect((failure.underlyingError as? URLError)?.code == .timedOut)
    }
    #expect(await backend.requests.count == 1)
    let limited = try ONTIDContract(
        node: NodeClient(backend: backend), parameterLimits: ContractParameterLimits(maximumBytes: 30))
    #expect(throws: (any Error).self) {
        try limited.transactionDraft(for: operation, gasPrice: 0, gasLimit: 0)
    }
    #expect(await backend.requests.count == 1)
}
