import Foundation
import OntClient
import OntCore
import OntCrypto
import Testing

private actor ScriptedNode: NodeQueryClient {
    enum Failure: Error { case transient }
    var values: [JSONValue]
    private(set) var queries: [NodeQuery] = []
    private(set) var submissions: [(Data, Bool)] = []
    let submitValue: JSONValue
    let failSubmission: Bool
    init(values: [JSONValue] = [], submitValue: JSONValue = .null, failSubmission: Bool = false) {
        self.values = values
        self.submitValue = submitValue
        self.failSubmission = failSubmission
    }
    func query(_ query: NodeQuery) throws -> JSONValue {
        queries.append(query)
        guard !values.isEmpty else { throw Failure.transient }
        let next = values.removeFirst()
        if next == .string("transient") { throw Failure.transient }
        return next
    }
    func submit(serializedTransaction: Data, preExecute: Bool) throws -> JSONValue {
        submissions.append((serializedTransaction, preExecute))
        if failSubmission { throw URLError(.timedOut) }
        return submitValue
    }
}

@Test func typedNodeQueriesDecodeGoCoreModelsAndKeepNullRules() async throws {
    let node = ScriptedNode(values: [
        .string("v1"), .number(JSONNumber(integer: 58)), .number(JSONNumber(integer: 7)), .string(Hash256.zero.hex),
        .string("00ff"), .null, .null, .string(""), .array([.null]),
        .array([.number(JSONNumber(integer: 3)), .number(JSONNumber(integer: 4))]), .null, .null,
        .object(["Height": .number(JSONNumber(integer: 7)), "Hashes": .array([.string("arbitrary"), .null])]),
    ])
    let client = try NodeClient(backend: node)
    #expect(try await client.version() == "v1")
    #expect(try await client.networkID() == 58)
    #expect(try await client.currentBlockHeight() == 7)
    #expect(try await client.currentBlockHash() == .zero)
    #expect(try await client.storage(contract: .ont, key: Data([1])) == Data([0, 255]))
    #expect(try await client.contract(.ont) == nil)
    #expect(try await client.events(transaction: .zero) == nil)
    #expect(try await client.eventsInBlock(height: 7) == nil)
    #expect(try await client.eventsInBlock(height: 7) == [nil])
    let count = try await client.mempoolCount()
    #expect(count.verified == 3 && count.verifying == 4)
    #expect(try await client.merkleProof(transaction: .zero).blockHeight == 0)
    #expect(try await client.crossStatesProof(height: 7, key: Data()).auditPath == "")
    let leaves = try await client.crossStatesLeafHashes(height: JSONNumber("7"))
    #expect(leaves.height == 7 && leaves.hashes == ["arbitrary", ""])
}

