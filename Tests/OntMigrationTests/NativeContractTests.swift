import BigInt
import Foundation
import OntClient
import OntContracts
import OntCore
import OntCrypto
import Testing

private struct NativeServiceVectors: Decodable {
    struct Transaction: Decodable {
        let id: String
        let asset: String
        let format: String
        let operation: String
        let amount: String
        let nonce: UInt32
        let signerCount: Int
        let unsignedHex: String
        let signedUnsignedHex: String
        let hashHex: String
    }
    struct Query: Decodable {
        let id: String
        let asset: String
        let format: String
        let operation: String
        let responseJSON: String
        let nonce: UInt32
        let unsignedHex: String
        let swiftAccepted: Bool
        let value: String?
    }
    let publishedTestKeys: [String]
    let transactions: [Transaction]
    let queries: [Query]
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "native-contracts", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

private actor NativeServiceNode: NodeQueryClient {
    let response: JSONValue
    let reject: Bool
    let domain: TransactionSigningDomain
    private(set) var submissions: [(Data, Bool)] = []
    init(response: JSONValue = .null, reject: Bool = false, domain: TransactionSigningDomain = .ontology) {
        self.response = response
        self.reject = reject
        self.domain = domain
    }
    func query(_ query: NodeQuery) throws -> JSONValue { throw NodeClientError.invalidResult }
    func submit(serializedTransaction: Data, preExecute: Bool) throws -> JSONValue {
        submissions.append((serializedTransaction, preExecute))
        if reject { throw URLError(.timedOut) }
        if preExecute { return response }
        let signed = try SignedTransaction(serialized: serializedTransaction, domain: domain)
        return .string(signed.hash.hex)
    }
}

@Test func nativeTokenTransactionsMatchGoAcrossBothAssetsAndFormats() async throws {
    let vectors = try NativeServiceVectors.load()
    #expect(vectors.transactions.count == 58)
    let accounts = try vectors.publishedTestKeys.map { try Account(privateKeyBytes: Hex.decode($0)) }
    try #require(accounts.count == 3)
    let payer = accounts[0]
    let owner = accounts[1]
    let recipient = accounts[2]
    var outputs: [JSONValue] = []
    for record in vectors.transactions {
        let backend = NativeServiceNode()
        let service = try NativeTokenContract(
            asset: NativeAsset(symbol: record.asset), format: record.format == "v1" ? .v1 : .v2,
            node: NodeClient(backend: backend))
        let amount = try #require(BigInt(record.amount))
        let draft: TransactionDraft
        let transfers =
            record.operation == "emptyMulti"
            ? []
            : [
                NativeTokenTransfer(from: owner.address, to: recipient.address, amount: amount),
                NativeTokenTransfer(from: owner.address, to: payer.address, amount: 1),
            ]
        switch record.operation {
        case "transfer":
            draft = try service.transferDraft(
                from: owner.address, to: recipient.address, amount: amount, gasPrice: 500, gasLimit: 20000,
                nonce: record.nonce)
        case "multi", "emptyMulti":
            draft = try service.multiTransferDraft(transfers, gasPrice: 500, gasLimit: 20000, nonce: record.nonce)
        case "approve":
            draft = try service.approveDraft(
                owner: owner.address, spender: recipient.address, amount: amount, gasPrice: 500, gasLimit: 20000,
                nonce: record.nonce)
        case "transferFrom":
            draft = try service.transferFromDraft(
                sender: owner.address, from: recipient.address, to: payer.address, amount: amount, gasPrice: 500,
                gasLimit: 20000, nonce: record.nonce)
        case "withdraw":
            draft = try service.withdrawalDraft(
                for: owner.address, amount: amount, gasPrice: 500, gasLimit: 20000, nonce: record.nonce)
        default: throw NativePayloadError.unsupportedPayload
        }
        #expect(Hex.encode(draft.unsignedBytes) == record.unsignedHex, "\(record.id)")
        #expect(await backend.submissions.isEmpty)
        let hash: Hash256
        switch record.operation {
        case "transfer":
            hash = try await service.transfer(
                from: owner, to: recipient.address, amount: amount, gasPrice: 500, gasLimit: 20000, payer: payer,
                nonce: record.nonce)
        case "multi", "emptyMulti":
            hash = try await service.multiTransfer(
                transfers, gasPrice: 500, gasLimit: 20000, signers: record.signerCount == 1 ? [owner] : [payer, owner],
                nonce: record.nonce)
        case "approve":
            hash = try await service.approve(
                owner: owner, spender: recipient.address, amount: amount, gasPrice: 500, gasLimit: 20000, payer: payer,
                nonce: record.nonce)
        case "transferFrom":
            hash = try await service.transferFrom(
                sender: owner, from: recipient.address, to: payer.address, amount: amount, gasPrice: 500,
                gasLimit: 20000, payer: payer, nonce: record.nonce)
        case "withdraw":
            hash = try await service.withdrawONG(
                account: owner, amount: amount, gasPrice: 500, gasLimit: 20000, payer: payer, nonce: record.nonce)
        default: throw NativePayloadError.unsupportedPayload
        }
        let requests = await backend.submissions
        try #require(requests.count == 1)
        #expect(!requests[0].1)
        let signed = try SignedTransaction(serialized: requests[0].0)
        #expect(Hex.encode(signed.draft.unsignedBytes) == record.signedUnsignedHex)
        #expect(hash.hex == record.hashHex)
        outputs.append(
            .object([
                "id": .string(record.id), "unsignedHex": .string(Hex.encode(draft.unsignedBytes)),
                "signedHex": .string(Hex.encode(requests[0].0)), "hashHex": .string(hash.hex),
            ]))
    }
    if let path = ProcessInfo.processInfo.environment["ONT_NATIVE_TOKEN_RECORDS"] {
        try JSONValue.array(outputs).encoded().write(to: URL(fileURLWithPath: path))
    }
}

@Test func nativeTokenQueriesMatchGoAndRejectFaultsAndLossyIntegers() async throws {
    let vectors = try NativeServiceVectors.load()
    #expect(vectors.queries.count == 286)
    let owner = try Account(privateKeyBytes: Hex.decode(vectors.publishedTestKeys[1])).address
    let recipient = try Account(privateKeyBytes: Hex.decode(vectors.publishedTestKeys[2])).address
    var outputs: [JSONValue] = []
    for record in vectors.queries {
        let backend = NativeServiceNode(response: try JSONValue(json: Data(record.responseJSON.utf8)))
        let service = try NativeTokenContract(
            asset: NativeAsset(symbol: record.asset), format: record.format == "v1" ? .v1 : .v2,
            node: NodeClient(backend: backend))
        var value = ""
        var accepted = false
        do {
            switch record.operation {
            case "balance": value = try await String(service.balance(of: owner, nonce: record.nonce))
            case "allowance":
                value = try await String(service.allowance(owner: owner, spender: recipient, nonce: record.nonce))
            case "unbound": value = try await String(service.unboundONG(for: owner, nonce: record.nonce))
            case "totalSupply": value = try await String(service.totalSupply(nonce: record.nonce))
            case "decimals": value = try await String(service.decimals(nonce: record.nonce))
            case "name": value = try Hex.encode(await service.nameBytes(nonce: record.nonce))
            case "symbol": value = try Hex.encode(await service.symbolBytes(nonce: record.nonce))
            default: throw NativePayloadError.unsupportedPayload
            }
            accepted = true
            #expect(record.swiftAccepted && value == (record.value ?? ""), "\(record.id)")
        } catch { #expect(!record.swiftAccepted, "\(record.id): \(error)") }
        let requests = await backend.submissions
        try #require(requests.count == 1)
        #expect(requests[0].1)
        let draft = try TransactionEnvelope(serialized: requests[0].0).draft
        #expect(Hex.encode(draft.unsignedBytes) == record.unsignedHex, "\(record.id)")
        outputs.append(
            .object([
                "id": .string(record.id), "unsignedHex": .string(Hex.encode(draft.unsignedBytes)),
                "accepted": .boolean(accepted), "value": .string(value),
            ]))
    }
    if let path = ProcessInfo.processInfo.environment["ONT_NATIVE_QUERY_RECORDS"] {
        try JSONValue.array(outputs).encoded().write(to: URL(fileURLWithPath: path))
    }
}

private struct NativeDecliningSigner: TransactionSigner {
    enum Failure: Error { case declined }
    let publicKey: PublicKey
    let scheme: SignatureScheme = .sha256ECDSA
    func sign(_ input: SigningInput) throws -> Signature { throw Failure.declined }
}

@Test func nativeServicesValidateBeforeBroadcastAndPreserveNetworkFailures() async throws {
    let account = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([1]))
    let backend = NativeServiceNode()
    let node = try NodeClient(backend: backend)
    let ont = NativeTokenContract(asset: .ont, node: node)
    let ong = NativeTokenContract(asset: .ong, node: node)
    for amount in [BigInt(-1), BigInt(1) << 64] {
        #expect(throws: NativeTokenError.invalidAmount) {
            try ont.transferDraft(from: account.address, to: .ont, amount: amount, gasPrice: 1, gasLimit: 2)
        }
        await #expect(throws: NativeTokenError.invalidAmount) {
            try await ong.approve(owner: account, spender: .ont, amount: amount, gasPrice: 1, gasLimit: 2)
        }
    }
    #expect(throws: NativeTokenError.requiresONG) {
        try ont.withdrawalDraft(for: .ont, amount: 1, gasPrice: 1, gasLimit: 2)
    }
    await #expect(throws: NativeTokenError.requiresONG) { try await ont.unboundONG(for: .ont) }
    let signer = NativeDecliningSigner(publicKey: account.publicKey)
    await #expect(throws: NativeDecliningSigner.Failure.declined) {
        try await ong.withdrawONG(account: signer, amount: 1, gasPrice: 1, gasLimit: 2)
    }
    await #expect(throws: TransactionError.emptySignerSet) {
        try await ong.multiTransfer([], gasPrice: 1, gasLimit: 2, signers: [])
    }
    let tight = NativeTokenContract(
        asset: .ont, node: node, parameterLimits: try ContractParameterLimits(maximumBytes: 0))
    await #expect(throws: OntCore.EncodingError.limitExceeded) {
        try await tight.transfer(from: signer, to: .ont, amount: 1, gasPrice: 1, gasLimit: 2)
    }
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await ont.transfer(from: account, to: .ont, amount: 1, gasPrice: 1, gasLimit: 2)
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(await backend.submissions.isEmpty)

    let domainBackend = NativeServiceNode(domain: .layer2)
    let domainService = NativeTokenContract(
        asset: .ong, format: .v2, node: try NodeClient(backend: domainBackend, signingDomain: .layer2))
    for payer: Account? in [nil, account] {
        _ = try await domainService.transfer(
            from: account, to: .ont, amount: 1, gasPrice: 1, gasLimit: 2, payer: payer, nonce: 9)
    }
    let domainRequests = await domainBackend.submissions
    #expect(domainRequests.count == 2)
    for request in domainRequests {
        let transaction = try SignedTransaction(serialized: request.0, domain: .layer2)
        #expect(transaction.draft.payer == account.address && transaction.draft.extraSigners.isEmpty)
        #expect(transaction.witnesses.count == 1)
        #expect(throws: (any Error).self) { try SignedTransaction(serialized: request.0, domain: .ontology) }
    }
    let failing = NativeServiceNode(reject: true)
    let failingService = NativeTokenContract(asset: .ong, node: try NodeClient(backend: failing))
    let draft = try failingService.transferDraft(
        from: account.address, to: .ont, amount: 1, gasPrice: 1, gasLimit: 2, nonce: 7)
    do {
        _ = try await failingService.transfer(from: account, to: .ont, amount: 1, gasPrice: 1, gasLimit: 2, nonce: 7)
        Issue.record("Node failure accepted")
    } catch let failure as BroadcastFailure {
        #expect(failure.transactionHash == (try draft.settingPayer(account.address).hash))
        #expect((failure.underlyingError as? URLError)?.code == .timedOut)
    }
    #expect(await failing.submissions.count == 1)
    await #expect(throws: URLError.self) { try await failingService.balance(of: .ont) }
    #expect(await failing.submissions.count == 2)
}

