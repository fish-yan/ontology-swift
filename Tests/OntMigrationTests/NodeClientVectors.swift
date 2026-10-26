import Foundation
import OntClient
import OntCore
import Testing

private struct NodeVectors: Decodable {
    struct Record: Decodable {
        let id: String
        let family: String
        let inputJSON: String
        let swiftValid: Bool
        let summaryJSON: String?
    }
    let transactionHex: String
    let records: [Record]
}

private actor NodeVectorTransport: HTTPTransport {
    let value: JSONValue
    init(_ value: JSONValue) { self.value = value }
    func send(_ request: HTTPRequest) throws -> HTTPResponse {
        let body = try request.body.map { try JSONValue(json: $0) }
        let id = body?.objectValue?["id"] ?? .null
        let result: JSONValue = request.url.path == "/api/v1/block/height" ? .number(JSONNumber(integer: 7)) : value
        return HTTPResponse(
            statusCode: 200,
            body: try JSONValue.object(["id": id, "error": .number(JSONNumber(integer: 0)), "result": result]).encoded()
        )
    }
}

@Test func typedNodeResultsMatchActualPinnedGoClientManager() async throws {
    let url = try #require(
        Bundle.module.url(forResource: "node-client", withExtension: "json", subdirectory: "Fixtures"))
    let vectors = try JSONDecoder().decode(NodeVectors.self, from: Data(contentsOf: url))
    let transaction = try TransactionDocument(hex: vectors.transactionHex)
    var outputs: [JSONValue] = []
    for vector in vectors.records {
        let input = try JSONValue(json: Data(vector.inputJSON.utf8))
        let transport = NodeVectorTransport(input)
        let endpoint = try #require(URL(string: "http://127.0.0.1:12345"))
        let client = try NodeClient(backend: RPCClient(endpoint: endpoint, transport: transport))
        var output: [String: JSONValue] = ["id": .string(vector.id), "valid": .boolean(false)]
        do {
            let summary = try await summarizeNode(client, family: vector.family, transaction: transaction)
            #expect(vector.swiftValid, "Unexpected acceptance: \(vector.id)")
            #expect(try summary == JSONValue(json: Data(try #require(vector.summaryJSON).utf8)), "\(vector.id)")
            output["valid"] = .boolean(true)
            output["summaryJSON"] = .string(String(decoding: try summary.encoded(), as: UTF8.self))
        } catch {
            #expect(!vector.swiftValid, "Unexpected failure \(vector.id): \(error)")
        }
        outputs.append(.object(output))
        // REST has the same typed service with three explicitly unsupported cross-chain queries.
        if !["crossStatesProof", "leaves", "message", "height"].contains(vector.family) {
            let rest = try NodeClient(backend: RESTClient(endpoint: endpoint, transport: transport))
            if vector.swiftValid {
                let summary = try await summarizeNode(rest, family: vector.family, transaction: transaction)
                #expect(
                    try summary == JSONValue(json: Data(try #require(vector.summaryJSON).utf8)), "REST \(vector.id)")
            } else {
                await #expect(throws: (any Error).self) {
                    try await summarizeNode(rest, family: vector.family, transaction: transaction)
                }
            }
        }
    }
    if let path = ProcessInfo.processInfo.environment["ONT_NODE_CLIENT_RECORDS"] {
        try JSONValue.array(outputs).encoded().write(to: URL(fileURLWithPath: path))
    }
}

private func number<T: BinaryInteger>(_ value: T) throws -> JSONValue { .number(try JSONNumber(String(value))) }
private func eventSummary(_ value: SmartContractEvent?) throws -> JSONValue {
    guard let value else { return .null }
    return .object([
        "TxHash": .string(value.transactionHash), "State": try number(value.state),
        "GasConsumed": try number(value.gasConsumed),
        "Notify": .array(
            value.notifications.map { item in
                guard let item else { return .null }
                return .object(["ContractAddress": .string(item.contractAddress), "States": item.states])
            }),
    ])
}
private func resultSummary(_ value: VMResult?) throws -> JSONValue {
    guard let value else { return .null }
    switch value {
    case .array(let values): return .array(try values.map { try resultSummary($0) })
    case .scalar:
        let bytes = try? value.bytes()
        return .object([
            "boolean": .boolean(try value.boolean()), "bytes": bytes.map { .string(Hex.encode($0)) } ?? .null,
        ])
    }
}
private func summarizeNode(_ client: NodeClient, family: String, transaction: TransactionDocument) async throws
    -> JSONValue
{
    let hash = try Hash256(hex: String(repeating: "01", count: 32))
    let address = try Address(hex: String(repeating: "01", count: 20))
    switch family {
    case "version": return .string(try await client.version())
    case "network": return try number(await client.networkID())
    case "height": return try number(await client.currentBlockHeight())
    case "best": return .string(try await client.currentBlockHash().hex)
    case "hash": return .string(try await client.blockHash(height: 7).hex)
    case "transactionHeight": return try number(await client.blockHeight(transaction: hash))
    case "blockInfo": return try await client.blockInfo(height: 7)
    case "block": return .string(try await client.block(.height(7)).hash.hex)
    case "blockByHash": return .string(try await client.block(.hash(hash)).hash.hex)
    case "transaction": return .string(try await client.transaction(hash).hash.hex)
    case "storage": return .string(try Hex.encode(await client.storage(contract: address, key: Data([1]))))
    case "contract": return try await client.contract(address).map { .string(Hex.encode($0.serialized)) } ?? .null
    case "event": return try eventSummary(await client.events(transaction: hash))
    case "eventList":
        guard let values = try await client.eventsInBlock(height: 7) else { return .null }
        return .array(try values.map(eventSummary))
    case "blockHashes":
        let value = try await client.blockTransactions(height: 7)
        return .object([
            "Hash": .string(value.hash.hex), "Height": try number(value.height),
            "Transactions": .array(value.transactions.map { .string($0.hex) }),
        ])
    case "mempoolState":
        let value = try await client.mempoolState(transaction: hash)
        return .object([
            "State": .array(
                try value.items.map { item in
                    guard let item else { return .null }
                    return .object([
                        "Height": try number(item.height), "Type": try number(item.validatorType),
                        "ErrCode": try number(item.errorCode),
                    ])
                })
        ])
    case "mempoolCount":
        let value = try await client.mempoolCount()
        return .object(["Verified": try number(value.verified), "Verifing": try number(value.verifying)])
    case "merkleProof":
        let value = try await client.merkleProof(transaction: hash)
        return .object([
            "Type": .string(value.type), "TransactionsRoot": .string(value.transactionsRoot),
            "BlockHeight": try number(value.blockHeight), "CurBlockRoot": .string(value.currentBlockRoot),
            "CurBlockHeight": try number(value.currentBlockHeight),
            "TargetHashes": .array(value.targetHashes.map { .string($0) }),
        ])
    case "crossStatesProof":
        let value = try await client.crossStatesProof(height: 7, key: Data([1]))
        return .object(["Type": .string(value.type), "AuditPath": .string(value.auditPath)])
    case "leaves":
        let value = try await client.crossStatesLeafHashes(height: JSONNumber("7"))
        return .object(["Height": try number(value.height), "Hashes": .array(value.hashes.map { .string($0) })])
    case "message": return .string(try await client.crossChainMessage(height: 7))
    case "preExecute":
        let value = try await client.preExecute(transaction)
        return .object([
            "State": try number(value.state), "Gas": try number(value.gas), "Result": try resultSummary(value.result),
        ])
    case "broadcast": return .string(try await client.broadcastUnverified(transaction).hex)
    default: throw NodeClientError.invalidResult
    }
}
