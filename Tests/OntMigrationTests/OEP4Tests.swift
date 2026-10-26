import BigInt
import Foundation
import OntClient
import OntContracts
import OntCore
import OntCrypto
import Testing

private struct OEP4Vectors: Decodable {
    struct Transaction: Decodable {
        let id: String
        let operation: String
        let amount: String
        let payer: Bool
        let members: Int
        let threshold: Int
        let nonce: UInt32
        let unsignedHex: String
        let signedUnsignedHex: String
        let hashHex: String
        let goOriginalUnsignedHex: String?
    }
    struct Query: Decodable {
        let id: String
        let operation: String
        let responseJSON: String
        let unsignedHex: String
        let swiftAccepted: Bool
        let value: String
    }
    struct EventSummary: Codable, Equatable {
        let nameHex: String
        let fromHex: String
        let toHex: String
        let amount: String
        let description: String
        init(_ event: OEP4TransferEvent) {
            nameHex = Hex.encode(event.nameBytes)
            fromHex = event.from.hex
            toHex = event.to.hex
            amount = String(event.amount)
            description = event.description
        }
    }
    struct Event: Decodable {
        let id: String
        let block: Bool
        let responseJSON: String
        let expected: [EventSummary]
    }
    let contractHex: String
    let publishedTestKeys: [String]
    let transactions: [Transaction]
    let queries: [Query]
    let events: [Event]
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "oep4-contracts", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

private actor OEP4Node: NodeQueryClient {
    let response: JSONValue
    let reject: Bool
    let domain: TransactionSigningDomain
    private(set) var submissions: [(Data, Bool)] = []
    private(set) var queries: [NodeQuery] = []
    init(response: JSONValue = .null, reject: Bool = false, domain: TransactionSigningDomain = .ontology) {
        self.response = response
        self.reject = reject
        self.domain = domain
    }
    func query(_ query: NodeQuery) throws -> JSONValue {
        queries.append(query)
        if reject { throw URLError(.timedOut) }
        return response
    }
    func submit(serializedTransaction: Data, preExecute: Bool) throws -> JSONValue {
        submissions.append((serializedTransaction, preExecute))
        if reject { throw URLError(.timedOut) }
        if preExecute { return response }
        return .string(try SignedTransaction(serialized: serializedTransaction, domain: domain).hash.hex)
    }
}

@Test func oep4ServicesMatchGoTransactionsQueriesAndCorrectedEventSemantics() async throws {
    let vectors = try OEP4Vectors.load()
    #expect(vectors.transactions.count == 39 && vectors.queries.count == 55 && vectors.events.count == 15)
    let address = try Address(hex: vectors.contractHex)
    let accounts = try vectors.publishedTestKeys.map { try Account(privateKeyBytes: Hex.decode($0)) }
    try #require(accounts.count == 3)
    let payer = accounts[0]
    let owner = accounts[1]
    let to = accounts[2]
    var transactionOutputs: [JSONValue] = []
    for record in vectors.transactions {
        let backend = OEP4Node()
        let service = OEP4Contract(address: address, node: try NodeClient(backend: backend))
        let amount = try #require(BigInt(record.amount))
        let signers = record.members == 3 ? [owner, payer, to] : [owner, payer]
        let from: Address
        if record.members > 0 {
            from = try VerificationProgram(publicKeys: signers.map(\.publicKey), threshold: record.threshold).address
        } else {
            from = owner.address
        }
        let transfers = [
            OEP4Transfer(from: payer.address, to: to.address, amount: amount),
            OEP4Transfer(from: owner.address, to: payer.address, amount: 1),
        ]
        let draft: TransactionDraft
        switch record.operation {
        case "Transfer", "MultiSignTransfer":
            draft = try service.transferDraft(
                from: from, to: to.address, amount: amount, gasPrice: 2500, gasLimit: 500000, nonce: record.nonce)
        case "Approve", "MultiSignApprove":
            draft = try service.approveDraft(
                owner: from, spender: to.address, amount: amount, gasPrice: 2500, gasLimit: 500000, nonce: record.nonce)
        case "TransferFrom", "MultiSignTransferFrom":
            draft = try service.transferFromDraft(
                spender: from, from: payer.address, to: to.address, amount: amount, gasPrice: 2500, gasLimit: 500000,
                nonce: record.nonce)
        case "TransferMulti":
            draft = try service.multiTransferDraft(transfers, gasPrice: 2500, gasLimit: 500000, nonce: record.nonce)
        default: throw OEP4Error.emptyTransfers
        }
        #expect(Hex.encode(draft.unsignedBytes) == record.unsignedHex, "\(record.id)")
        if let original = record.goOriginalUnsignedHex { #expect(original != record.unsignedHex) }
        #expect(await backend.submissions.isEmpty)
        let hash: Hash256
        switch record.operation {
        case "Transfer":
            hash = try await service.transfer(
                from: owner, to: to.address, amount: amount, gasPrice: 2500, gasLimit: 500000,
                payer: record.payer ? payer : nil, nonce: record.nonce)
        case "Approve":
            hash = try await service.approve(
                owner: owner, spender: to.address, amount: amount, gasPrice: 2500, gasLimit: 500000,
                payer: record.payer ? payer : nil, nonce: record.nonce)
        case "TransferFrom":
            hash = try await service.transferFrom(
                spender: owner, from: payer.address, to: to.address, amount: amount, gasPrice: 2500, gasLimit: 500000,
                payer: record.payer ? payer : nil, nonce: record.nonce)
        case "TransferMulti":
            hash = try await service.multiTransfer(
                transfers, signers: [payer, owner], gasPrice: 2500, gasLimit: 500000, nonce: record.nonce)
        case "MultiSignTransfer":
            hash = try await service.multisignTransfer(
                signers: signers, threshold: record.threshold, to: to.address, amount: amount, gasPrice: 2500,
                gasLimit: 500000, nonce: record.nonce)
        case "MultiSignApprove":
            hash = try await service.multisignApprove(
                signers: signers, threshold: record.threshold, spender: to.address, amount: amount, gasPrice: 2500,
                gasLimit: 500000, nonce: record.nonce)
        case "MultiSignTransferFrom":
            hash = try await service.multisignTransferFrom(
                signers: signers, threshold: record.threshold, from: payer.address, to: to.address, amount: amount,
                gasPrice: 2500, gasLimit: 500000, nonce: record.nonce)
        default: throw OEP4Error.emptyTransfers
        }
        let requests = await backend.submissions
        try #require(requests.count == 1)
        #expect(!requests[0].1)
        let signed = try SignedTransaction(serialized: requests[0].0)
        #expect(Hex.encode(signed.draft.unsignedBytes) == record.signedUnsignedHex)
        #expect(hash.hex == record.hashHex)
        transactionOutputs.append(
            .object([
                "id": .string(record.id), "unsignedHex": .string(Hex.encode(draft.unsignedBytes)),
                "signedHex": .string(Hex.encode(requests[0].0)), "hashHex": .string(hash.hex),
            ]))
    }
    var queryOutputs: [JSONValue] = []
    for record in vectors.queries {
        let backend = OEP4Node(response: try JSONValue(json: Data(record.responseJSON.utf8)))
        let service = OEP4Contract(address: address, node: try NodeClient(backend: backend))
        var value = ""
        var accepted = false
        do {
            switch record.operation {
            case "name": value = try Hex.encode(await service.nameBytes(nonce: 77))
            case "symbol": value = try Hex.encode(await service.symbolBytes(nonce: 77))
            case "decimals": value = try await String(service.decimals(nonce: 77))
            case "totalSupply": value = try await String(service.totalSupply(nonce: 77))
            case "balanceOf": value = try await String(service.balance(of: owner.address, nonce: 77))
            default: throw OEP4Error.missingResult
            }
            accepted = true
            #expect(record.swiftAccepted && value == record.value, "\(record.id)")
        } catch { #expect(!record.swiftAccepted, "\(record.id): \(error)") }
        let requests = await backend.submissions
        try #require(requests.count == 1)
        #expect(requests[0].1)
        let draft = try TransactionEnvelope(serialized: requests[0].0).draft
        #expect(Hex.encode(draft.unsignedBytes) == record.unsignedHex)
        queryOutputs.append(
            .object([
                "id": .string(record.id), "unsignedHex": .string(Hex.encode(draft.unsignedBytes)),
                "accepted": .boolean(accepted), "value": .string(value),
            ]))
    }
    var eventOutputs: [JSONValue] = []
    for record in vectors.events {
        let backend = OEP4Node(response: try JSONValue(json: Data(record.responseJSON.utf8)))
        let service = OEP4Contract(address: address, node: try NodeClient(backend: backend))
        let events =
            try await record.block ? service.transferEvents(blockHeight: 7) : service.transferEvents(transaction: .zero)
        let summaries = events.map(OEP4Vectors.EventSummary.init)
        #expect(summaries == record.expected, "\(record.id)")
        #expect(await backend.queries == (record.block ? [.eventsInBlock(height: 7)] : [.events(transaction: .zero)]))
        eventOutputs.append(
            .object(["id": .string(record.id), "values": try JSONValue(json: JSONEncoder().encode(summaries))]))
    }
    if let path = ProcessInfo.processInfo.environment["ONT_OEP4_RECORDS"] {
        try JSONValue.object([
            "transactions": .array(transactionOutputs), "queries": .array(queryOutputs), "events": .array(eventOutputs),
        ]).encoded().write(to: URL(fileURLWithPath: path))
    }
}

private struct OEP4DecliningSigner: TransactionSigner {
    enum Failure: Error { case declined }
    let publicKey: PublicKey
    let scheme: SignatureScheme = .sha256ECDSA
    func sign(_ input: SigningInput) throws -> Signature { throw Failure.declined }
}

@Test func oep4ErrorsAndMultisignThresholdsNeverDispatchInvalidAuthorization() async throws {
    let account = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([1]))
    let other = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([2]))
    let backend = OEP4Node()
    let node = try NodeClient(backend: backend)
    let service = OEP4Contract(address: .ont, node: node)
    #expect(throws: OEP4Error.emptyTransfers) { try service.multiTransferDraft([], gasPrice: 1, gasLimit: 2) }
    let transfer = OEP4Transfer(from: account.address, to: other.address, amount: 1)
    await #expect(throws: TransactionError.emptySignerSet) {
        try await service.multiTransfer([transfer], signers: [], gasPrice: 1, gasLimit: 2)
    }
    await #expect(throws: OEP4Error.missingTransferSigner(account.address)) {
        try await service.multiTransfer([transfer], signers: [other], gasPrice: 1, gasLimit: 2)
    }
    for threshold in [0, 3] {
        await #expect(throws: CryptoError.invalidMultisignature) {
            try await service.multisignApprove(
                signers: [account, other], threshold: threshold, spender: .ont, amount: 1, gasPrice: 1, gasLimit: 2)
        }
    }
    await #expect(throws: CryptoError.invalidMultisignature) {
        try await service.multisignTransfer(
            signers: [account], threshold: 1, to: .ont, amount: 1, gasPrice: 1, gasLimit: 2)
    }
    await #expect(throws: CryptoError.invalidMultisignature) {
        try await service.multisignTransfer(
            signers: Array(repeating: account, count: 17), threshold: 1, to: .ont, amount: 1, gasPrice: 1, gasLimit: 2)
    }
    await #expect(throws: TransactionError.insufficientSignatures(required: 2, actual: 1)) {
        try await service.multisignTransfer(
            signers: [account, account], threshold: 2, to: .ont, amount: 1, gasPrice: 1, gasLimit: 2)
    }
    let rejecting = OEP4DecliningSigner(publicKey: account.publicKey)
    await #expect(throws: OEP4DecliningSigner.Failure.declined) {
        try await service.approve(owner: rejecting, spender: .ont, amount: 1, gasPrice: 1, gasLimit: 2)
    }
    let tight = OEP4Contract(address: .ont, node: node, parameterLimits: try ContractParameterLimits(maximumBytes: 0))
    await #expect(throws: ContractParameterError.limitExceeded) {
        try await tight.transfer(from: rejecting, to: .ont, amount: 1, gasPrice: 1, gasLimit: 2)
    }
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await service.multisignTransferFrom(
            signers: [account, other], threshold: 2, from: .ont, to: .ong, amount: 1, gasPrice: 1, gasLimit: 2)
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(await backend.submissions.isEmpty)

    let failedNode = OEP4Node(reject: true)
    let failed = OEP4Contract(address: .ont, node: try NodeClient(backend: failedNode))
    let draft = try failed.transferDraft(from: account.address, to: .ong, amount: 1, gasPrice: 1, gasLimit: 2, nonce: 1)
    do {
        _ = try await failed.transfer(from: account, to: .ong, amount: 1, gasPrice: 1, gasLimit: 2, nonce: 1)
        Issue.record("Failed OEP4 broadcast accepted")
    } catch let failure as BroadcastFailure {
        #expect(failure.transactionHash == (try draft.settingPayer(account.address).hash))
        #expect((failure.underlyingError as? URLError)?.code == .timedOut)
    }
    #expect(await failedNode.submissions.count == 1)
    await #expect(throws: URLError.self) { try await failed.transferEvents(transaction: .zero) }
    #expect(await failedNode.queries.count == 1)
}