@Test func nodeBroadcastIsExplicitChecksHashAndPreservesUncertainty() async throws {
    let draft = try TransactionDraft.invokeNeo(code: Data([0x51]), gasPrice: 500, gasLimit: 20000, nonce: 1)
    let account = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([1]))
    let signed = try await draft.signAll(using: [account])
    let node = ScriptedNode(submitValue: .string(signed.hash.hex))
    let client = try NodeClient(backend: node)
    #expect(await node.submissions.isEmpty)
    #expect(try await client.broadcast(signed) == signed.hash)
    let submissions = await node.submissions
    #expect(submissions.count == 1 && submissions[0].0 == signed.serialized && !submissions[0].1)
    let wrong = try NodeClient(backend: ScriptedNode(submitValue: .string(Hash256.zero.hex)))
    do {
        _ = try await wrong.broadcast(signed)
        Issue.record("Mismatched hash accepted")
    } catch let error as BroadcastFailure {
        #expect(error.transactionHash == signed.hash)
        #expect(
            error.underlyingError as? NodeClientError
                == .mismatchedTransactionHash(expected: signed.hash, received: .zero))
    }
    let failing = ScriptedNode(failSubmission: true)
    do {
        _ = try await NodeClient(backend: failing).broadcast(signed)
        Issue.record("Timeout accepted")
    } catch let error as BroadcastFailure {
        #expect(error.transactionHash == signed.hash && (error.underlyingError as? URLError)?.code == .timedOut)
    }
    #expect(await failing.submissions.count == 1)
    let layer2 = try NodeClient(backend: node, signingDomain: .layer2)
    await #expect(throws: NodeClientError.incompatibleSigningDomain) { try await layer2.broadcast(signed) }
    #expect(await node.submissions.count == 1)
    let rawNode = ScriptedNode(submitValue: .string(draft.hash.hex))
    #expect(try await NodeClient(backend: rawNode).broadcastUnverified(TransactionDocument(draft: draft)) == draft.hash)
    let ethereumURL = try #require(
        Bundle.module.url(forResource: "ethereum-transactions", withExtension: "json", subdirectory: "Fixtures"))
    let ethereumFixture = try JSONValue(json: Data(contentsOf: ethereumURL))
    let ethereumRecord = try #require(ethereumFixture.objectValue?["records"]?.arrayValue?.first?.objectValue)
    let ethereum = try LegacyEthereumTransaction(
        serialized: Hex.decode(#require(ethereumRecord["transactionHex"]?.stringValue)))
    let chainNode = ScriptedNode(submitValue: .string(ethereum.hash.hex))
    let wrongChain = try NodeClient(backend: chainNode, expectedEthereumChainID: ethereum.chainID + 1)
    await #expect(throws: NodeClientError.unexpectedEthereumChainID) { try await wrongChain.broadcast(ethereum) }
    let ethereumDocument = try TransactionDocument(serialized: ethereum.serialized)
    await #expect(throws: NodeClientError.unexpectedEthereumChainID) {
        try await wrongChain.broadcastUnverified(ethereumDocument)
    }
    await #expect(throws: NodeClientError.unexpectedEthereumChainID) {
        try await wrongChain.preExecute(ethereumDocument)
    }
    #expect(await chainNode.submissions.isEmpty)
    #expect(
        try await NodeClient(backend: chainNode, expectedEthereumChainID: ethereum.chainID).broadcast(ethereum)
            == ethereum.hash)
    let preNode = ScriptedNode(
        submitValue: try JSONValue(json: Data(#"{"State":1,"Gas":18446744073709551615,"Result":"01"}"#.utf8)))
    let result = try await NodeClient(backend: preNode).preExecute(draft)
    #expect(result.gas == UInt64.max && result.result == .scalar("01"))
    let preSubmissions = await preNode.submissions
    #expect(preSubmissions.count == 1 && preSubmissions[0].1)
}

@Test func nodeQueriesReuseFrozenDocumentsAndDecodeLargeHexWithoutJSONRecopy() async throws {
    let url = try #require(Bundle.module.url(forResource: "core", withExtension: "json", subdirectory: "Fixtures"))
    let root = try #require(JSONValue(json: Data(contentsOf: url)).objectValue)
    let block = try #require(root["rawBlocks"]?.arrayValue?.first?.objectValue?["wireHex"]?.stringValue)
    let transaction = try #require(root["rawTransactions"]?.arrayValue?.first?.objectValue?["wireHex"]?.stringValue)
    let node = ScriptedNode(values: [.string(block), .string(transaction)])
    let client = try NodeClient(backend: node)
    #expect(try await client.block(.height(1)).serialized == Hex.decode(block))
    #expect(try await client.transaction(.zero).serialized == Hex.decode(transaction))
    // A legal >1 MiB hex result bypasses the default generic JSON string limit.
    let deployment = try ContractDeployment(
        code: Data(repeating: 0x51, count: 600000), virtualMachine: .neo, metadata: DeploymentMetadata())
    let bigNode = ScriptedNode(values: [.string(Hex.encode(deployment.serialized))])
    #expect(try await NodeClient(backend: bigNode).contract(.ont) == deployment)
}

private actor LateNode: NodeQueryClient {
    private var continuation: CheckedContinuation<JSONValue, Never>?
    private var started = false
    private var observers: [CheckedContinuation<Void, Never>] = []
    private(set) var calls = 0
    func query(_ query: NodeQuery) async -> JSONValue { await suspend() }
    func submit(serializedTransaction: Data, preExecute: Bool) async -> JSONValue { await suspend() }
    private func suspend() async -> JSONValue {
        calls += 1
        started = true
        for observer in observers { observer.resume() }
        observers.removeAll()
        return await withCheckedContinuation { continuation = $0 }
    }
    func waitUntilStarted() async {
        if started { return }
        await withCheckedContinuation { observers.append($0) }
    }
    func finish(_ value: JSONValue) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}

@Test(.timeLimit(.minutes(1))) func nodeCancellationDiscardsLateQueriesAndPreservesDispatchedBroadcastHash()
    async throws
{
    let backend = LateNode()
    let client = try NodeClient(backend: backend)
    let query = Task { try await client.version() }
    await backend.waitUntilStarted()
    query.cancel()
    await backend.finish(.string("late response"))
    await #expect(throws: CancellationError.self) { try await query.value }

    let draft = try TransactionDraft.invokeNeo(code: Data([0x51]), gasPrice: 500, gasLimit: 20000, nonce: 1)
    let otherBackend = LateNode()
    let otherClient = try NodeClient(backend: otherBackend)
    let broadcast = Task { try await otherClient.broadcastUnverified(TransactionDocument(draft: draft)) }
    await otherBackend.waitUntilStarted()
    broadcast.cancel()
    await otherBackend.finish(.string(draft.hash.hex))
    do {
        _ = try await broadcast.value
        Issue.record("Cancelled broadcast accepted")
    } catch let failure as BroadcastFailure {
        #expect(failure.transactionHash == draft.hash)
        #expect(failure.underlyingError is CancellationError)
    }
    #expect(await otherBackend.calls == 1)

    let account = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([1]))
    let signed = try await draft.signAll(using: [account])
    for variant in 0...2 {
        let late = LateNode()
        let node = try NodeClient(backend: late)
        let preExecution = Task {
            switch variant {
            case 0: return try await node.preExecute(draft)
            case 1: return try await node.preExecute(TransactionDocument(draft: draft))
            default: return try await node.preExecute(signed)
            }
        }
        await late.waitUntilStarted()
        preExecution.cancel()
        await late.finish(.null)
        await #expect(throws: CancellationError.self) { try await preExecution.value }
        #expect(await late.calls == 1)
    }

    let untouched = ScriptedNode(values: [.string("v1")])
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await NodeClient(backend: untouched).version()
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(await untouched.queries.isEmpty)
    #expect(throws: JSONValueError.duplicateKey("hashes")) {
        try CrossStateLeafHashes(jsonValue: .object(["Hashes": .array([]), "Haſheſ": .array([])]))
    }
}
