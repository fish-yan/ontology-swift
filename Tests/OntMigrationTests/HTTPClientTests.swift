import Foundation
import OntClient
import OntCore
import Testing

private struct HTTPVectors: Decodable {
    struct Wire: Decodable {
        let id: String
        let backend: String
        let baseSuffix: String
        let requests: [Request]
    }
    struct Request: Decodable {
        let method: String
        let path: String
        let query: String
        let contentType: String
    }
    struct Response: Decodable {
        let id: String
        let backend: String
        let status: Int
        let body: String
        let swiftValid: Bool
    }
    let goSDKRevision: String
    let hashHex: String
    let addressHex: String
    let transactionHex: String
    let wires: [Wire]
    let responses: [Response]
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "http-wire", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
    func operation(_ id: String) throws -> NodeQuery {
        let hash = try Hash256(hex: hashHex)
        let address = try Address(hex: addressHex)
        switch id {
        case "version": return .version
        case "network": return .networkID
        case "height": return .currentBlockHeight
        case "best": return .currentBlockHash
        case "block-height": return .block(.height(.max))
        case "block-hash": return .block(.hash(hash))
        case "block-info": return .blockInfo(height: 7)
        case "block-hash-height": return .blockHash(height: 7)
        case "transaction": return .transaction(hash)
        case "transaction-height": return .blockHeight(transaction: hash)
        case "block-transactions": return .blockTransactions(height: 7)
        case "contract": return .contract(address)
        case "storage": return .storage(contract: address, key: Data([0, 255, 1]))
        case "storage-empty": return .storage(contract: address, key: Data())
        case "events": return .events(transaction: hash)
        case "events-block": return .eventsInBlock(height: 7)
        case "merkle": return .merkleProof(transaction: hash)
        case "cross-proof": return .crossStatesProof(height: 7, key: Data([0, 255, 1]))
        case "cross-leaves": return .crossStatesLeafHashes(height: try JSONNumber("42.5"))
        case "cross-message": return .crossChainMessage(height: 7)
        case "mempool-state": return .mempoolState(transaction: hash)
        case "mempool-count": return .mempoolCount
        case "store-proof": return .storeProof(key: Data([0, 255, 1]))
        default: throw HTTPClientError.unsupportedOperation
        }
    }
}

private actor CapturingHTTPTransport: HTTPTransport {
    private var requests: [HTTPRequest] = []
    private let fixed: HTTPResponse?
    private let hash: String
    private let blockCount: UInt32
    init(hash: String = "hash", fixed: HTTPResponse? = nil, blockCount: UInt32 = 8) {
        self.blockCount = blockCount
        self.hash = hash
        self.fixed = fixed
    }
    func send(_ request: HTTPRequest) throws -> HTTPResponse {
        requests.append(request)
        if let fixed { return fixed }
        var fields: [String: JSONValue] = ["error": .number(JSONNumber(integer: 0)), "desc": .string("SUCCESS")]
        if let body = request.body, let object = try JSONValue(json: body).objectValue, let id = object["id"] {
            fields["id"] = id
            fields["result"] =
                object["method"] == .string("getblockcount")
                ? .number(JSONNumber(integer: .init(blockCount))) : .string(hash)
        } else {
            fields["result"] =
                request.url.path == "/api/v1/block/height" ? .number(JSONNumber(integer: 7)) : .string(hash)
        }
        return try HTTPResponse(statusCode: 200, body: JSONValue.object(fields).encoded())
    }
    func captured(normalizeIDs: Bool = true) throws -> [JSONValue] {
        try requests.map { request in
            let components = try #require(URLComponents(url: request.url, resolvingAgainstBaseURL: false))
            var body = try request.body.map { try JSONValue(json: $0) } ?? .null
            if normalizeIDs, case .object(var fields) = body, fields["id"] != nil {
                fields["id"] = .string("1")
                body = .object(fields)
            }
            return .object([
                "method": .string(request.method.rawValue),
                "path": .string(components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath),
                "query": .string(components.percentEncodedQuery ?? ""),
                "contentType": .string(request.body == nil ? "" : "application/json"), "body": body,
            ])
        }
    }
    var count: Int { requests.count }
}

