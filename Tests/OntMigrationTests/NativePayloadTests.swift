import BigInt
import Foundation
import OntClient
import OntContracts
import OntCore
import Testing

private struct NativePayloadVectors: Decodable {
    struct Entry: Codable, Equatable {
        let from: String
        let to: String
        let amount: String
        let sender: String?
    }
    struct Parsed: Codable, Equatable {
        let method: String
        let contractWireHex: String
        let entries: [Entry]
        init(_ payload: NativeTransferPayload) {
            method = payload.method.rawValue
            contractWireHex = Hex.encode(payload.contract.wireBytes)
            entries = payload.transfers.map {
                Entry(from: $0.from.base58, to: $0.to.base58, amount: String($0.amount), sender: $0.sender?.base58)
            }
        }
    }
    struct Record: Decodable {
        let id: String
        let scriptHex: String
        let transactionHex: String
        let swiftTransactionValid: Bool
        let format: String
        let swiftValid: Bool
        let version: UInt8
        let expected: Parsed
    }
    struct Event: Decodable {
        let id: String
        let format: String
        let swiftValid: Bool
        let expected: Entry?
    }
    struct ParsedOutput: Encodable {
        let id: String
        let parsed: Parsed
        let version: UInt8
    }
    struct EventOutput: Encodable {
        let id: String
        let eventJSONHex: String
        let parsed: Entry
    }
    struct Output: Encodable {
        let records: [ParsedOutput]
        let events: [EventOutput]
    }
    let goSDKRevision: String
    let records: [Record]
    let events: [Event]

    static func load() throws -> (Self, [String: JSONValue]) {
        let url = try #require(
            Bundle.module.url(forResource: "native-payload", withExtension: "json", subdirectory: "Fixtures"))
        let data = try Data(contentsOf: url)
        let metadata = try JSONDecoder().decode(Self.self, from: data)
        // Foundation does not touch numeric event tokens: preserve their exact source spelling.
        let json = try JSONValue(json: data)
        let values = try #require(json.objectValue?["events"]?.arrayValue)
        var states: [String: JSONValue] = [:]
        for value in values {
            let fields = try #require(value.objectValue)
            let id = try #require(fields["id"]?.stringValue)
            #expect(states[id] == nil)
            let state = try #require(fields["states"])
            states[id] = state
        }
        return (metadata, states)
    }
}

@Test func nativePayloadsAndEventsMatchGoFixtures() throws {
    let (vectors, eventStates) = try NativePayloadVectors.load()
    #expect(vectors.goSDKRevision == "7be3a87f67896f1f18a0c404107896d244d00f4a")
    #expect(vectors.records.count == 81 && vectors.events.count == 17 && eventStates.count == 17)
    var records: [NativePayloadVectors.ParsedOutput] = []
    var events: [NativePayloadVectors.EventOutput] = []
    for vector in vectors.records {
        let format: NativeTransferFormat = vector.format == "v1" ? .v1 : .v2
        let script = try Hex.decode(vector.scriptHex)
        if !vector.swiftValid {
            #expect(throws: (any Error).self) { try NativeTransferPayload(script: script, format: format) }
            continue
        }
        let parsed = try NativeTransferPayload(script: script, format: format)
        #expect(NativePayloadVectors.Parsed(parsed) == vector.expected, "\(vector.id)")
        #expect(parsed.version == vector.version)
        #expect(try NativeTransferPayload(script: script) == parsed)
        #expect(throws: NativePayloadError.unsupportedPayload) {
            try NativeTransferPayload(script: script, format: format == .v1 ? .v2 : .v1)
        }
        if vector.swiftTransactionValid {
            #expect(
                try NativeTransferPayload(serializedTransaction: Hex.decode(vector.transactionHex), format: format)
                    == parsed)
        }
        if !vector.transactionHex.isEmpty && !vector.swiftTransactionValid {
            #expect(throws: (any Error).self) {
                try NativeTransferPayload(serializedTransaction: Hex.decode(vector.transactionHex), format: format)
            }
        }
        let expectedAsset: NativeAsset? = parsed.contract == .ont ? .ont : (parsed.contract == .ong ? .ong : nil)
        #expect(parsed.asset == expectedAsset)
        records.append(.init(id: vector.id, parsed: .init(parsed), version: parsed.version))
    }
    for vector in vectors.events {
        let states = try #require(eventStates[vector.id])
        let format: NativeTransferFormat = vector.format == "v1" ? .v1 : .v2
        if !vector.swiftValid {
            #expect(throws: (any Error).self) { try NativeTransferEvent(states: states, format: format) }
            continue
        }
        let event = try NativeTransferEvent(states: states, format: format)
        let notification = try ContractNotification(
            jsonValue: .object(["ContractAddress": .string("untrusted"), "States": states]))
        #expect(try NativeTransferEvent(notification: notification, format: format) == event)
        let expected = try #require(vector.expected)
        #expect(event.functionName == "transfer" && event.format == format)
        #expect(event.from == expected.from && event.to == expected.to && String(event.amount) == expected.amount)
        events.append(
            .init(
                id: vector.id, eventJSONHex: Hex.encode(try event.encoded()),
                parsed: .init(from: event.from, to: event.to, amount: String(event.amount), sender: nil))
        )
    }
    #expect(records.count == 76 && events.count == 7)
    if let path = ProcessInfo.processInfo.environment["ONT_NATIVE_PAYLOAD_RECORDS"] {
        try JSONEncoder().encode(NativePayloadVectors.Output(records: records, events: events)).write(
            to: URL(fileURLWithPath: path), options: .atomic)
    }
}

