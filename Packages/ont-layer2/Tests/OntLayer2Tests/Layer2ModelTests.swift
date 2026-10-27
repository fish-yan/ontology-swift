import Foundation
import OntClient
import OntCore
import OntCrypto
import OntLayer2
import OntSDK
import Testing

@Test func layer2ModelsAndRequestsMatchActualGoDecodersAndAllThreeTransports() async throws {
    let fixtures = try Layer2ModelVectors.load()
    #expect(fixtures.headers.count == 186 && fixtures.blocks.count == 183)
    #expect(fixtures.requests.count == 9 && fixtures.systemID == Layer2SDK.systemID)
    var headerOutput: [JSONValue] = []
    for r in fixtures.headers {
        var actual: Layer2Header?
        do { actual = try Layer2Header(serialized: Hex.decode(r.hex)) } catch {}
        #expect((actual != nil) == r.swiftAccepted, "header \(r.id): \(r.source)")
        if let h = actual {
            #expect(Hex.encode(h.serialized) == r.hex)
            let projection = layer2HeaderProjection(h)
            #expect(try projection == JSONValue(json: Data(r.projection.utf8)))
            headerOutput.append(
                layer2Fresh(
                    r.id, accepted: true, encoded: Hex.encode(h.serialized), projection: try layer2Text(projection)))
        } else {
            headerOutput.append(layer2Fresh(r.id, accepted: false))
        }
    }
    var blockOutput: [JSONValue] = []
    for r in fixtures.blocks {
        var actual: Layer2Block?
        do { actual = try Layer2Block(serialized: Hex.decode(r.hex)) } catch {}
        #expect((actual != nil) == r.swiftAccepted, "block \(r.id): \(r.source)")
        if let block = actual {
            #expect(Hex.encode(block.serialized) == r.hex)
            let projection = layer2BlockProjection(block)
            #expect(try projection == JSONValue(json: Data(r.projection.utf8)))
            let rpcJSON = try JSONValue.string(r.hex).encoded()
            #expect(try Layer2Block.decodeRPCResult(rpcJSON) == block)
            blockOutput.append(
                layer2Fresh(
                    r.id, accepted: true, encoded: Hex.encode(block.serialized), projection: try layer2Text(projection))
            )
        } else {
            blockOutput.append(layer2Fresh(r.id, accepted: false))
        }
    }
    var keyOutput: [JSONValue] = []
    for r in fixtures.storageKeys {
        var actual: Data?
        do { actual = try Layer2StorageKey.encode(contractHex: r.contract, key: Hex.decode(r.key)) } catch {}
        #expect((actual != nil) == r.swiftAccepted)
        if let actual { #expect(Hex.encode(actual) == r.encoded) }
        keyOutput.append(layer2Fresh(r.id, accepted: actual != nil, encoded: actual.map(Hex.encode) ?? ""))
    }
    var responseOutput: [JSONValue] = []
    for r in fixtures.responses {
        var actual: Layer2ProofResponse?
        do { actual = try Layer2ProofResponse(json: Data(r.input.utf8)) } catch {}
        #expect((actual != nil) == r.swiftAccepted, "response \(r.id)")
        if let response = actual {
            let projection = layer2ResponseProjection(response)
            #expect(try projection == JSONValue(json: Data(r.projection.utf8)))
            #expect(try response.jsonValue == JSONValue(json: Data(r.input.utf8)))
            responseOutput.append(
                layer2Fresh(
                    r.id, accepted: true, encoded: String(decoding: try response.encoded(), as: UTF8.self),
                    projection: try layer2Text(projection)))
        } else {
            responseOutput.append(layer2Fresh(r.id, accepted: false))
        }
    }
    var requestOutput: [JSONValue] = []
    for r in fixtures.requests {
        let result = try JSONValue(json: Data(r.response.utf8))
        let http = Layer2HTTPPeer(result: result)
        let socket = Layer2SocketPeer(result: result)
        let backend: any NodeQueryClient
        var session: WebSocketSession?
        if r.kind == "ws" {
            let ws = try WebSocketSession(endpoint: #require(URL(string: "ws://127.0.0.1:12345")), connector: socket)
            session = ws
            backend = ws
            try await ws.connect()
        } else if r.kind == "rpc" {
            backend = try RPCClient(endpoint: #require(URL(string: "http://127.0.0.1:12345")), transport: http)
        } else {
            backend = try RESTClient(endpoint: #require(URL(string: "http://127.0.0.1:12345")), transport: http)
        }
        let sdk = try Layer2SDK(backend: backend)
        let projection: JSONValue
        do {
            switch r.operation {
            case "height": projection = layer2BlockProjection(try await sdk.layer2.block(.height(9001)))
            case "hash":
                projection = layer2BlockProjection(
                    try await sdk.layer2.block(.hash(Hash256(hex: String(repeating: "01", count: 32)))))
            default: projection = layer2ResponseProjection(try await sdk.layer2.storeProof(key: Data([0, 255])))
            }
        } catch {
            await session?.close()
            throw error
        }
        await session?.close()
        let wire: String
        if r.kind == "ws" {
            var object = try #require(await socket.requests.first?.objectValue)
            object["Id"] = .string("fixture-id")
            wire = try layer2Text(.object(object))
            #expect(await socket.requests.count == 1)
            #expect(try JSONValue(json: Data(wire.utf8)) == JSONValue(json: Data(r.wire.utf8)))
        } else {
            let request = try #require(await http.requests.first)
            #expect(await http.requests.count == 1)
            if r.kind == "rpc" {
                let body = try #require(request.body)
                var object = try #require(JSONValue(json: body).objectValue)
                object["id"] = .string("fixture-id")
                wire = try layer2Text(.object(object))
                #expect(try JSONValue(json: Data(wire.utf8)) == JSONValue(json: Data(r.wire.utf8)))
            } else {
                let components = try #require(URLComponents(url: request.url, resolvingAgainstBaseURL: false))
                wire =
                    request.method.rawValue + " " + components.percentEncodedPath
                    + (components.percentEncodedQuery.map { "?" + $0 } ?? "")
                #expect(wire == r.wire)
            }
        }
        requestOutput.append(layer2Fresh(r.id, accepted: true, encoded: wire, projection: try layer2Text(projection)))
    }
    if let path = ProcessInfo.processInfo.environment["ONT_LAYER2_MODEL_RECORDS"] {
        try JSONValue.object([
            "headers": .array(headerOutput), "blocks": .array(blockOutput), "storageKeys": .array(keyOutput),
            "responses": .array(responseOutput), "requests": .array(requestOutput),
        ]).encoded().write(to: URL(fileURLWithPath: path))
    }
}

@Test func layer2HeaderParsingIsAtomicAndConstructionHonorsLimitsAndKeyValidation() throws {
    let fixtures = try Layer2ModelVectors.load()
    let record = try #require(fixtures.headers.first(where: { $0.source == "new zero-field header" }))
    let bytes = try Hex.decode(record.hex)
    for count in 0..<bytes.count {
        var reader = try BinaryReader(data: Data(bytes.prefix(count)))
        #expect(throws: (any Error).self) { try Layer2Header(reader: &reader) }
        #expect(reader.offset == 0)
    }
    var reader = try BinaryReader(data: bytes + Data([42]))
    let header = try Layer2Header(reader: &reader)
    #expect(reader.remainingCount == 1 && header.height == 321)
    #expect(try reader.readByte() == 42)
    #expect(throws: (any Error).self) { try Layer2Header(height: 1, encodedBookkeepers: [Data([0])]) }
    let low = try DecodingLimits(maximumInputBytes: bytes.count - 1)
    #expect(throws: EncodingError.limitExceeded) { try Layer2Header(height: 1, limits: low) }
    #expect(throws: EncodingError.limitExceeded) {
        try Layer2Header(height: 1, consensusPayload: Data([0, 1]), limits: DecodingLimits(maximumByteStringBytes: 1))
    }
    var invalidCount = BinaryWriter()
    invalidCount.writeBytes(header.serialized)
    invalidCount.writeInteger(UInt32.max)
    #expect(throws: EncodingError.limitExceeded) { try Layer2Block(serialized: invalidCount.data) }
    var nonCanonical = bytes
    nonCanonical.replaceSubrange(169..<170, with: [253, 0, 0])
    #expect(throws: EncodingError.nonCanonicalEncoding) { try Layer2Header(serialized: nonCanonical) }
    let block = try Layer2Block(header: header, transactions: [])
    #expect(throws: EncodingError.limitExceeded) { try Layer2Block(header: header, transactions: [], limits: low) }
    #expect(throws: (any Error).self) { try Layer2Block.decodeRPCResult(JSONValue.object([:]).encoded()) }
    let wrongRoot = try Layer2Header(transactionsRoot: Hash256(wireBytes: Data(repeating: 1, count: 32)), height: 1)
    #expect(throws: BlockDecodingError.mismatchedTransactionsRoot) {
        try Layer2Block(header: wrongRoot, transactions: [])
    }
    #expect(try Layer2Block(serialized: block.serialized) == block)
    // Hex text exceeds the default generic JSON string limit, while the binary
    // payload remains well inside the block's configured decoding policy.
    let largeHeader = try Layer2Header(height: 321, consensusPayload: Data(repeating: 3, count: 524_288))
    let largeBlock = try Layer2Block(header: largeHeader, transactions: [])
    let largeJSON = try JSONEncoder().encode(Hex.encode(largeBlock.serialized))
    #expect(largeJSON.count > 1024 * 1024)
    #expect(try Layer2Block.decodeRPCResult(largeJSON) == largeBlock)
    #expect(throws: (any Error).self) {
        try Layer2Block.decodeRPCResult(largeJSON, limits: DecodingLimits(maximumInputBytes: 1024))
    }

}

@Test func layer2StorageKeysAndResponseMetadataDoNotEstablishTrust() throws {
    let vectors = try Layer2ModelVectors.load()
    let r = try #require(vectors.responses.first(where: { $0.input.contains("extension") }))
    let response = try Layer2ProofResponse(json: Data(r.input.utf8))
    #expect(response.height == UInt32.max)
    #expect(try response.value() == Data([0, 255]))
    #expect(throws: (any Error).self) { try response.proof() }
    #expect(throws: (any Error).self) {
        try response.verify(key: Data(), trustedStateRoot: Data(repeating: 0, count: 32))
    }
    #expect(throws: EncodingError.limitExceeded) {
        try Layer2StorageKey.encode(contract: .ont, key: Data(), maximumBytes: 20)
    }
    #expect(try Layer2StorageKey.encode(key: Data([0, 255])) == Data([0, 255]))
    #expect(
        try Layer2StorageKey.encode(contract: .ont, key: Data([255])) == Data([5]) + Address.ont.wireBytes + Data([255])
    )
}

