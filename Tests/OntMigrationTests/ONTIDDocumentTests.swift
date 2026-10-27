import Foundation
import OntSDK
import Testing

private struct ONTIDDocumentVectors: Decodable {
    struct Record: Decodable {
        let id: String
        let kind: String
        let inputJSON: String
        let swiftAccepted: Bool
        let protocolJSON: String?
        let index: UInt32
    }
    let states: [String]
    let records: [Record]
    static func load() throws -> Self {
        let url = try #require(
            Bundle.module.url(forResource: "ontid-models", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

@Test func ontIDLegacyModelsPreserveGoJSONProjectionsAndOriginalUnknownFields() throws {
    let fixture = try ONTIDDocumentVectors.load()
    #expect(fixture.records.count == 66)
    #expect(fixture.states == [ONTIDKeyState.revoked.rawValue, ONTIDKeyState.inUse.rawValue])
    var outputs: [JSONValue] = []
    for record in fixture.records {
        var accepted = false
        var projection: JSONValue = .null
        var index: UInt32 = 0
        do {
            let input = try JSONValue(json: Data(record.inputJSON.utf8))
            let roundTrip: JSONValue
            switch record.kind {
            case "owner":
                let owner = try ONTIDOwner(jsonValue: input)
                index = owner.index
                projection = owner.protocolJSONValue
                roundTrip = try JSONValue(json: owner.encoded())
            case "attribute":
                let attribute = try ONTIDAttribute(jsonValue: input)
                projection = attribute.protocolJSONValue
                roundTrip = try JSONValue(json: attribute.encoded())
            case "document":
                let document = try ONTIDLegacyDocument(jsonValue: input)
                projection = document.protocolJSONValue
                roundTrip = try JSONValue(json: document.encoded())
            default: throw NodeClientError.invalidResult
            }
            #expect(roundTrip == input, Comment(rawValue: record.id))
            accepted = true
        } catch { #expect(!record.swiftAccepted, Comment(rawValue: "\(record.id): \(error)")) }
        #expect(accepted == record.swiftAccepted, Comment(rawValue: record.id))
        if accepted {
            let expected = try JSONValue(json: Data(#require(record.protocolJSON).utf8))
            #expect(projection == expected, Comment(rawValue: record.id))
            #expect(index == record.index)
        }
        outputs.append(
            .object([
                "id": .string(record.id), "accepted": .boolean(accepted),
                "protocolJSON": .string(String(decoding: try projection.encoded(), as: UTF8.self)),
                "index": .number(JSONNumber(integer: .init(index))),
            ]))
    }
    if let path = ProcessInfo.processInfo.environment["ONT_ONTID_MODEL_RECORDS"] {
        try JSONValue.array(outputs).encoded().write(to: URL(fileURLWithPath: path))
    }
}

@Test func ontIDLegacyModelsDistinguishNilEmptyBytesAndPrivateOwnerIndex() throws {
    let owner = try ONTIDOwner(json: Data(#"{"PubKeyId":"did:ont:test#keys-7","pubKeyIndex":7,"Index":7}"#.utf8))
    #expect(owner.publicKeyID.hasSuffix("keys-7") && owner.index == 0)
    #expect(owner.jsonValue.objectValue?["pubKeyIndex"] != nil)
    #expect(owner.protocolJSONValue.objectValue?["pubKeyIndex"] == nil)
    let zero = try ONTIDAttribute(jsonValue: .object([:]))
    let empty = ONTIDAttribute(key: Data(), valueType: Data(), value: Data())
    #expect(zero.key == empty.key)
    #expect(zero.protocolJSONValue.objectValue?["Key"] == .null)
    #expect(empty.protocolJSONValue.objectValue?["Key"] == .string(""))
    let nilDocument = ONTIDLegacyDocument()
    let emptyDocument = ONTIDLegacyDocument(owners: [], attributes: [])
    #expect(nilDocument.owners == nil && nilDocument.attributes == nil)
    #expect(emptyDocument.owners == [] && emptyDocument.attributes == [])
    #expect(nilDocument.protocolJSONValue.objectValue?["Owners"] == .null)
    #expect(emptyDocument.protocolJSONValue.objectValue?["Owners"] == .array([]))
    let document = ONTIDLegacyDocument(
        identity: "did:ont:test", owners: [owner, nil], attributes: [zero, empty, nil], recovery: "raw")
    let reparsed = try ONTIDLegacyDocument(json: document.encoded())
    #expect(reparsed.protocolJSONValue == document.protocolJSONValue)
    #expect(reparsed.owners?.count == 2 && reparsed.attributes?.count == 3)
    #expect(try ONTIDLegacyDocument.decodeOptional(json: Data("null".utf8)) == nil)
    #expect(throws: JSONValueError.limitExceeded) {
        try ONTIDLegacyDocument(json: Data(#"{"OntId":"over-limit"}"#.utf8), limits: JSONLimits(maximumStringBytes: 3))
    }
}

private actor ONTIDKeyStatusNode: NodeQueryClient {
    let value: String
    init(_ value: String) { self.value = value }
    func query(_ query: NodeQuery) throws -> JSONValue { throw NodeClientError.invalidResult }
    func submit(serializedTransaction: Data, preExecute: Bool) throws -> JSONValue {
        #expect(preExecute)
        return .object([
            "State": .number(JSONNumber(integer: 1)), "Gas": .number(JSONNumber(integer: 0)),
            "Result": .string(Hex.encode(Data(value.utf8))),
        ])
    }
}

@Test func ontIDKeyStatusPreservesKnownAndFutureStateValues() async throws {
    for value in ["revoked", "in use", "future-state", ""] {
        let service = try ONTIDContract(node: NodeClient(backend: ONTIDKeyStatusNode(value)))
        let status = try await service.keyStatus(identity: Data(), index: 1, nonce: 7)
        #expect(status.rawValue == value)
        #expect(status == ONTIDKeyState(rawValue: value))
    }
}
