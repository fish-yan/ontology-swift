import Foundation
import OntSDK
import Testing

private struct ONTIDGroupVectors: Decodable {
    struct Group: Decodable {
        struct Member: Decodable {
            let identityHex: String?
            let group: Group?
            func value() throws -> ONTIDGroupMember {
                if let identityHex { return .identity(try Hex.decode(identityHex)) }
                return .group(try #require(group).value())
            }
        }
        let members: [Member]
        let threshold: UInt64
        func value() throws -> ONTIDGroup {
            try ONTIDGroup(members: members.map { try $0.value() }, threshold: threshold)
        }
    }
    struct Participant: Decodable {
        let identityHex: String
        let keyIndex: UInt32
        func value() throws -> ONTIDParticipant {
            try ONTIDParticipant(identity: Hex.decode(identityHex), keyIndex: keyIndex)
        }
    }
    struct GroupVector: Decodable {
        let id: String
        let group: Group
        let goAccepted: Bool
        let encodedHex: String
    }
    struct ParticipantVector: Decodable {
        let id: String
        let participants: [Participant]
        let encodedHex: String
    }
    struct Record: Decodable {
        let id: String
        let operation: String
        let identityHex: String
        let group: Group
        let participants: [Participant]
        let index: UInt32
        let publicKeyHex: String
        let controllerHex: String
        let profile: String
        let nonce: UInt32
        let chainID: UInt32
        let unsignedHex: String
        let signedUnsignedHex: String
        let hashHex: String
        let originalGoUnsignedHex: String?