@Test func layer2SDKKeepsWalletOwnerAndContractServicesWithExplicitDomainBoundBroadcast() async throws {
    let backend = Layer2NodePeer()
    let configuration = try KeychainWalletConfiguration(service: "org.ont-sdk.layer2-construction-tests")
    let wallets = WalletRepository(configuration: configuration)
    let sdk = try Layer2SDK(backend: backend, wallets: wallets)
    #expect(sdk.node.signingDomain == .layer2 && Layer2SDK.systemID == 1)
    #expect(sdk.sdk.wallets === wallets)
    let draft = try sdk.sdk.ont.transferDraft(
        from: .ont, to: .ong, amount: 100, gasPrice: 500, gasLimit: 20_000, nonce: 77)
    #expect(await backend.queries.isEmpty)
    #expect(await backend.submissions.isEmpty)
    #expect(throws: NodeClientError.incompatibleSigningDomain) {
        try Layer2SDK(sdk: OntologySDK(node: NodeClient(backend: backend)))
    }
    let account = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([1]))
    let wrong = try await draft.signAll(using: [account])
    await #expect(throws: NodeClientError.incompatibleSigningDomain) { try await sdk.sdk.broadcast(wrong) }
    #expect(await backend.submissions.isEmpty)
    let signed = try await draft.signAll(using: [account], domain: .layer2)
    #expect(try await sdk.sdk.broadcast(signed) == signed.hash)
    #expect(await backend.submissions.count == 1)
}

