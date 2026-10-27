import Foundation
import OntClient
import OntCore
import OntCrypto
import OntLayer2
import Testing

struct Layer2ModelVectors: Decodable {
    let systemID: UInt32
    let headers: [Wire]
    let blocks: [Wire]
    let storageKeys: [StorageKey]
    let responses: [Response]
    let requests: [Request]
    struct Wire: Decodable {
        let id: String
        let source: String
        let hex: String
        let swiftAccepted: Bool
        let projection: String
    }
    struct StorageKey: Decodable {
        let id: String
        let contract: String
        let key: String
        let encoded: String
        let swiftAccepted: Bool
    }
    struct Response: Decodable {
        let id: String
        let input: String
        let swiftAccepted: Bool
        let projection: String
    }
    struct Request: Decodable {
        let id: String
        let kind: String
        let operation: String
        let wire: String
        let response: String
    }
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "layer2-models", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}
func layer2HeaderProjection(_ h: Layer2Header) -> JSONValue {
    .object([
        "Version": .number(JSONNumber(integer: .init(h.version))), "PrevBlockHash": .string(h.previousBlockHash.hex),
        "TransactionsRoot": .string(h.transactionsRoot.hex), "BlockRoot": .string(h.blockRoot.hex),
        "StateRoot": .string(h.stateRoot.hex), "Timestamp": .number(JSONNumber(integer: .init(h.timestamp))),
        "Height": .number(JSONNumber(integer: .init(h.height))),
        "ConsensusData": .number(JSONNumber(integer: .init(h.consensusData))),
        "ConsensusPayload": .string(Hex.encode(h.consensusPayload)), "NextBookkeeper": .string(h.nextBookkeeper.hex),
        "Bookkeepers": .array(h.bookkeepers.map { .string(Hex.encode($0.serialized)) }),
        "SigData": .array(h.signatures.map { .string(Hex.encode($0)) }),
    ])
}
func layer2BlockProjection(_ block: Layer2Block) -> JSONValue {
    .object([
        "header": layer2HeaderProjection(block.header),
        "transactionHashes": .array(block.transactions.map { .string($0.hash.hex) }),
    ])
}
func layer2ResponseProjection(_ response: Layer2ProofResponse) -> JSONValue {
    .object([
        "Type": .string(response.type), "Value": .string(response.valueHex), "Proof": .string(response.proofHex),
        "Height": .number(JSONNumber(integer: .init(response.height))),
    ])
}
func layer2Fresh(_ id: String, accepted: Bool, encoded: String = "", projection: String = "") -> JSONValue {
    .object([
        "id": .string(id), "accepted": .boolean(accepted), "encoded": .string(encoded),
        "projection": .string(projection),
    ])
}
func layer2Text(_ value: JSONValue) throws -> String { String(decoding: try value.encoded(), as: UTF8.self) }

actor Layer2HTTPPeer: HTTPTransport {
    let result: JSONValue
    private(set) var requests: [HTTPRequest] = []
    init(result: JSONValue) { self.result = result }
    func send(_ request: HTTPRequest) throws -> HTTPResponse {
        requests.append(request)
        let rpc = try request.body.map { try JSONValue(json: $0) }
        let envelope: JSONValue
        if rpc != nil {
            envelope = .object([
                "id": rpc?.objectValue?["id"] ?? .string(""), "result": result,
                "error": .number(JSONNumber(integer: 0)),
            ])
        } else {
            envelope = .object([
                "Result": result, "Error": .number(JSONNumber(integer: 0)), "Desc": .string("SUCCESS"),
                "Version": .string("1.0.0"),
            ])
        }
        return HTTPResponse(statusCode: 200, body: try envelope.encoded())
    }
}
actor Layer2SocketPeer: WebSocketConnector, WebSocketConnection {
    private var incoming: [Data] = []
    private var receiver: (UUID, CheckedContinuation<Data, any Error>)?
    private var closed = false
    let result: JSONValue
    private(set) var requests: [JSONValue] = []
    var isConnected: Bool { !closed }
    init(result: JSONValue) { self.result = result }
    func connect(to endpoint: URL, maximumMessageBytes: Int) throws -> any WebSocketConnection {
        try Task.checkCancellation()
        return self
    }
    func send(_ message: Data) throws {
        guard !closed else { throw WebSocketError.closed }
        let value = try JSONValue(json: message)
        requests.append(value)
        let response = try JSONValue.object([
            "Id": value.objectValue?["Id"] ?? .null, "Action": value.objectValue?["Action"] ?? .null,
            "Error": .number(JSONNumber(integer: 0)), "Version": .string(WebSocketProtocol.version),
            "Desc": .string("SUCCESS"), "Result": result,
        ]).encoded()
        if let (_, continuation) = receiver {
            receiver = nil
            continuation.resume(returning: response)
        } else {
            incoming.append(response)
        }
    }
    func receive() async throws -> Data {
        try Task.checkCancellation()
        guard !closed else { throw WebSocketError.closed }
        if !incoming.isEmpty { return incoming.removeFirst() }
        let token = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    receiver = (token, continuation)
                }
            }
        } onCancel: {
            Task { await self.cancelReceiver(token) }
        }
    }
    private func cancelReceiver(_ token: UUID) {
        if receiver?.0 == token {
            receiver?.1.resume(throwing: CancellationError())
            receiver = nil
        }
    }
    func close() {
        closed = true
        receiver?.1.resume(throwing: WebSocketError.closed)
        receiver = nil
    }
}
actor Layer2NodePeer: NodeQueryClient {
    let response: JSONValue
    let fail: Bool
    let cancelOnQuery: Bool
    private(set) var queries: [NodeQuery] = []
    private(set) var submissions: [Data] = []
    init(response: JSONValue = .null, fail: Bool = false, cancelOnQuery: Bool = false) {
        self.response = response
        self.fail = fail
        self.cancelOnQuery = cancelOnQuery
    }
    func query(_ query: NodeQuery) throws -> JSONValue {
        queries.append(query)
        if cancelOnQuery { withUnsafeCurrentTask { $0?.cancel() } }
        if fail { throw URLError(.timedOut) }
        return response
    }
    func submit(serializedTransaction: Data, preExecute: Bool) throws -> JSONValue {
        submissions.append(serializedTransaction)
        if fail { throw URLError(.timedOut) }
        return .string(try TransactionDocument(serialized: serializedTransaction).hash.hex)
    }
}
