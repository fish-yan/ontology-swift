import Foundation
import OntSDK
import Testing

private struct NativeAdministrationVectors: Decodable {
    struct Record: Decodable {
        let id: String
        let operation: String
        let contractHex: String
        let administratorHex: String
        let fromHex: String
        let toHex: String
        let roleHex: String
        let functionsHex: [String]
        let identitiesHex: [String]
        let keyIndex: Int64
        let period: Int64
        let level: Int64
        let peerHex: String
        let peerCost: UInt32
        let stakeCost: UInt32
        let feeAddressHex: String
        let profile: String
        let chainID: UInt32
        let nonce: UInt32
        let unsignedHex: String
        let signedUnsignedHex: String
        let hashHex: String
        func authorization() throws -> AuthorizationOperation {
            let contract = try Address(wireBytes: Hex.decode(contractHex))
            let administrator = try Hex.decode(administratorHex)
            let from = try Hex.decode(fromHex)
            let to = try Hex.decode(toHex)
            let role = try Hex.decode(roleHex)
            let functions = try functionsHex.map { try Hex.decode($0) }
            switch operation {
            case "assignFunctions":
                return .assignFunctions(
                    contract: contract, administrator: administrator, role: role, functions: functions,
                    keyIndex: keyIndex)
            case "delegate":
                return .delegate(
                    contract: contract, from: from, to: to, role: role, period: period, level: level, keyIndex: keyIndex
                )
            case "withdraw":
                return .withdraw(contract: contract, initiator: from, delegate: to, role: role, keyIndex: keyIndex)
            case "assignIdentities":
                return .assignIdentities(
                    contract: contract, administrator: administrator, role: role,
                    identities: try identitiesHex.map { try Hex.decode($0) }, keyIndex: keyIndex)
            case "transferAdministrator":
                return .transferAdministrator(contract: contract, identity: administrator, keyIndex: keyIndex)
            case "verifyToken":
                return .verifyToken(
                    contract: contract, caller: from, function: functions.first ?? Data(), keyIndex: keyIndex)
            default: throw NodeClientError.invalidResult
            }
        }
    }
    let publishedTestKeys: [String]
    let addresses: [String: String]
    let versions: [String: UInt8]
    let legacyPayloadOpcodes: [UInt8]
    let records: [Record]
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "native-administration", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

private actor NativeAdministrationNode: NodeQueryClient {
    let domain: TransactionSigningDomain
    let fail: Bool
    private(set) var requests: [Data] = []
    init(domain: TransactionSigningDomain = .ontology, fail: Bool = false) {
        self.domain = domain
        self.fail = fail
    }
    func query(_ query: NodeQuery) throws -> JSONValue { throw NodeClientError.invalidResult }
    func submit(serializedTransaction: Data, preExecute: Bool) throws -> JSONValue {
        #expect(!preExecute)
        requests.append(serializedTransaction)
        if fail { throw URLError(.timedOut) }
        return .string(try SignedTransaction(serialized: serializedTransaction, domain: domain).hash.hex)
    }
}

@Test func nativeAuthorizationAndGovernanceMatchGoConstructorsAndFreshSignatures() async throws {
    let fixture = try NativeAdministrationVectors.load()
    #expect(fixture.records.count == 84)
    let accounts = try fixture.publishedTestKeys.map { try Account(privateKeyBytes: Hex.decode($0)) }
    var outputs: [JSONValue] = []
    for record in fixture.records {
        let domain: TransactionSigningDomain = record.chainID == 1 ? .layer2 : .ontology
        let backend = NativeAdministrationNode(domain: domain)
        let sdk = try OntologySDK(node: NodeClient(backend: backend, signingDomain: domain))
        let draft: TransactionDraft
        let hash: Hash256
        if record.operation == "governance" {
            let peer = try Hex.decode(record.peerHex)
            let fee = try GovernanceFee(
                peerPublicKey: peer, address: Address(wireBytes: Hex.decode(record.feeAddressHex)),
                peerCost: record.peerCost, stakeCost: record.stakeCost)
            draft = try sdk.governance.transactionDraft(fee: fee, gasPrice: 500, gasLimit: 20000, nonce: record.nonce)
            #expect(await backend.requests.isEmpty)
            let payer: Account? =
                record.profile == "one" ? nil : record.profile == "duplicate" ? accounts[0] : accounts[2]
            hash = try await sdk.governance.setFeePercentage(
                peerPublicKey: peer, peerCost: record.peerCost, stakeCost: record.stakeCost, from: accounts[0],
                gasPrice: 500, gasLimit: 20000, payer: payer, nonce: record.nonce)
        } else {
            let operation = try record.authorization()
            draft = try sdk.authorization.transactionDraft(
                for: operation, gasPrice: 500, gasLimit: 20000, nonce: record.nonce)
            #expect(await backend.requests.isEmpty)
            let signers =
                record.profile == "one"
                ? [accounts[0]]
                : record.profile == "duplicate" ? [accounts[0], accounts[0], accounts[1]] : [accounts[0], accounts[1]]
            let payer: Account? =
                record.profile == "one" ? nil : record.profile == "duplicate" ? accounts[0] : accounts[2]
            hash = try await sdk.authorization.invoke(
                operation, gasPrice: 500, gasLimit: 20000, signers: signers, payer: payer, nonce: record.nonce)
        }
        #expect(Hex.encode(draft.unsignedBytes) == record.unsignedHex, Comment(rawValue: record.id))
        #expect(hash.hex == record.hashHex)
        let requests = await backend.requests
        #expect(requests.count == 1)
        let serialized = try #require(requests.first)
        let signed = try SignedTransaction(serialized: serialized, domain: domain)
        #expect(Hex.encode(signed.draft.unsignedBytes) == record.signedUnsignedHex, Comment(rawValue: record.id))
        outputs.append(
            .object([
                "id": .string(record.id), "unsignedHex": .string(Hex.encode(draft.unsignedBytes)),
                "signedHex": .string(Hex.encode(serialized)), "hashHex": .string(hash.hex),
            ]))
    }
    if let path = ProcessInfo.processInfo.environment["ONT_NATIVE_ADMIN_RECORDS"] {
        try JSONValue.array(outputs).encoded().write(to: URL(fileURLWithPath: path))
    }
}

@Test func nativeContractConstantsAndCompleteAggregationMatchGo() throws {
    let fixture = try NativeAdministrationVectors.load()
    let addresses: [String: Address] = [
        "ONT": .ont, "ONG": .ong, "ONTID": .ontID, "GlobalParams": .globalParameters, "Auth": .authorization,
        "Governance": .governance,
    ]
    #expect(fixture.addresses.count == addresses.count)
    for (name, address) in addresses { #expect(Hex.encode(address.wireBytes) == fixture.addresses[name]) }
    #expect(fixture.versions.count == 6)
    #expect(fixture.versions.values.allSatisfy { $0 == NativeContractProtocol.defaultVersion })
    #expect(fixture.legacyPayloadOpcodes == NativeContractProtocol.legacyPayloadOpcodes.sorted())
    let limits = try ContractParameterLimits(maximumBytes: 30)
    let sdk = try OntologySDK(
        node: NodeClient(backend: NativeAdministrationNode(), signingDomain: .layer2), parameterLimits: limits)
    #expect(sdk.native.ont.asset == .ont && sdk.native.ong.asset == .ong)
    #expect(
        sdk.native.ont.contractVersion == fixture.versions["ONT"]
            && sdk.native.ong.contractVersion == fixture.versions["ONG"])
    #expect(sdk.native.token(.ong, format: .v2, contractVersion: 9).contractVersion == 9)
    #expect(
        sdk.native.authorization.native.parameterLimits == limits && sdk.governance.native.parameterLimits == limits)
    #expect(
        sdk.native.ontID.native.parameterLimits == limits
            && sdk.native.globalParameters.native.parameterLimits == limits)
    #expect(sdk.native.ont.native.parameterLimits == limits && sdk.native.ong.native.parameterLimits == limits)
    #expect(
        sdk.authorization.native.node.signingDomain == .layer2 && sdk.governance.native.node.signingDomain == .layer2)
}