@Test func httpQueriesAndEnvelopesMatchPinnedGoCaptures() async throws {
    let vectors = try HTTPVectors.load()
    #expect(vectors.goSDKRevision == "7be3a87f67896f1f18a0c404107896d244d00f4a")
    #expect(vectors.wires.count == 53 && vectors.responses.count == 30)
    var wires: [JSONValue] = []
    var responses: [JSONValue] = []
    for vector in vectors.wires {
        let transport = CapturingHTTPTransport(hash: vectors.hashHex)
        let url = try #require(URL(string: "http://127.0.0.1:12345" + vector.baseSuffix))
        let client: any NodeQueryClient =
            vector.backend == "rpc"
            ? try RPCClient(endpoint: url, transport: transport) : try RESTClient(endpoint: url, transport: transport)
        if vector.requests.isEmpty {
            await #expect(throws: HTTPClientError.unsupportedOperation) {
                try await client.query(vectors.operation(vector.id))
            }
        } else if vector.id == "submit" || vector.id == "pre-execute" {
            _ = try await client.submit(
                serializedTransaction: Hex.decode(vectors.transactionHex), preExecute: vector.id == "pre-execute")
        } else {
            _ = try await client.query(vectors.operation(vector.id))
        }
        wires.append(
            .object([
                "id": .string(vector.id), "backend": .string(vector.backend), "baseSuffix": .string(vector.baseSuffix),
                "requests": .array(try await transport.captured()),
            ]))
    }
    for vector in vectors.responses {
        let transport = CapturingHTTPTransport(
            fixed: HTTPResponse(statusCode: vector.status, body: Data(vector.body.utf8)))
        let url = try #require(URL(string: "http://127.0.0.1:12345"))
        let rpc = try RPCClient(endpoint: url, transport: transport)
        let rest = try RESTClient(endpoint: url, transport: transport)
        let operation: @Sendable () async throws -> JSONValue = {
            if vector.backend == "rpc" {
                return try await rpc.call(
                    method: "getblock", parameters: [.number(JSONNumber(integer: 7)), .number(JSONNumber(integer: 1))],
                    requestID: "1")
            }
            return try await rest.query(.blockInfo(height: 7))
        }
        if !vector.swiftValid {
            await #expect(throws: (any Error).self) { try await operation() }
            continue
        }
        let result = try await operation()
        responses.append(
            .object([
                "id": .string(vector.id), "resultJSON": .string(String(decoding: try result.encoded(), as: UTF8.self)),
            ]))
    }
    #expect(responses.count == 10)
    if let path = ProcessInfo.processInfo.environment["ONT_HTTP_WIRE_RECORDS"] {
        try JSONValue.object(["wires": .array(wires), "responses": .array(responses)]).encoded().write(
            to: URL(fileURLWithPath: path), options: .atomic)
    }
}

@Test func httpRequestIDsAreUniqueUnderConcurrentCopiesAndErrorsNeverRetry() async throws {
    let transport = CapturingHTTPTransport()
    let url = try #require(URL(string: "http://localhost"))
    let client = try RPCClient(endpoint: url, transport: transport)
    try await withThrowingTaskGroup(of: Void.self) { group in
        for _ in 0..<100 { group.addTask { _ = try await client.call(method: "getversion") } }
        try await group.waitForAll()
    }
    let records = try await transport.captured(normalizeIDs: false)
    let ids = records.compactMap { $0.objectValue?["body"]?.objectValue?["id"]?.stringValue }
    #expect(ids.count == 100 && Set(ids).count == 100)
    let unavailable = CapturingHTTPTransport(fixed: HTTPResponse(statusCode: 503, body: Data()))
    let rest = try RESTClient(endpoint: url, transport: unavailable)
    await #expect(throws: HTTPClientError.httpStatus(503)) {
        try await rest.submit(serializedTransaction: Data([0]), preExecute: false)
    }
    #expect(await unavailable.count == 1)
    let zero = CapturingHTTPTransport(blockCount: 0)
    let rpc = try RPCClient(endpoint: url, transport: zero)
    await #expect(throws: HTTPClientError.invalidEnvelope) { try await rpc.query(.currentBlockHeight) }
}

