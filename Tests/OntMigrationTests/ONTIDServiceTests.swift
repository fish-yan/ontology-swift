import Foundation
import OntSDK
import Testing

private struct ONTIDServiceVectors: Decodable {
    struct Participant: Decodable {
        let identityHex: String
        let keyIndex: UInt32
        func value() throws -> ONTIDParticipant {
            try ONTIDParticipant(identity: Hex.decode(identityHex), keyIndex: keyIndex)
        }
    }
    struct Record: Decodable {
        let id: String
        let operation: String
        let identityHex: String
        let index: UInt32
        let signIndex: UInt32
        let verificationIndex: UInt64
        let publicKeyHex: String
        let controllerHex: String
        let serviceIDHex: String
        let serviceTypeHex: String
        let endpointHex: String
        let contextsHex: [String]
        let participants: [Participant]
        let profile: String
        let chainID: UInt32
        let nonce: UInt32
        let unsignedHex: String
        let signedUnsignedHex: String
        let hashHex: String
        let originalGoUnsignedHex: String?
        let responseJSON: String?
        let swiftAccepted: Bool
        let value: Bool

        func makeOperation() throws -> ONTIDOperation {
            let identity = try Hex.decode(identityHex)
            let participants = try participants.map { try $0.value() }
            let authorization: ONTIDAuthorization =
                operation.hasSuffix("ByController")
                ? .controller(participants)
                : operation.hasSuffix("ByRecovery") ? .recovery(participants) : .index(signIndex)
            let service = try ONTIDService(
                id: Hex.decode(serviceIDHex), type: Hex.decode(serviceTypeHex), endpoint: Hex.decode(endpointHex))
            switch operation {
            case "addNewAuthKey", "addNewAuthKeyByController", "addNewAuthKeyByRecovery":
                return .addAuthenticationKey(
                    identity: identity, publicKey: try Hex.decode(publicKeyHex),
                    controller: try Hex.decode(controllerHex), authorization: authorization)
            case "setAuthKey", "setAuthKeyByController", "setAuthKeyByRecovery":
                return .setAuthenticationKey(identity: identity, index: index, authorization: authorization)
            case "removeAuthKey", "removeAuthKeyByController", "removeAuthKeyByRecovery":
                return .removeAuthenticationKey(identity: identity, index: index, authorization: authorization)
            case "addService": return .addService(identity: identity, service: service, index: index)
            case "updateService": return .updateService(identity: identity, service: service, index: index)
            case "removeService": return .removeService(identity: identity, id: service.id, index: index)
            case "addContext":
                return .addContexts(
                    identity: identity, contexts: try contextsHex.map { try Hex.decode($0) }, index: index)
            case "removeContext":
                return .removeContexts(
                    identity: identity, contexts: try contextsHex.map { try Hex.decode($0) }, index: index)
            default: throw NodeClientError.invalidResult
            }
        }
        func verification() throws -> ONTIDVerification {
            let identity = try Hex.decode(identityHex)
            return operation == "verifySignature"
                ? .signature(identity: identity, keyIndex: verificationIndex)
                : .controller(identity: identity, participants: try participants.map { try $0.value() })
        }
    }
    struct GoSample: Decodable {
        let recordID: String
        let signedHex: String
        let value: Bool
    }
    let publishedTestKeys: [String]
    let transactions: [Record]
    let verifications: [Record]
    let actualGoVerificationSamples: [GoSample]
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "ontid-services", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

private actor ONTIDServiceNode: NodeQueryClient {
    let domain: TransactionSigningDomain
    let response: JSONValue
    private(set) var requests: [(Data, Bool)] = []
    init(domain: TransactionSigningDomain = .ontology, response: JSONValue = .null) {
        self.domain = domain
        self.response = response
    }
    func query(_ query: NodeQuery) throws -> JSONValue { throw NodeClientError.invalidResult }
    func submit(serializedTransaction: Data, preExecute: Bool) throws -> JSONValue {
        requests.append((serializedTransaction, preExecute))
        if preExecute { return response }
        return .string(try SignedTransaction(serialized: serializedTransaction, domain: domain).hash.hex)
    }
}

@Test func ontIDAuthenticationServicesContextsAndVerificationMatchGo() async throws {
    let fixture = try ONTIDServiceVectors.load()
    #expect(fixture.transactions.count == 168 && fixture.verifications.count == 126)
    let accounts = try fixture.publishedTestKeys.map { try Account(privateKeyBytes: Hex.decode($0)) }
    var transactionOutputs: [JSONValue] = []
    var verificationOutputs: [JSONValue] = []
    for record in fixture.transactions {
        let domain: TransactionSigningDomain = record.chainID == 1 ? .layer2 : .ontology
        let backend = ONTIDServiceNode(domain: domain)
        let service = try OntologySDK(node: NodeClient(backend: backend, signingDomain: domain)).ontID
        let operation = try record.makeOperation()
        let draft = try service.transactionDraft(for: operation, gasPrice: 500, gasLimit: 20000, nonce: record.nonce)
        #expect(Hex.encode(draft.unsignedBytes) == record.unsignedHex, Comment(rawValue: record.id))
        if let original = record.originalGoUnsignedHex { #expect(original != record.unsignedHex) }
        #expect(await backend.requests.isEmpty)
        let signers =
            record.profile == "one"
            ? [accounts[0]]
            : record.profile == "duplicate"
                ? [accounts[0], accounts[0], accounts[1]] : [accounts[0], accounts[1]]
        let payer: Account? = record.profile == "one" ? nil : record.profile == "duplicate" ? accounts[0] : accounts[2]
        let hash = try await service.invoke(
            operation, gasPrice: 500, gasLimit: 20000, signers: signers, payer: payer, nonce: record.nonce)
        #expect(hash.hex == record.hashHex)
        let requests = await backend.requests
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(!request.1)
        let signed = try SignedTransaction(serialized: request.0, domain: domain)
        #expect(Hex.encode(signed.draft.unsignedBytes) == record.signedUnsignedHex, Comment(rawValue: record.id))
        transactionOutputs.append(
            .object([
                "id": .string(record.id), "unsignedHex": .string(Hex.encode(draft.unsignedBytes)),
                "signedHex": .string(Hex.encode(request.0)), "hashHex": .string(hash.hex),
            ]))
    }
    for record in fixture.verifications {
        let domain: TransactionSigningDomain = record.chainID == 1 ? .layer2 : .ontology
        let backend = ONTIDServiceNode(
            domain: domain, response: try JSONValue(json: Data(#require(record.responseJSON).utf8)))
        let service = try ONTIDContract(node: NodeClient(backend: backend, signingDomain: domain))
        let verification = try record.verification()
        let draft = try service.verificationDraft(verification, nonce: record.nonce)
        #expect(Hex.encode(draft.unsignedBytes) == record.unsignedHex)
        #expect(await backend.requests.isEmpty)
        let signers: [Account] =
            record.profile == "signature"
            ? [accounts[0]] : record.profile == "controller" ? [accounts[0], accounts[1]] : []
        var accepted = false
        var value = false
        do {
            value = try await service.verify(verification, signers: signers, nonce: record.nonce)
            accepted = true
        } catch { #expect(!record.swiftAccepted, Comment(rawValue: "\(record.id): \(error)")) }
        #expect(accepted == record.swiftAccepted, Comment(rawValue: record.id))
        if accepted { #expect(value == record.value, Comment(rawValue: record.id)) }
        let requests = await backend.requests
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(request.1)
        let document = try TransactionDocument(serialized: request.0)
        #expect(document.hash.hex == record.hashHex)
        #expect(try Hex.encode(#require(document.standard).draft.unsignedBytes) == record.signedUnsignedHex)
        verificationOutputs.append(
            .object([
                "id": .string(record.id), "unsignedHex": .string(Hex.encode(draft.unsignedBytes)),
                "signedHex": .string(Hex.encode(request.0)),
                "hashHex": .string(document.hash.hex), "accepted": .boolean(accepted), "value": .boolean(value),
            ]))
    }
    if let path = ProcessInfo.processInfo.environment["ONT_ONTID_SERVICE_RECORDS"] {
        try JSONValue.object(["transactions": .array(transactionOutputs), "verifications": .array(verificationOutputs)])
            .encoded().write(to: URL(fileURLWithPath: path))
    }
}

@Test func ontIDVerificationAcceptsFrozenActualGoSDKRequests() throws {
    let fixture = try ONTIDServiceVectors.load()
    let accounts = try fixture.publishedTestKeys.map { try Account(privateKeyBytes: Hex.decode($0)) }
    let service = try ONTIDContract(node: NodeClient(backend: ONTIDServiceNode()))
    #expect(fixture.actualGoVerificationSamples.count == 3)
    for sample in fixture.actualGoVerificationSamples {
        let record = try #require(fixture.verifications.first { $0.id == sample.recordID })
        let document = try TransactionDocument(serialized: Hex.decode(sample.signedHex))
        let envelope = try #require(document.standard)
        let draft = try service.verificationDraft(record.verification(), nonce: envelope.draft.nonce)
        let addresses =
            record.profile == "signature"
            ? [accounts[0].address] : record.profile == "controller" ? [accounts[0].address, accounts[1].address] : []
        let expected = try addresses.isEmpty ? draft : draft.settingSignerAddresses(addresses)
        #expect(envelope.draft == expected)
        #expect(sample.value)
        if addresses.isEmpty {
            #expect(envelope.witnesses.isEmpty)
        } else {
            let signed = try SignedTransaction(serialized: document.serialized)
            #expect(signed.witnesses.count == addresses.count)
        }
    }
}

@Test func ontIDVerificationRejectsWrongSignerSetsDomainCancellationAndVMFaults() async throws {
    let account = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([1]))
    let response = try JSONValue(json: Data(#"{"State":1,"Gas":0,"Result":"01"}"#.utf8))
    let backend = ONTIDServiceNode(response: response)
    let node = try NodeClient(backend: backend)
    let service = ONTIDContract(node: node)
    let verification = ONTIDVerification.signature(identity: Data(), keyIndex: 1)
    for signers in [[], [account, account]] {
        await #expect(throws: ONTIDError.requiresSingleSigner) {
            try await service.verify(verification, signers: signers)
        }
    }
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        await #expect(throws: CancellationError.self) { try await service.verify(verification, signers: [account]) }
    }
    await cancelled.value
    let draft = try service.verificationDraft(verification, nonce: 7)
    let wrongDomain = try await draft.signAll(using: [account], domain: .layer2)
    await #expect(throws: NodeClientError.incompatibleSigningDomain) {
        try await OntologySDK(node: node).preExecute(wrongDomain)
    }
    #expect(await backend.requests.isEmpty)
    let signed = try await draft.signAll(using: [account])
    #expect(try await OntologySDK(node: node).preExecute(signed).result?.boolean() == true)
    #expect(await backend.requests.count == 1)
    let fault = ONTIDServiceNode(response: try JSONValue(json: Data(#"{"State":0,"Gas":0,"Result":"01"}"#.utf8)))
    await #expect(throws: ONTIDError.executionFailed(state: 0)) {
        try await ONTIDContract(node: NodeClient(backend: fault)).verify(verification, signers: [account])
    }
    let missing = ONTIDServiceNode(response: try JSONValue(json: Data(#"{"State":1,"Gas":0}"#.utf8)))
    await #expect(throws: ONTIDError.missingResult) {
        try await ONTIDContract(node: NodeClient(backend: missing)).verify(verification, signers: [account])
    }
    let limited = try ONTIDContract(node: node, parameterLimits: ContractParameterLimits(maximumValues: 0))
    #expect(throws: ContractParameterError.limitExceeded) {
        try limited.verificationDraft(
            .controller(identity: Data(), participants: [ONTIDParticipant(identity: Data(), keyIndex: 1)]))
    }
}