@Test func nativeAdministrationRejectsLimitsCancellationAndPreservesBroadcastHash() async throws {
    let backend = NativeAdministrationNode()
    let node = try NodeClient(backend: backend)
    let contract = AuthorizationContract(node: node)
    let operation = AuthorizationOperation.verifyToken(
        contract: .ont, caller: Data(), function: Data("foo1".utf8), keyIndex: 1)
    let account = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([1]))
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        await #expect(throws: CancellationError.self) {
            try await contract.invoke(operation, gasPrice: 0, gasLimit: 0, signers: [account])
        }
    }
    await cancelled.value
    await #expect(throws: TransactionError.emptySignerSet) {
        try await contract.invoke(operation, gasPrice: 0, gasLimit: 0, signers: [])
    }
    let tiny = AuthorizationContract(node: node, parameterLimits: try ContractParameterLimits(maximumBytes: 1))
    #expect(throws: EncodingError.limitExceeded) {
        try tiny.transactionDraft(for: operation, gasPrice: 0, gasLimit: 0)
    }
    #expect(await backend.requests.isEmpty)
    let failing = NativeAdministrationNode(fail: true)
    let governance = try GovernanceContract(node: NodeClient(backend: failing))
    let fee = GovernanceFee(peerPublicKey: Data(), address: account.address, peerCost: 0, stakeCost: 0)
    let draft = try governance.transactionDraft(fee: fee, gasPrice: 500, gasLimit: 20000, nonce: 7)
    let expected = try draft.settingSignerAddresses([account.address]).hash
    do {
        _ = try await governance.setFeePercentage(
            peerPublicKey: Data(), peerCost: 0, stakeCost: 0, from: account, gasPrice: 500, gasLimit: 20000, nonce: 7)
        Issue.record("Timed out broadcast succeeded")
    } catch let failure as BroadcastFailure {
        #expect(failure.transactionHash == expected && (failure.underlyingError as? URLError)?.code == .timedOut)
    }
    #expect(await failing.requests.count == 1)
}