@Test func httpClientLimitsAndEncodingRejectAmbiguity() async throws {
    for value in [Double.nan, Double.infinity, 0, -1] {
        #expect(throws: HTTPClientError.invalidConfiguration) { try HTTPClientLimits(timeout: value) }
    }
    for text in ["file:///tmp/x", "https://user:password@host", "ftp://host"] {
        let url = try #require(URL(string: text))
        #expect(throws: HTTPClientError.invalidEndpoint) { try RPCClient(endpoint: url) }
    }
    let url = try #require(URL(string: "http://localhost/base?keep=yes"))
    let transport = CapturingHTTPTransport()
    let rest = try RESTClient(endpoint: url, transport: transport)
    _ = try await rest.get(path: ["api", "space /?#%"], query: ["a+": "中 文+&/"])
    let captured = try #require(await transport.captured().first?.objectValue)
    #expect(captured["path"] == .string("/api/space%20%2F%3F%23%25"))
    #expect(captured["query"] == .string("a%2B=%E4%B8%AD+%E6%96%87%2B%26%2F"))
    let small = try RPCClient(endpoint: url, transport: transport, limits: HTTPClientLimits(maximumRequestBytes: 1))
    await #expect(throws: (any Error).self) { try await small.call(method: "getversion") }
    #expect(await transport.count == 1)
    let fixed = CapturingHTTPTransport(fixed: HTTPResponse(statusCode: 200, body: Data(repeating: 32, count: 100)))
    let bounded = try RPCClient(endpoint: url, transport: fixed, limits: HTTPClientLimits(maximumResponseBytes: 10))
    await #expect(throws: HTTPClientError.responseTooLarge) { try await bounded.call(method: "getversion") }
}

@Test func httpCancellationDiscardsLateResponsesAndAvoidsUndispatchedCalls() async throws {
    let started = AsyncStream<Void>.makeStream()
    let transport = PausingHTTPTransport(started: started.continuation)
    let client = try RPCClient(endpoint: #require(URL(string: "http://localhost")), transport: transport)
    let task = Task { try await client.call(method: "getversion") }
    var iterator = started.stream.makeAsyncIterator()
    _ = await iterator.next()
    task.cancel()
    await transport.resume()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(await transport.calls == 1)
    let gate = AsyncStream<Void>.makeStream()
    let other = Task {
        for await _ in gate.stream { break }
        return try await client.call(method: "getversion")
    }
    other.cancel()
    gate.continuation.finish()
    await #expect(throws: CancellationError.self) { try await other.value }
    #expect(await transport.calls == 1)
}

private actor PausingHTTPTransport: HTTPTransport {
    private let started: AsyncStream<Void>.Continuation
    private var release: CheckedContinuation<Void, Never>?
    private(set) var calls = 0
    init(started: AsyncStream<Void>.Continuation) { self.started = started }
    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        calls += 1
        await withCheckedContinuation { continuation in
            release = continuation
            started.yield(())
            started.finish()
        }
        let body = try #require(request.body)
        let id = try #require(JSONValue(json: body).objectValue?["id"])
        return try HTTPResponse(
            statusCode: 200,
            body: JSONValue.object(["id": id, "error": .number(JSONNumber(integer: 0)), "result": .string("late")])
                .encoded())
    }
    func resume() {
        release?.resume()
        release = nil
    }
}