@Test func oep4RawEventNamesTextAndLayer2SignaturesRemainExplicit() async throws {
    let owner = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([1]))
    let other = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([2]))
    let notification = try ContractNotification(
        jsonValue: .object([
            "ContractAddress": .string(Address.ont.hex),
            "States": .array([
                .string("ff00"), .string(Hex.encode(owner.address.wireBytes)),
                .string(Hex.encode(other.address.wireBytes)), .string("ff"),
            ]),
        ]))
    let rawEvent = try OEP4TransferEvent(notification: notification)
    #expect(rawEvent.nameBytes == Data([255, 0]) && rawEvent.amount == -1)
    #expect(rawEvent.from == owner.address && rawEvent.to == other.address)
    #expect(throws: OntCore.EncodingError.invalidUTF8) { try rawEvent.name }
    let empty = OEP4Contract(address: .zero, node: try NodeClient(backend: OEP4Node()))
    let malformed = try SmartContractEvent(
        jsonValue: .object([
            "Notify": .array([
                .object([
                    "ContractAddress": .string("zz"),
                    "States": .array([
                        .string("7472616e73666572"), .string(Hex.encode(owner.address.wireBytes)),
                        .string(Hex.encode(other.address.wireBytes)), .string("01"),
                    ]),
                ])
            ])
        ]))
    #expect(empty.transferEvents(in: malformed).isEmpty)

    let textNode = OEP4Node(response: try JSONValue(json: Data(#"{"State":1,"Gas":0,"Result":"544f4b454e"}"#.utf8)))
    let text = OEP4Contract(address: .ont, node: try NodeClient(backend: textNode))
    #expect(try await text.name() == "TOKEN")
    #expect(try await text.symbol() == "TOKEN")
    let binary = OEP4Contract(
        address: .ont,
        node: try NodeClient(
            backend: OEP4Node(response: try JSONValue(json: Data(#"{"State":1,"Gas":0,"Result":"ff"}"#.utf8)))))
    #expect(try await binary.nameBytes() == Data([255]))
    await #expect(throws: OntCore.EncodingError.invalidUTF8) { try await binary.name() }
    await #expect(throws: OntCore.EncodingError.invalidUTF8) { try await binary.symbol() }
    let backend = OEP4Node(domain: .layer2)
    let service = OEP4Contract(address: .ont, node: try NodeClient(backend: backend, signingDomain: .layer2))
    _ = try await service.multisignTransferFrom(
        signers: [other, owner], threshold: 2, from: .ont, to: .ong, amount: 1000, gasPrice: 1, gasLimit: 2, nonce: 2)
    let requests = await backend.submissions
    try #require(requests.count == 1)
    let signed = try SignedTransaction(serialized: requests[0].0, domain: .layer2)
    #expect(
        signed.draft.extraSigners.isEmpty && signed.witnesses.count == 1 && signed.witnesses[0].signatures.count == 2)
    #expect(throws: (any Error).self) { try SignedTransaction(serialized: requests[0].0, domain: .ontology) }
}
