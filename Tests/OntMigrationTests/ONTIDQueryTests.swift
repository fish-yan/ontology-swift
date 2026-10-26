import Foundation
import OntSDK
import Testing

private struct ONTIDQueryVectors: Decodable {
    struct Record: Decodable {
        let id: String
        let operation: String
        let identityHex: String
        let selectorHex: String
        let index: Int64
        let responseJSON: String
        let unsignedHex: String
        let swiftAccepted: Bool
        let valueHex: String

        func query() throws -> ONTIDQuery {
            let identity = try Hex.decode(identityHex)
            let selector = try Hex.decode(selectorHex)
            switch operation {
            case "publicKeys": return .publicKeys(identity: identity)
            case "attributesJSON": return .attributesJSON(identity: identity)
            case "attributes": return .attributes(identity: identity)
            case "attribute": return .attribute(identity: identity, key: selector)
            case "service": return .service(identity: identity, id: selector)
            case "keyState": return .keyState(identity: identity, index: index)
            case "controller": return .controller(identity: identity)
            case "document": return .document(identity: identity)
            case "ddo": return .ddo(identity: identity)
            default: throw NodeClientError.invalidResult
            }
        }
    }
    let nonce: UInt32
    let records: [Record]

    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "ontid-queries", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

private actor ONTIDQueryNode: NodeQueryClient {
    let response: JSONValue
    private(set) var requests: [Data] = []

    init(_ response: JSONValue) { self.response = response }

    func query(_ query: NodeQuery) throws -> JSONValue { throw NodeClientError.invalidResult }

    func submit(serializedTransaction: Data, preExecute: Bool) throws -> JSONValue {
        #expect(preExecute)
        requests.append(serializedTransaction)
        return response
    }
}

@Test func ontIDQueriesPreserveAllGoWireLayoutsAndResultBytes() async throws {
    let vectors = try ONTIDQueryVectors.load()
    #expect(vectors.records.count == 243)
    var outputs: [JSONValue] = []
    for record in vectors.records {
        let backend = ONTIDQueryNode(try JSONValue(json: Data(record.responseJSON.utf8)))
        let sdk = try OntologySDK(node: NodeClient(backend: backend))
        let service = sdk.ontID
        let query = try record.query()
        let draft = try service.queryDraft(query, nonce: vectors.nonce)
        #expect(Hex.encode(draft.unsignedBytes) == record.unsignedHex, Comment(rawValue: record.id))
        #expect(await backend.requests.isEmpty)
        var value = Data()
        var accepted = false
        do {
            value = try await service.query(query, nonce: vectors.nonce)
            accepted = true
        } catch {
            #expect(!record.swiftAccepted, Comment(rawValue: "\(record.id): \(error)"))
        }
        #expect(accepted == record.swiftAccepted, Comment(rawValue: record.id))
        if accepted { #expect(Hex.encode(value) == record.valueHex, Comment(rawValue: record.id)) }
        let requests = await backend.requests
        #expect(requests.count == 1)
        let submitted = try TransactionDocument(serialized: #require(requests.first))
        #expect(submitted.serialized == draft.unsignedBytes + Data([0]))
        outputs.append(
            .object([
                "id": .string(record.id), "unsignedHex": .string(Hex.encode(draft.unsignedBytes)),
                "accepted": .boolean(accepted), "valueHex": .string(Hex.encode(value)),
            ]))
    }
    if let path = ProcessInfo.processInfo.environment["ONT_ONTID_QUERY_RECORDS"] {
        try JSONValue.array(outputs).encoded().write(to: URL(fileURLWithPath: path))
    }
}

@Test func ontIDQueryJSONRetainsPrecisionAndStringDecodingIsExplicit() async throws {
    let bytes = Data(#"{"n":9007199254740993,"future":true}"#.utf8)
    let backend = ONTIDQueryNode(
        .object([
            "State": .number(try JSONNumber("1")), "Gas": .number(try JSONNumber("0")),
            "Result": .string(Hex.encode(bytes)),
        ]))
    let service = try ONTIDContract(node: NodeClient(backend: backend))
    let json = try await service.queryJSON(.document(identity: Data("did:ont:test".utf8)))
    #expect(try json.objectValue?["n"]?.integer(UInt64.self) == 9_007_199_254_740_993)
    #expect(json.objectValue?["future"] == .boolean(true))
    for state in ["in use", "revoked", "future state"] {
        let node = ONTIDQueryNode(
            .object([
                "State": .number(try JSONNumber("1")), "Gas": .number(try JSONNumber("0")),
                "Result": .string(Hex.encode(Data(state.utf8))),
            ]))
        #expect(try await ONTIDContract(node: NodeClient(backend: node)).keyState(identity: Data(), index: 1) == state)
    }
    let binary = ONTIDQueryNode(
        .object([
            "State": .number(try JSONNumber("1")), "Gas": .number(try JSONNumber("0")), "Result": .string("ff"),
        ]))
    let binaryService = try ONTIDContract(node: NodeClient(backend: binary))
    #expect(try await binaryService.query(.keyState(identity: Data(), index: 1)) == Data([255]))
    await #expect(throws: EncodingError.invalidUTF8) {
        try await binaryService.keyState(identity: Data(), index: 1)
    }
}

@Test func ontIDQueriesRespectCancellationLimitsAndExecutionFailures() async throws {
    let backend = ONTIDQueryNode(
        .object([
            "State": .number(try JSONNumber("1")), "Gas": .number(try JSONNumber("0")), "Result": .string(""),
        ]))
    let node = try NodeClient(backend: backend)
    let limited = ONTIDContract(node: node, parameterLimits: try ContractParameterLimits(maximumBytes: 30))
    #expect(throws: (any Error).self) {
        try limited.queryDraft(.document(identity: Data(repeating: 0, count: 100)))
    }
    #expect(await backend.requests.isEmpty)
    let service = ONTIDContract(node: node)
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        await #expect(throws: CancellationError.self) {
            try await service.query(.ddo(identity: Data()))
        }
    }
    await cancelled.value
    #expect(await backend.requests.isEmpty)
    let fault = ONTIDQueryNode(
        .object([
            "State": .number(try JSONNumber("0")), "Gas": .number(try JSONNumber("0")), "Result": .string("31"),
        ]))
    await #expect(throws: ONTIDError.executionFailed(state: 0)) {
        try await ONTIDContract(node: NodeClient(backend: fault)).query(.ddo(identity: Data()))
    }
    let missing = ONTIDQueryNode(
        .object([
            "State": .number(try JSONNumber("1")), "Gas": .number(try JSONNumber("0")),
        ]))
    await #expect(throws: ONTIDError.missingResult) {
        try await ONTIDContract(node: NodeClient(backend: missing)).query(.ddo(identity: Data()))
    }
}
