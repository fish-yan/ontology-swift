import Foundation
import OntClient
import OntContracts
import OntCore
import OntCrypto
import Testing

private struct VMServiceVectors: Decodable {
    struct Invocation: Decodable {
        let id: String
        let vm: String
        let nonce: UInt32
        let methodHex: String
        let parameters: [ContractParameterVectors.Parameter]?
        let unsignedHex: String
        let preUnsignedHex: String
        let signedUnsignedHex: String
        let signedHashHex: String
    }
    struct Deployment: Decodable {
        let id: String
        let vm: String
        let nonce: UInt32
        let codeHex: String
        let metadataHex: [String]
        let unsignedHex: String
        let signedUnsignedHex: String
        let signedHashHex: String
    }
    struct DeploymentFailure: Decodable {
        let vm: String
        let nameBytes: Int
        let goPanics: Bool
    }
    let deploymentFailures: [DeploymentFailure]
    let addressWireHex: String
    let invocations: [Invocation]
    let deployments: [Deployment]
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "vm-contracts", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

private actor VMServiceNode: NodeQueryClient {
    enum Failure: Error { case rejected }
    private(set) var requests: [(Data, Bool)] = []
    let reject: Bool
    let domain: TransactionSigningDomain
    init(reject: Bool = false, domain: TransactionSigningDomain = .ontology) {
        self.reject = reject
        self.domain = domain
    }
    func query(_ query: NodeQuery) throws -> JSONValue { throw Failure.rejected }
    func submit(serializedTransaction: Data, preExecute: Bool) throws -> JSONValue {
        requests.append((serializedTransaction, preExecute))
        if reject { throw Failure.rejected }
        if preExecute {
            return .object([
                "State": .number(JSONNumber(integer: 1)), "Gas": .number(JSONNumber(integer: 0)),
                "Result": .string("01"),
            ])
        }
        let signed = try SignedTransaction(serialized: serializedTransaction, domain: domain)
        return .string(signed.hash.hex)
    }
}

@Test func vmServicesMatchGoConstructorsPreExecutionAndAuthorizedBroadcasts() async throws {
    let vectors = try VMServiceVectors.load()
    #expect(vectors.invocations.count == 18 && vectors.deployments.count == 6)
    #expect(vectors.deploymentFailures.count == 2)
    for failure in vectors.deploymentFailures {
        #expect(failure.goPanics)
        #expect(throws: TransactionDecodingError.invalidDeployment) {
            try DeploymentMetadata(
                name: Data(repeating: 0x61, count: failure.nameBytes), version: Data(), author: Data(), email: Data(),
                description: Data())
        }
    }
    let address = try Address(wireBytes: Hex.decode(vectors.addressWireHex))
    let payer = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([1]))
    let signer = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([2]))
    var outputs: [JSONValue] = []
    for record in vectors.invocations {
        let backend = VMServiceNode()
        let client = try NodeClient(backend: backend)
        let draft: TransactionDraft
        let result: PreExecutionResult
        let hash: Hash256
        if record.vm == "neo" {
            let service = NeoVMContract(node: client)
            let parameters = try (record.parameters ?? []).map { try $0.neo() }
            draft = try service.invocation(
                contract: address, parameters: parameters, gasPrice: 500, gasLimit: 20000, nonce: record.nonce)
            #expect(await backend.requests.isEmpty)
            result = try await service.preExecute(contract: address, parameters: parameters, nonce: record.nonce)
            hash = try await service.invoke(
                contract: address, parameters: parameters, gasPrice: 500, gasLimit: 20000, signers: [payer, signer],
                nonce: record.nonce)
        } else {
            let service = WasmVMContract(node: client)
            let parameters = try (record.parameters ?? []).map { try $0.wasm() }
            let method = try Hex.decode(record.methodHex)
            draft = try service.invocation(
                contract: address, method: method, parameters: parameters, gasPrice: 500, gasLimit: 20000,
                nonce: record.nonce)
            #expect(await backend.requests.isEmpty)
            result = try await service.preExecute(
                contract: address, method: method, parameters: parameters, nonce: record.nonce)
            hash = try await service.invoke(
                contract: address, method: method, parameters: parameters, gasPrice: 500, gasLimit: 20000,
                signers: [payer, signer], nonce: record.nonce)
        }
        #expect(Hex.encode(draft.unsignedBytes) == record.unsignedHex)
        #expect(result.state == 1 && result.gas == 0 && result.result == .scalar("01"))
        let requests = await backend.requests
        try #require(requests.count == 2)
        #expect(requests[0].1 && !requests[1].1)
        let pre = try TransactionEnvelope(serialized: requests[0].0)
        #expect(Hex.encode(pre.draft.unsignedBytes) == record.preUnsignedHex)
        let signed = try SignedTransaction(serialized: requests[1].0)
        #expect(Hex.encode(signed.draft.unsignedBytes) == record.signedUnsignedHex)
        #expect(hash.hex == record.signedHashHex)
        outputs.append(
            .object([
                "id": .string(record.id), "unsignedHex": .string(Hex.encode(draft.unsignedBytes)),
                "preUnsignedHex": .string(Hex.encode(pre.draft.unsignedBytes)),
                "signedHex": .string(Hex.encode(requests[1].0)), "hashHex": .string(hash.hex),
            ]))
    }
    for record in vectors.deployments {
        let backend = VMServiceNode()
        let client = try NodeClient(backend: backend)
        let fields = try record.metadataHex.map { try Hex.decode($0) }
        try #require(fields.count == 5)
        let metadata = try DeploymentMetadata(
            name: fields[0], version: fields[1], author: fields[2], email: fields[3], description: fields[4])
        let code = try Hex.decode(record.codeHex)
        let draft: TransactionDraft
        let hash: Hash256
        if record.vm == "neo" {
            let service = NeoVMContract(node: client)
            draft = try service.deployment(
                code: code, metadata: metadata, gasPrice: 500, gasLimit: 20000, nonce: record.nonce)
            #expect(await backend.requests.isEmpty)
            hash = try await service.deploy(
                code: code, metadata: metadata, gasPrice: 500, gasLimit: 20000, signer: payer, nonce: record.nonce)
        } else {
            let service = WasmVMContract(node: client)
            draft = try service.deployment(
                code: code, metadata: metadata, gasPrice: 500, gasLimit: 20000, nonce: record.nonce)
            #expect(await backend.requests.isEmpty)
            hash = try await service.deploy(
                code: code, metadata: metadata, gasPrice: 500, gasLimit: 20000, signer: payer, nonce: record.nonce)
        }
        #expect(Hex.encode(draft.unsignedBytes) == record.unsignedHex)
        let requests = await backend.requests
        try #require(requests.count == 1)
        #expect(!requests[0].1)
        let signed = try SignedTransaction(serialized: requests[0].0)
        #expect(Hex.encode(signed.draft.unsignedBytes) == record.signedUnsignedHex)
        #expect(hash.hex == record.signedHashHex)
        outputs.append(
            .object([
                "id": .string(record.id), "unsignedHex": .string(Hex.encode(draft.unsignedBytes)),
                "signedHex": .string(Hex.encode(requests[0].0)), "hashHex": .string(hash.hex),
            ]))
    }
    if let path = ProcessInfo.processInfo.environment["ONT_VM_CONTRACT_RECORDS"] {
        try JSONValue.array(outputs).encoded().write(to: URL(fileURLWithPath: path))
    }
}