        func value() throws -> ONTIDOperation {
            let identity = try Hex.decode(identityHex)
            let group = try group.value()
            let participants = try participants.map { try $0.value() }
            let key = try Hex.decode(publicKeyHex)
            let controller = try Hex.decode(controllerHex)
            switch operation {
            case "registerWithController":
                return .registerWithController(identity: identity, controller: group, participants: participants)
            case "revokeByController": return .revokeByController(identity: identity, participants: participants)
            case "removeController": return .removeController(identity: identity, index: index)
            case "setRecovery": return .setRecovery(identity: identity, recovery: group, index: index)
            case "updateRecovery":
                return .updateRecovery(identity: identity, recovery: group, participants: participants)
            case "removeRecovery": return .removeRecovery(identity: identity, index: index)
            case "addKeyByController":
                return .addKeyByController(
                    identity: identity, publicKey: key, participants: participants, controller: controller)
            case "removeKeyByController":
                return .removeKeyByController(identity: identity, index: index, participants: participants)
            case "addKeyByRecovery":
                return .addKeyByRecovery(
                    identity: identity, publicKey: key, participants: participants, controller: controller)
            case "removeKeyByRecovery":
                return .removeKeyByRecovery(identity: identity, index: index, participants: participants)
            case "addAttributesByController":
                return .addAttributesByController(
                    identity: identity,
                    attributes: [ONTIDAttribute(key: Data("1".utf8), valueType: Data("3".utf8), value: Data("2".utf8))],
                    participants: participants)
            case "removeAttributeByController":
                return .removeAttributeByController(identity: identity, key: Data("1".utf8), participants: participants)
            default: throw NodeClientError.invalidResult
            }
        }
    }
    let publishedTestKeys: [String]
    let groupVectors: [GroupVector]
    let participantVectors: [ParticipantVector]
    let records: [Record]

    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "ontid-groups", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

private actor ONTIDGroupNode: NodeQueryClient {
    let domain: TransactionSigningDomain
    private(set) var requests: [Data] = []
    init(domain: TransactionSigningDomain = .ontology) { self.domain = domain }
    func query(_ query: NodeQuery) throws -> JSONValue { throw NodeClientError.invalidResult }
    func submit(serializedTransaction: Data, preExecute: Bool) throws -> JSONValue {
        #expect(!preExecute)
        requests.append(serializedTransaction)
        return .string(try SignedTransaction(serialized: serializedTransaction, domain: domain).hash.hex)
    }
}

@Test func ontIDGroupAndParticipantEncodingsMatchOriginalAndBoundaryGoVectors() throws {
    let fixture = try ONTIDGroupVectors.load()
    #expect(fixture.groupVectors.count == 12)
    #expect(fixture.participantVectors.count == 4)
    for record in fixture.groupVectors {
        let group = try record.group.value()
        if record.goAccepted {
            #expect(try Hex.encode(group.serialized()) == record.encodedHex, Comment(rawValue: record.id))
        } else {
            #expect(throws: ONTIDError.invalidGroupIdentity) { try group.serialized() }
        }
    }
    for record in fixture.participantVectors {
        let participants = try record.participants.map { try $0.value() }
        #expect(
            try Hex.encode(ONTIDParticipant.serialize(participants)) == record.encodedHex, Comment(rawValue: record.id))
    }
}

@Test func ontIDGroupOperationsMatchGoAndVerifyMultipleAccountSignatures() async throws {
    let fixture = try ONTIDGroupVectors.load()
    #expect(fixture.records.count == 144)
    let accounts = try fixture.publishedTestKeys.map { try Account(privateKeyBytes: Hex.decode($0)) }
    var outputs: [JSONValue] = []
    for record in fixture.records {
        let domain: TransactionSigningDomain = record.chainID == 1 ? .layer2 : .ontology
        let backend = ONTIDGroupNode(domain: domain)
        let service = try ONTIDContract(node: NodeClient(backend: backend, signingDomain: domain))
        let operation = try record.value()
        let draft = try service.transactionDraft(for: operation, gasPrice: 500, gasLimit: 20000, nonce: record.nonce)
        #expect(Hex.encode(draft.unsignedBytes) == record.unsignedHex, Comment(rawValue: record.id))
        if let original = record.originalGoUnsignedHex { #expect(original != record.unsignedHex) }
        #expect(await backend.requests.isEmpty)
        let signers: [Account]
        let payer: Account?
        switch record.profile {
        case "one":
            signers = [accounts[0]]
            payer = nil
        case "duplicate":
            signers = [accounts[0], accounts[0], accounts[1]]
            payer = accounts[0]
        default:
            signers = [accounts[0], accounts[1]]
            payer = accounts[2]
        }
        let hash = try await service.invoke(
            operation, gasPrice: 500, gasLimit: 20000, signers: signers, payer: payer, nonce: record.nonce)
        #expect(hash.hex == record.hashHex, Comment(rawValue: record.id))
        let requests = await backend.requests
        #expect(requests.count == 1)
        let serialized = try #require(requests.first)
        let signed = try SignedTransaction(serialized: serialized, domain: domain)
        #expect(Hex.encode(signed.draft.unsignedBytes) == record.signedUnsignedHex, Comment(rawValue: record.id))
        #expect(signed.draft.payer == (payer ?? accounts[0]).address)
        #expect(signed.witnesses.count == (record.profile == "one" ? 1 : record.profile == "duplicate" ? 2 : 3))
        outputs.append(
            .object([
                "id": .string(record.id), "unsignedHex": .string(Hex.encode(draft.unsignedBytes)),
                "signedHex": .string(Hex.encode(serialized)), "hashHex": .string(hash.hex),
            ]))
    }
    if let path = ProcessInfo.processInfo.environment["ONT_ONTID_GROUP_RECORDS"] {
        try JSONValue.array(outputs).encoded().write(to: URL(fileURLWithPath: path))
    }
}

@Test func ontIDGroupsRejectInvalidMembersAndRespectAllResourceLimitsBeforeBroadcast() async throws {
    let fixture = try ONTIDGroupVectors.load()
    let original = try #require(fixture.groupVectors.first).group.value()
    #expect(throws: ContractParameterError.limitExceeded) {
        try original.serialized(limits: ContractParameterLimits(maximumDepth: 0))
    }
    #expect(throws: ContractParameterError.limitExceeded) {
        try original.serialized(limits: ContractParameterLimits(maximumValues: 1))
    }
    #expect(throws: ContractParameterError.limitExceeded) {
        try original.serialized(limits: ContractParameterLimits(maximumBytes: 1))
    }
    #expect(throws: ContractParameterError.limitExceeded) {
        try ONTIDParticipant.serialize(
            [ONTIDParticipant(identity: Data(), keyIndex: 0)], limits: ContractParameterLimits(maximumValues: 0))
    }
    #expect(throws: ContractParameterError.limitExceeded) {
        try ONTIDParticipant.serialize(
            [ONTIDParticipant(identity: Data(repeating: 0, count: 20), keyIndex: 1)],
            limits: ContractParameterLimits(maximumBytes: 4))
    }
    let backend = ONTIDGroupNode()
    let service = try ONTIDContract(node: NodeClient(backend: backend))
    let invalid = ONTIDGroup(members: [.identity(Data([255]))], threshold: 1)
    await #expect(throws: ONTIDError.invalidGroupIdentity) {
        try await service.invoke(
            .registerWithController(identity: Data(), controller: invalid, participants: []), gasPrice: 500,
            gasLimit: 20000, signers: [])
    }
    #expect(await backend.requests.isEmpty)
}
