import Foundation
import OntSDK
import Testing

private struct GlobalParameterVectors: Decodable {
    struct Entry: Decodable, Equatable {
        let keyHex: String
        let valueHex: String
        func value() throws -> GlobalParameterEntry {
            try GlobalParameterEntry(key: Hex.decode(keyHex), value: Hex.decode(valueHex))
        }
    }
    struct Transaction: Decodable {
        let id: String
        let operation: String
        let parameters: [Entry]
        let addressHex: String
        let profile: String
        let chainID: UInt32
        let nonce: UInt32
        let unsignedHex: String
        let signedUnsignedHex: String
        let hashHex: String
        func value() throws -> GlobalParameterOperation {
            let address = try Address(wireBytes: Hex.decode(addressHex))
            switch operation {
            case "set": return .setParameters(try parameters.map { try $0.value() })
            case "transferAdmin": return .transferAdmin(address)
            case "acceptAdmin": return .acceptAdmin(address)
            case "setOperator": return .setOperator(address)
            case "snapshot": return .createSnapshot
            default: throw NodeClientError.invalidResult
            }
        }
    }
    struct Query: Decodable {
        let id: String
        let keysHex: [String]
        let responseJSON: String
        let unsignedHex: String
        let swiftAccepted: Bool
        let values: [Entry]?
    }
    struct Sample: Decodable {
        let observedParameters: [Entry]
        let unsignedHex: String
    }
    let publishedTestKeys: [String]
    let transactions: [Transaction]
    let queries: [Query]
    let actualGoMultiKeySample: Sample
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "global-parameters", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

private actor GlobalParameterNode: NodeQueryClient {
    let domain: TransactionSigningDomain
    let response: JSONValue
    let fail: Bool
    private(set) var requests: [(Data, Bool)] = []
    init(domain: TransactionSigningDomain = .ontology, response: JSONValue = .null, fail: Bool = false) {
        self.domain = domain
        self.response = response
        self.fail = fail
    }
    func query(_ query: NodeQuery) throws -> JSONValue { throw NodeClientError.invalidResult }
    func submit(serializedTransaction: Data, preExecute: Bool) throws -> JSONValue {
        requests.append((serializedTransaction, preExecute))
        if fail { throw URLError(.timedOut) }
        if preExecute { return response }
        return .string(try SignedTransaction(serialized: serializedTransaction, domain: domain).hash.hex)
    }
}

@Test func globalParameterTransactionsAndQueriesMatchGoIncludingMalformedInputs() async throws {
    let fixture = try GlobalParameterVectors.load()
    #expect(fixture.transactions.count == 60 && fixture.queries.count == 36)
    let accounts = try fixture.publishedTestKeys.map { try Account(privateKeyBytes: Hex.decode($0)) }
    var transactionOutputs: [JSONValue] = []
    var queryOutputs: [JSONValue] = []
    for record in fixture.transactions {
        let domain: TransactionSigningDomain = record.chainID == 1 ? .layer2 : .ontology
        let backend = GlobalParameterNode(domain: domain)
        let service = try OntologySDK(node: NodeClient(backend: backend, signingDomain: domain)).globalParameters
        let operation = try record.value()
        let draft = try service.transactionDraft(for: operation, gasPrice: 500, gasLimit: 20000, nonce: record.nonce)
        #expect(Hex.encode(draft.unsignedBytes) == record.unsignedHex, Comment(rawValue: record.id))
        #expect(await backend.requests.isEmpty)
        let signers =
            record.profile == "one"
            ? [accounts[0]]
            : record.profile == "duplicate" ? [accounts[0], accounts[0], accounts[1]] : [accounts[0], accounts[1]]
        let payer: Account? = record.profile == "one" ? nil : record.profile == "duplicate" ? accounts[0] : accounts[2]
        let hash = try await service.invoke(
            operation, gasPrice: 500, gasLimit: 20000, signers: signers, payer: payer, nonce: record.nonce)
        #expect(hash.hex == record.hashHex)
        let requests = await backend.requests
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(!request.1)
        let signed = try SignedTransaction(serialized: request.0, domain: domain)
        #expect(Hex.encode(signed.draft.unsignedBytes) == record.signedUnsignedHex)
        transactionOutputs.append(
            .object([
                "id": .string(record.id), "unsignedHex": .string(Hex.encode(draft.unsignedBytes)),
                "signedHex": .string(Hex.encode(request.0)), "hashHex": .string(hash.hex),
            ]))
    }
    for record in fixture.queries {
        let backend = GlobalParameterNode(response: try JSONValue(json: Data(record.responseJSON.utf8)))
        let service = try GlobalParametersContract(node: NodeClient(backend: backend))
        let keys = try record.keysHex.map { try Hex.decode($0) }
        let draft = try service.queryDraft(keys: keys, nonce: 77)
        #expect(Hex.encode(draft.unsignedBytes) == record.unsignedHex)
        #expect(await backend.requests.isEmpty)
        var accepted = false
        var values: [Data: Data] = [:]
        do {
            values = try await service.parameters(for: keys, nonce: 77)
            accepted = true
        } catch { #expect(!record.swiftAccepted, Comment(rawValue: "\(record.id): \(error)")) }
        #expect(accepted == record.swiftAccepted, Comment(rawValue: record.id))
        let entries = values.sorted { $0.key.lexicographicallyPrecedes($1.key) }.map {
            GlobalParameterVectors.Entry(keyHex: Hex.encode($0.key), valueHex: Hex.encode($0.value))
        }
        if accepted { #expect(entries == record.values, Comment(rawValue: record.id)) }
        let requests = await backend.requests
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(request.1 && request.0 == draft.unsignedBytes + Data([0]))
        queryOutputs.append(
            .object([
                "id": .string(record.id), "unsignedHex": .string(Hex.encode(draft.unsignedBytes)),
                "accepted": .boolean(accepted),
                "values": .array(
                    entries.map { .object(["keyHex": .string($0.keyHex), "valueHex": .string($0.valueHex)]) }),
            ]))
    }
    if let path = ProcessInfo.processInfo.environment["ONT_GLOBAL_PARAMETER_RECORDS"] {
        try JSONValue.object(["transactions": .array(transactionOutputs), "queries": .array(queryOutputs)]).encoded()
            .write(to: URL(fileURLWithPath: path))
    }
}

@Test func globalParametersPreserveObservedGoMapOrderAndRawUnicodeKeys() throws {
    let fixture = try GlobalParameterVectors.load()
    let service = try GlobalParametersContract(node: NodeClient(backend: GlobalParameterNode()))
    let entries = try fixture.actualGoMultiKeySample.observedParameters.map { try $0.value() }
    let draft = try service.transactionDraft(for: .setParameters(entries), gasPrice: 500, gasLimit: 20000, nonce: 900)
    #expect(Hex.encode(draft.unsignedBytes) == fixture.actualGoMultiKeySample.unsignedHex)
    let a = GlobalParameterEntry(key: "e\u{301}", value: "first")
    let b = GlobalParameterEntry(key: "é", value: "second")
    #expect(a.key != b.key)
    let repeated = try service.transactionDraft(
        for: .setParameters([a, b, GlobalParameterEntry(key: a.key, value: Data("updated".utf8))]), gasPrice: 0,
        gasLimit: 0,
        nonce: 1)
    let deduplicated = try service.transactionDraft(
        for: .setParameters([GlobalParameterEntry(key: a.key, value: Data("updated".utf8)), b]), gasPrice: 0,
        gasLimit: 0,
        nonce: 1)
    #expect(repeated == deduplicated)
}

@Test func globalParametersApplyLimitsCancellationFaultChecksAndBroadcastUncertainty() async throws {
    let fixture = try GlobalParameterVectors.load()
    let response = try JSONValue(json: Data(#require(fixture.queries.first).responseJSON.utf8))
    let backend = GlobalParameterNode(response: response)
    let node = try NodeClient(backend: backend)
    let service = GlobalParametersContract(node: node)
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        await #expect(throws: CancellationError.self) { try await service.parameters(for: []) }
    }
    await cancelled.value
    #expect(await backend.requests.isEmpty)
    let limited = GlobalParametersContract(node: node, decodingLimits: try DecodingLimits(maximumCollectionCount: 0))
    await #expect(throws: EncodingError.limitExceeded) { try await limited.parameters(for: [Data("gasPrice".utf8)]) }
    #expect(await backend.requests.count == 1)
    let fault = GlobalParameterNode(response: try JSONValue(json: Data(#"{"State":0,"Gas":0,"Result":"00"}"#.utf8)))
    await #expect(throws: GlobalParameterError.executionFailed(state: 0)) {
        try await GlobalParametersContract(node: NodeClient(backend: fault)).parameters(for: [])
    }
    let tiny = GlobalParametersContract(node: node, parameterLimits: try ContractParameterLimits(maximumValues: 0))
    #expect(throws: ContractParameterError.limitExceeded) {
        try tiny.transactionDraft(
            for: .setParameters([GlobalParameterEntry(key: "x", value: "y")]), gasPrice: 0, gasLimit: 0)
    }
    let account = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([1]))
    let failing = GlobalParameterNode(fail: true)
    let sender = try GlobalParametersContract(node: NodeClient(backend: failing))
    let draft = try sender.transactionDraft(for: .createSnapshot, gasPrice: 500, gasLimit: 20000, nonce: 1)
    let expected = try draft.settingSignerAddresses([account.address]).hash
    do {
        _ = try await sender.invoke(.createSnapshot, gasPrice: 500, gasLimit: 20000, signers: [account], nonce: 1)
        Issue.record("Timed out snapshot broadcast succeeded")
    } catch let failure as BroadcastFailure {
        #expect(failure.transactionHash == expected && (failure.underlyingError as? URLError)?.code == .timedOut)
    }
    #expect(await failing.requests.count == 1)
}