@Test func layer2QueriesHonorCancellationLimitsChainBindingAndDoNotRetryOrBroadcast() async throws {
    let backend = Layer2NodePeer(fail: true)
    let sdk = try Layer2SDK(backend: backend)
    await #expect(throws: URLError.self) { try await sdk.layer2.storeProof(key: Data()) }
    #expect(await backend.queries.count == 1)
    #expect(await backend.submissions.isEmpty)
    let low = try Layer2SDK(backend: backend, limits: DecodingLimits(maximumByteStringBytes: 0))
    await #expect(throws: EncodingError.limitExceeded) { try await low.layer2.storeProof(key: Data([0])) }
    #expect(await backend.queries.count == 1)
    let cancel = Layer2NodePeer(cancelOnQuery: true)
    let cancellable = try Layer2SDK(backend: cancel)
    let task = Task { try await cancellable.layer2.storeProof(key: Data()) }
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(await cancel.queries.count == 1)
    let vectors = try Layer2ModelVectors.load()
    let eth = try #require(vectors.blocks.first(where: { $0.source.contains("Ethereum") }))
    let ethereumNode = Layer2NodePeer(response: .string(eth.hex))
    let binding = try NodeClient(backend: ethereumNode, signingDomain: .layer2, expectedEthereumChainID: 58)
    let bound = try Layer2Client(node: binding)
    await #expect(throws: NodeClientError.unexpectedEthereumChainID) { try await bound.block(.height(1)) }
    #expect(await ethereumNode.submissions.isEmpty)
    let failure = try await draftForFailure().signAll(
        using: [Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([1]))], domain: .layer2)
    do {
        _ = try await sdk.sdk.broadcast(failure)
        Issue.record("unexpected broadcast success")
    } catch let error as BroadcastFailure { #expect(error.transactionHash == failure.hash) }
    #expect(await backend.submissions.count == 1)
}
private func draftForFailure() throws -> TransactionDraft {
    try TransactionDraft.invokeNeo(code: Data([0x51]), gasPrice: 500, gasLimit: 20_000, nonce: 77)
}

