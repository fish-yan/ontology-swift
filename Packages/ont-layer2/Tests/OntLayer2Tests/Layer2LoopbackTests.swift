import Foundation
import OntClient
import OntCore
import OntLayer2
import Testing

private func layer2LoopbackRootAndKey() throws -> (root: Data, key: Data) {
    let url = try #require(
        Bundle.module.url(forResource: "layer2-proof", withExtension: "json", subdirectory: "Fixtures"))
    let fixture = try JSONValue(json: Data(contentsOf: url))
    let records = try #require(fixture.objectValue?["records"]?.arrayValue)
    let record = try #require(records.first?.objectValue)
    let root = try #require(record["root"]?.stringValue)
    let key = try #require(record["key"]?.stringValue)
    return try (Hex.decode(root), Hex.decode(key))
}
private func layer2LoopbackURL(_ key: String, scheme: String) throws -> URL {
    let text = try #require(ProcessInfo.processInfo.environment[key])
    let url = try #require(URL(string: text))
    #expect(url.host == "127.0.0.1" && url.scheme == scheme && url.port != nil)
    return url
}
private func layer2AssertLiveQueries(_ client: Layer2Client) async throws {
    let trust = try layer2LoopbackRootAndKey()
    let byHeight = try await client.block(.height(9001))
    let byHash = try await client.block(.hash(Hash256(hex: String(repeating: "01", count: 32))))
    #expect(byHeight == byHash && byHeight.header.height == 9001)
    #expect(byHeight.transactions.count == 1)
    let response = try await client.storeProof(key: trust.key)
    #expect(response.height == 9001 && response.type == "iavl")
    try response.verify(key: trust.key, trustedStateRoot: trust.root)
    // The root comes independently from the frozen trust fixture. Neither the
    // response extension nor this unverified header can replace that anchor.
    #expect(throws: Layer2ProofError.rootMismatch) {
        try response.verify(key: trust.key, trustedStateRoot: byHeight.header.stateRoot.wireBytes)
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["ONT_LAYER2_HTTP_LOOPBACK_URL"] != nil))
func layer2FoundationRPCQueriesActualGoPeerAndUsesIndependentTrustRoot() async throws {
    let base = try layer2LoopbackURL("ONT_LAYER2_HTTP_LOOPBACK_URL", scheme: "http")
    let backend = try RPCClient(endpoint: base.appendingPathComponent("rpc"))
    try await layer2AssertLiveQueries(Layer2SDK(backend: backend).layer2)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["ONT_LAYER2_HTTP_LOOPBACK_URL"] != nil))
func layer2FoundationRESTQueriesActualGoPeerAndUsesIndependentTrustRoot() async throws {
    let base = try layer2LoopbackURL("ONT_LAYER2_HTTP_LOOPBACK_URL", scheme: "http")
    let backend = try RESTClient(endpoint: base)
    try await layer2AssertLiveQueries(Layer2SDK(backend: backend).layer2)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["ONT_LAYER2_WEBSOCKET_LOOPBACK_URL"] != nil))
func layer2FoundationWebSocketQueriesActualGoPeerAndClosesCleanly() async throws {
    let url = try layer2LoopbackURL("ONT_LAYER2_WEBSOCKET_LOOPBACK_URL", scheme: "ws")
    let session = try WebSocketSession(endpoint: url)
    do {
        try await session.connect()
        try await layer2AssertLiveQueries(Layer2SDK(backend: session).layer2)
    } catch {
        await session.close()
        throw error
    }
    await session.close()
    #expect(await session.state == .closed)
    #expect(await session.pendingRequestCount == 0)
}
