import Foundation
import OntClient
import OntContracts
import OntCore
import OntCredentials
import OntCrypto
import OntCryptoExtra
import Testing

private struct CredentialKeyVectors: Decodable {
    struct Record: Decodable {
        let id: String
        let group: String
        let identity: String
        let listJSON: String
        let responseJSON: String
        let verificationMethod: String
        let targetPublicHex: String
        let unsignedHex: String
        let swiftListAccepted: Bool
        let swiftByIDAccepted: Bool
        let swiftByPublicAccepted: Bool
        let expectedIndex: UInt32
        let expectedPublicIndex: UInt32
        let expectedPublicHex: String?
        let listProtocolJSON: String?
    }
    struct Trust: Decodable {
        let id: String
        let issuerJSON: String
        let allowed: [String]?
        let swiftAccepted: Bool
    }
    let goSDKRevision: String
    let records: [Record]
    let trust: [Trust]
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "credential-keys", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

private actor CredentialKeyNode: NodeQueryClient {
    let response: JSONValue
    private(set) var requests: [Data] = []
    init(_ response: JSONValue) { self.response = response }
    func query(_ query: NodeQuery) throws -> JSONValue { throw NodeClientError.invalidResult }
    func submit(serializedTransaction: Data, preExecute: Bool) throws -> JSONValue {
        #expect(preExecute)
        requests.append(serializedTransaction)
        return response
    }
}

@Test func credentialKeysExtraMatchGoQueriesAndDecodeP224SM2AndExplicitCurves() async throws {
    let fixture = try CredentialKeyVectors.load()
    #expect(fixture.goSDKRevision == "7be3a87f67896f1f18a0c404107896d244d00f4a")
    #expect(fixture.records.count == 53 && fixture.trust.count == 9)
    var outputs: [JSONValue] = []
    let context = CryptoContext(additionalProviders: [OpenSSLProvider()])
    let records = fixture.records.filter { $0.group == "extra" }
    #expect(records.count == 7)
    for record in records {
        let backend = CredentialKeyNode(try JSONValue(json: Data(record.responseJSON.utf8)))
        let node = try NodeClient(backend: backend)
        let directory = try CredentialKeyDirectory(
            resolver: ONTIDCredentialKeyResolver(contract: ONTIDContract(node: node)), context: context)
        let target = try PublicKey(serialized: Hex.decode(record.targetPublicHex), context: context)
        var output: [String: JSONValue] = [
            "id": .string(record.id), "listAccepted": .boolean(false), "byIDAccepted": .boolean(false),
            "byPublicAccepted": .boolean(false), "index": .number(JSONNumber(integer: 0)),
            "publicIndex": .number(JSONNumber(integer: 0)),
        ]
        do {
            let keys = try await directory.records(for: record.identity)
            #expect(record.swiftListAccepted, "list \(record.id)")
            let strings = try keys.map { String(decoding: try $0.protocolEncoded(), as: UTF8.self) }
            let projection = "[" + strings.joined(separator: ",") + "]"
            #expect(projection == record.listProtocolJSON)
            let original = try JSONValue(json: Data(record.listJSON.utf8))
            if original != .null { #expect(JSONValue.array(keys.map(\.jsonValue)) == original) }
            output["listAccepted"] = .boolean(true)
            output["listProtocolJSON"] = .string(projection)
        } catch { #expect(!record.swiftListAccepted, "list \(record.id): \(error)") }
        do {
            let key = try await directory.key(for: record.identity, verificationMethod: record.verificationMethod)
            #expect(record.swiftByIDAccepted, "by id \(record.id)")
            #expect(
                key.index == record.expectedIndex && Hex.encode(key.publicKey.serialized) == record.expectedPublicHex)
            output["byIDAccepted"] = .boolean(true)
            output["index"] = .number(JSONNumber(integer: .init(key.index)))
            output["publicHex"] = .string(Hex.encode(key.publicKey.serialized))
        } catch { #expect(!record.swiftByIDAccepted, "by id \(record.id): \(error)") }
        do {
            let key = try await directory.key(for: record.identity, publicKey: target)
            #expect(record.swiftByPublicAccepted, "by public \(record.id)")
            #expect(key.index == record.expectedPublicIndex && key.publicKey == target)
            output["byPublicAccepted"] = .boolean(true)
            output["publicIndex"] = .number(JSONNumber(integer: .init(key.index)))
        } catch { #expect(!record.swiftByPublicAccepted, "by public \(record.id): \(error)") }
        let requests = await backend.requests
        #expect(requests.count == 3)
        let unsigned = try requests.map { request in
            var normalized = request
            normalized.replaceSubrange(2..<6, with: [77, 0, 0, 0])
            let document = try TransactionDocument(serialized: normalized)
            #expect(document.witnessLayouts.isEmpty)
            let envelope = try #require(document.standard)
            let hex = Hex.encode(envelope.draft.unsignedBytes)
            #expect(hex == record.unsignedHex)
            return JSONValue.string(hex)
        }
        output["unsignedHex"] = .array(unsigned)
        outputs.append(.object(output))
    }
    if let path = ProcessInfo.processInfo.environment["ONT_CREDENTIAL_KEYS_EXTRA"] {
        try JSONValue.array(outputs).encoded().write(to: URL(fileURLWithPath: path))
    }
}