@Test func layer2ProofResponseConnectsQueryAndVerifierOnlyWithExplicitTrustedRoot() async throws {
    let url = try #require(
        Bundle.module.url(forResource: "layer2-proof", withExtension: "json", subdirectory: "Fixtures"))
    let fixture = try JSONValue(json: Data(contentsOf: url))
    let records = try #require(fixture.objectValue?["records"]?.arrayValue)
    let record = try #require(records.first?.objectValue)
    func field(_ name: String) throws -> String { try #require(record[name]?.stringValue) }
    let key = try Hex.decode(field("key"))
    let value = try Hex.decode(field("value"))
    let root = try Hex.decode(field("root"))
    let wire = try Hex.decode(field("proof"))
    let backend = Layer2NodePeer(
        response: .object([
            "Type": .string("iavl"), "Proof": .string(try field("proof")), "Value": .string(try field("value")),
            "Height": .number(JSONNumber(integer: 1)), "untrustedRoot": .string(String(repeating: "00", count: 32)),
        ]))
    let sdk = try Layer2SDK(backend: backend)
    let response = try await sdk.layer2.storeProof(key: key)
    try response.verify(key: key, trustedStateRoot: root)
    try sdk.layer2.verifyStoreProof(key: key, value: value, serializedProof: wire, trustedStateRoot: root)
    #expect(throws: Layer2ProofError.rootMismatch) {
        try response.verify(key: key, trustedStateRoot: Data(repeating: 0, count: 32))
    }
    #expect(await backend.queries == [.storeProof(key: key)])
    #expect(await backend.submissions.isEmpty)
}