private struct DecliningVMSigner: TransactionSigner {
    enum Failure: Error { case declined }
    let publicKey: PublicKey
    let scheme: SignatureScheme = .sha256ECDSA
    func sign(_ input: SigningInput) throws -> Signature { throw Failure.declined }
}

@Test func vmServiceFailuresDoNotDispatchOrRetry() async throws {
    let backend = VMServiceNode()
    let client = try NodeClient(backend: backend)
    let neo = NeoVMContract(node: client)
    let wasm = WasmVMContract(node: client)
    let account = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([1]))
    let signer = DecliningVMSigner(publicKey: account.publicKey)
    let metadata = try DeploymentMetadata()
    await #expect(throws: DecliningVMSigner.Failure.declined) {
        try await neo.invoke(contract: .ont, parameters: [], gasPrice: 1, gasLimit: 2, signers: [signer])
    }
    await #expect(throws: DecliningVMSigner.Failure.declined) {
        try await wasm.deploy(code: Data(), metadata: metadata, gasPrice: 1, gasLimit: 2, signer: signer)
    }
    await #expect(throws: TransactionError.emptySignerSet) {
        try await wasm.invoke(contract: .ont, method: Data(), parameters: [], gasPrice: 1, gasLimit: 2, signers: [])
    }
    let tight = try ContractParameterLimits(maximumBytes: 0)
    await #expect(throws: ContractParameterError.limitExceeded) {
        try await NeoVMContract(node: client, parameterLimits: tight).preExecute(contract: .ont, parameters: [])
    }
    await #expect(throws: ContractParameterError.limitExceeded) {
        try await WasmVMContract(node: client, parameterLimits: tight).invoke(
            contract: .ont, method: Data(), parameters: [], gasPrice: 1, gasLimit: 2, signers: [account])
    }
    await #expect(throws: TransactionDecodingError.invalidDeployment) {
        try await wasm.deploy(
            code: Data(repeating: 0, count: 512 * 1024 + 1), metadata: metadata, gasPrice: 1, gasLimit: 2,
            signer: signer)
    }
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await neo.deploy(code: Data(), metadata: metadata, gasPrice: 1, gasLimit: 2, signer: account)
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(await backend.requests.isEmpty)

    let rejected = VMServiceNode(reject: true)
    let rejectedService = NeoVMContract(node: try NodeClient(backend: rejected))
    let draft = try rejectedService.invocation(contract: .ont, parameters: [], gasPrice: 1, gasLimit: 2, nonce: 7)
    do {
        _ = try await rejectedService.invoke(
            contract: .ont, parameters: [], gasPrice: 1, gasLimit: 2, signers: [account], nonce: 7)
        Issue.record("Rejected broadcast accepted")
    } catch let failure as BroadcastFailure {
        #expect(failure.transactionHash == (try draft.settingPayer(account.address).hash))
        #expect(failure.underlyingError is VMServiceNode.Failure)
    }
    #expect(await rejected.requests.count == 1)
    await #expect(throws: VMServiceNode.Failure.rejected) {
        try await rejectedService.preExecute(contract: .ont, parameters: [])
    }
    #expect(await rejected.requests.count == 2)
}

@Test func vmServiceUsesSelectedSigningDomainAndFinalizesExtraSignersBeforeSigning() async throws {
    let backend = VMServiceNode(domain: .layer2)
    let service = WasmVMContract(node: try NodeClient(backend: backend, signingDomain: .layer2))
    let payer = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([1]))
    let signer = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([2]))
    let hash = try await service.invoke(
        contract: .ont, method: Data([0xff, 0]), parameters: [.integer(-1)], gasPrice: 500, gasLimit: 20000,
        signers: [payer, signer, payer], nonce: 9)
    let requests = await backend.requests
    try #require(requests.count == 1)
    let signed = try SignedTransaction(serialized: requests[0].0, domain: .layer2)
    #expect(signed.hash == hash && signed.draft.payer == payer.address)
    #expect(signed.draft.extraSigners == [signer.address] && signed.witnesses.count == 2)
    #expect(throws: (any Error).self) { try SignedTransaction(serialized: requests[0].0, domain: .ontology) }
}