@Test func nativeStringsPreserveBytesAndGenericServiceUsesExplicitNativeVersion() async throws {
    let good = NativeServiceNode(response: try JSONValue(json: Data(#"{"State":1,"Gas":0,"Result":"4f4e54"}"#.utf8)))
    let token = NativeTokenContract(asset: .ont, format: .v2, node: try NodeClient(backend: good))
    #expect(try await token.name() == "ONT")
    #expect(try await token.symbol() == "ONT")
    let invalid = NativeServiceNode(response: try JSONValue(json: Data(#"{"State":1,"Gas":0,"Result":"ff00"}"#.utf8)))
    let binary = NativeTokenContract(asset: .ong, node: try NodeClient(backend: invalid))
    #expect(try await binary.nameBytes() == Data([255, 0]))
    await #expect(throws: OntCore.EncodingError.invalidUTF8) { try await binary.name() }
    await #expect(throws: OntCore.EncodingError.invalidUTF8) { try await binary.symbol() }

    let account = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([1]))
    let backend = NativeServiceNode(response: try JSONValue(json: Data(#"{"State":0,"Gas":0,"Result":"01"}"#.utf8)))
    let service = NativeContract(node: try NodeClient(backend: backend))
    let draft = try service.invocation(
        contract: .ont, version: 255, method: Data([0xff, 0]), parameters: [], gasPrice: 500, gasLimit: 20000, nonce: 1)
    #expect(await backend.submissions.isEmpty)
    let hash = try await service.invoke(
        contract: .ont, version: 255, method: Data([0xff, 0]), parameters: [], gasPrice: 500, gasLimit: 20000,
        signers: [account], nonce: 1)
    #expect(hash == (try draft.settingPayer(account.address).hash))
    let result = try await service.preExecute(
        contract: .ont, version: 255, method: Data([0xff, 0]), parameters: [], nonce: 1)
    #expect(result.state == 0 && result.result == .scalar("01"))
    let requests = await backend.submissions
    try #require(requests.count == 2)
    #expect(!requests[0].1 && requests[1].1)
    let simulation = try TransactionEnvelope(serialized: requests[1].0).draft
    #expect(simulation.gasLimit == 0 && simulation.gasPrice == 0)
    #expect(simulation.payload == draft.payload)
}
