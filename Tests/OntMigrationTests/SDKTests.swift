import Foundation
import OntSDK
import Testing

private actor SDKTransport: HTTPTransport {
    private(set) var calls: [HTTPRequest] = []
    func send(_ request: HTTPRequest) throws -> HTTPResponse {
        calls.append(request)
        let body = try request.body.map { try JSONValue(json: $0) } ?? .null
        let fields = body.objectValue ?? [:]
        let parameters = fields["params"]?.arrayValue ?? []
        let transactionHex = parameters.first?.stringValue ?? fields["Data"]?.stringValue
        let preExecute =
            parameters.count == 2
            || URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems?.contains(where: {
                $0.name == "preExec" && $0.value == "1"
            }) == true
        let result: JSONValue
        if let transactionHex {
            if preExecute {
                result = .object([
                    "State": .number(JSONNumber(integer: 1)), "Gas": .number(JSONNumber(integer: 42)),
                    "Result": .string("01"),
                ])
            } else {
                result = .string(try TransactionDocument(hex: transactionHex).hash.hex)
            }
        } else {
            result = .string("sdk-version")
        }
        return HTTPResponse(
            statusCode: 200,
            body: try JSONValue.object([
                "id": fields["id"] ?? .string(""), "error": .number(JSONNumber(integer: 0)), "result": result,
            ]).encoded())
    }
}

@Test func sdkComposesServicesWithoutSideEffectsAndSelectsBackendsExplicitly() async throws {
    let transport = SDKTransport()
    let endpoint = try #require(URL(string: "http://127.0.0.1:12345"))
    let sdk = try OntologySDK(rpcEndpoint: endpoint, transport: transport)
    #expect(sdk.rpcClient?.endpoint == endpoint && sdk.restClient == nil && sdk.wallets == nil)
    let draft = try sdk.ont.transferDraft(from: .ont, to: .ong, amount: 100, gasPrice: 500, gasLimit: 20000, nonce: 1)
    let ong = sdk.nativeToken(.ong, format: .v2)
    #expect(ong.asset == .ong && ong.format == .v2 && ong.contractVersion == 0)
    #expect(sdk.ong.asset == .ong && sdk.ont.asset == .ont)
    #expect(sdk.oep4(at: .ong).address == .ong)
    #expect(await transport.calls.isEmpty)
    #expect(try await sdk.node.version() == "sdk-version")
    let result = try await sdk.preExecute(draft)
    #expect(result.gas == 42 && result.result == .scalar("01"))
    #expect(try await sdk.broadcastUnverified(TransactionDocument(draft: draft)) == draft.hash)
    let account = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([1]))
    let signed = try await draft.signAll(using: [account])
    #expect(try await sdk.broadcast(signed) == signed.hash)
    #expect(await transport.calls.count == 4)
    let replacement = try NodeClient(backend: RESTClient(endpoint: endpoint, transport: transport))
    let rest = sdk.using(replacement)
    #expect(rest.rpcClient == nil && rest.restClient?.endpoint == endpoint)
    #expect(sdk.rpcClient != nil && sdk.restClient == nil)
    #expect(try await rest.node.version() == "sdk-version")
    #expect(try await rest.preExecute(TransactionDocument(draft: draft)).gas == 42)
    #expect(try await rest.broadcast(signed) == signed.hash)
    let direct = try OntologySDK(restEndpoint: endpoint, transport: transport)
    #expect(direct.restClient != nil && direct.rpcClient == nil)
}

@Test func sdkSharesWalletOwnershipAndPropagatesConfigurationAndSigningDomain() async throws {
    let transport = SDKTransport()
    let endpoint = try #require(URL(string: "http://127.0.0.1:12345"))
    let repository = WalletRepository(storage: WalletTestStorage())
    let limits = try ContractParameterLimits(maximumBytes: 0)
    let sdk = try OntologySDK(rpcEndpoint: endpoint, transport: transport, wallets: repository, parameterLimits: limits)
    let copy = sdk.using(
        try NodeClient(backend: RESTClient(endpoint: endpoint, transport: transport), signingDomain: .layer2))
    #expect(copy.wallets === repository && sdk.wallets === repository)
    let document = try WalletDocument()
    let original = try await #require(sdk.wallets).create(walletID: "sdk-owned-wallet", document: document)
    let opened = try await #require(copy.wallets).open(walletID: "sdk-owned-wallet")
    #expect(original === opened)
    #expect(
        copy.parameterLimits == limits && copy.neoVM.parameterLimits == limits && copy.wasmVM.parameterLimits == limits)
    #expect(
        copy.native.parameterLimits == limits && copy.ont.native.parameterLimits == limits
            && copy.oep4(at: .ong).neoVM.parameterLimits == limits)
    #expect(copy.ont.native.node.signingDomain == .layer2 && copy.neoVM.node.signingDomain == .layer2)
    #expect(throws: ContractParameterError.limitExceeded) {
        try copy.neoVM.invocation(contract: .ont, parameters: [], gasPrice: 0, gasLimit: 0)
    }
    #expect(await transport.calls.isEmpty)
    let draft = try TransactionDraft.invokeNeo(code: Data([0x51]), gasPrice: 1, gasLimit: 2, nonce: 3)
    let account = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([1]))
    let signed = try await draft.signAll(using: [account])
    await #expect(throws: NodeClientError.incompatibleSigningDomain) { try await copy.broadcast(signed) }
    #expect(await transport.calls.isEmpty)
}