@Test func nativePayloadGrammarRejectsTruncationAndUnexpectedInstructions() throws {
    let (vectors, _) = try NativePayloadVectors.load()
    for method in ["transfer", "transferFrom", "transferV2", "transferFromV2"] {
        let record = try #require(vectors.records.first { $0.id == method + "-17" })
        let script = try Hex.decode(record.scriptHex)
        for count in 0..<script.count {
            #expect(throws: (any Error).self) { try NativeTransferPayload(script: Data(script.prefix(count))) }
        }
        #expect(throws: (any Error).self) { try NativeTransferPayload(script: script + Data([0])) }
        let limits = try NativePayloadLimits(maximumInputBytes: script.count)
        #expect(try NativeTransferPayload(script: script, limits: limits).method.rawValue == method)
        #expect(throws: (any Error).self) {
            try NativeTransferPayload(script: script, limits: NativePayloadLimits(maximumInputBytes: script.count - 1))
        }
    }
    let record = try #require(vectors.records.first { $0.id == "multi-2" })
    let code = try Hex.decode(record.scriptHex)
    #expect(throws: NativePayloadError.limitExceeded) {
        try NativeTransferPayload(script: code, limits: NativePayloadLimits(maximumTransfers: 1))
    }
    #expect(throws: NativePayloadError.limitExceeded) { try NativePayloadLimits(maximumIntegerBytes: -1) }
    #expect(throws: NativePayloadError.limitExceeded) { try NativePayloadLimits(maximumTransfers: -1) }
    let large = try #require(vectors.records.first { $0.id == "large-v2" })
    #expect(throws: NativePayloadError.limitExceeded) {
        try NativeTransferPayload(
            script: Hex.decode(large.scriptHex), limits: NativePayloadLimits(maximumIntegerBytes: 16))
    }
    let notNative = try TransactionDraft.invokeNeo(
        contract: .ont, parameters: [.string("transfer")], gasPrice: 0, gasLimit: 0, nonce: 0)
    #expect(throws: (any Error).self) {
        try NativeTransferPayload(serializedTransaction: TransactionEnvelope(draft: notNative).serialized)
    }
    let wasm = try TransactionDraft.invokeWasm(
        contract: .ont, method: Data("transfer".utf8), parameters: [], gasPrice: 0, gasLimit: 0, nonce: 0)
    #expect(throws: NativePayloadError.unsupportedPayload) {
        try NativeTransferPayload(serializedTransaction: TransactionEnvelope(draft: wasm).serialized)
    }
    // Unknown operations are rejected even when their structure matches a transfer.
    let unknown = try ContractScript.native(
        contract: .ont, method: Data("approve".utf8),
        parameters: [.array([.structure([.address(.ont), .address(.ong), .integer(1)])])])
    #expect(throws: NativePayloadError.unsupportedPayload) { try NativeTransferPayload(script: unknown) }
}

@Test func nativeTransferEventsRejectAmbiguousNumbersAndEnforceLimits() throws {
    let value = try JSONValue(json: Data(#"["transfer","from","to",9007199254740993,1]"#.utf8))
    #expect(try NativeTransferEvent(states: value, format: .v2).amount == BigInt("9007199254740993000000001"))
    #expect(throws: NativePayloadError.limitExceeded) {
        try NativeTransferEvent(states: value, format: .v2, maximumIntegerDigits: 15)
    }
    #expect(throws: NativePayloadError.limitExceeded) {
        try NativeTransferEvent(states: value, format: .v2, maximumIntegerDigits: -1)
    }
    #expect(throws: NativePayloadError.unsupportedPayload) { try NativeTransferEvent(states: value, format: .v1) }
    let fraction = try JSONValue(json: Data(#"["transfer","from","to",1,1e2]"#.utf8))
    #expect(throws: JSONValueError.invalidNumber) { try NativeTransferEvent(states: fraction, format: .v2) }
}
