import Foundation
import OntSDK
import Testing

@Test func chainResultModelsMatchPinnedGoParsers() throws {
    let url = try #require(Bundle.module.url(forResource: "core", withExtension: "json", subdirectory: "Fixtures"))
    let vectors = try JSONDecoder().decode(ResultFixture.self, from: Data(contentsOf: url)).chainResults
    for vector in vectors {
        let input = Data(vector.json.utf8)
        if !vector.accepted {
            #expect(throws: (any Error).self) { try decode(vector.family, data: input) }
            continue
        }
        let expected = try JSONValue(json: Data(#require(vector.goJSON).utf8))
        switch vector.family {
        case "event":
            let value = try SmartContractEvent.decodeOptional(json: input)
            if expected == .null {
                #expect(value == nil)
                continue
            }
            let actual = try #require(value)
            try checkEvent(actual, expected: SmartContractEvent(jsonValue: expected))
            try preserved(actual, input: input)
        case "eventList":
            let values = try SmartContractEvent.decodeList(json: input)
            if expected == .null {
                #expect(values == nil)
                continue
            }
            let actual = try #require(values)
            let expectedValues = try #require(expected.arrayValue)
            #expect(actual.count == expectedValues.count)
            for (value, expected) in zip(actual, expectedValues) {
                if expected == .null {
                    #expect(value == nil)
                    continue
                }
                let event = try #require(value)
                let go = try SmartContractEvent(jsonValue: expected)
                if vector.classification == nil {
                    try checkEvent(event, expected: go)
                } else {
                    let notification = try #require(event.notifications.first ?? nil)
                    let goNotification = try #require(go.notifications.first ?? nil)
                    #expect(try notification.states.arrayValue?[0].integer(UInt64.self) == 9_007_199_254_740_993)
                    #expect(try goNotification.states.arrayValue?[0].integer(UInt64.self) == 9_007_199_254_740_992)
                }
            }
        case "log":
            let value = try ContractLog.decodeOptional(json: input)
            if expected == .null {
                #expect(value == nil)
                continue
            }
            let actual = try #require(value)
            let go = try ContractLog(jsonValue: expected)
            #expect(actual.transactionHash == go.transactionHash)
            #expect(actual.contractAddress == go.contractAddress)
            #expect(actual.message == go.message)
            try preserved(actual, input: input)
        case "blockHashes":
            let actual = try BlockTransactionHashes(json: input)
            let fields = try #require(expected.objectValue)
            #expect(actual.hash == (try wireHash(#require(fields["Hash"]))))
            #expect(actual.height == (try fields["Height"]?.integer(UInt32.self)))
            let transactions = try #require(fields["Transactions"]?.arrayValue).map { try wireHash($0) }
            #expect(actual.transactions == transactions)
            try preserved(actual, input: input)
        case "mempoolState":
            let actual = try MempoolTransactionState(json: input)
            let go = try MempoolTransactionState(jsonValue: expected)
            #expect(actual.items.count == go.items.count)
            for (actual, go) in zip(actual.items, go.items) {
                #expect(actual?.height == go?.height)
                #expect(actual?.validatorType == go?.validatorType)
                #expect(actual?.errorCode == go?.errorCode)
            }
            try preserved(actual, input: input)
        case "mempoolCount":
            let actual = try MempoolTransactionCount(json: input)
            #expect(actual.verified == (try expected.objectValue?["Verified"]?.integer(UInt32.self)))
            #expect(actual.verifying == (try expected.objectValue?["Verifing"]?.integer(UInt32.self)))
            try preserved(actual, input: input)
        case "merkleProof":
            let actual = try MerkleProofResponse(json: input)
            let go = try MerkleProofResponse(jsonValue: expected)
            #expect(actual.type == go.type)
            #expect(actual.transactionsRoot == go.transactionsRoot)
            #expect(actual.blockHeight == go.blockHeight)
            #expect(actual.currentBlockRoot == go.currentBlockRoot)
            #expect(actual.currentBlockHeight == go.currentBlockHeight)
            #expect(actual.targetHashes == go.targetHashes)
            try preserved(actual, input: input)
        case "crossStatesProof":
            let actual = try CrossStatesProofResponse(json: input)
            let go = try CrossStatesProofResponse(jsonValue: expected)
            #expect(actual.type == go.type)
            #expect(actual.auditPath == go.auditPath)
            try preserved(actual, input: input)
        default: Issue.record("Unknown fixture family: \(vector.family)")
        }
    }
}

@Test func typedModelsPreserveUnknownFieldsAndRejectAmbiguousKnownFields() throws {
    let bytes = Data(
        #"{"txhash":"abc","STATE":1,"GasConsumed":9007199254740993,"Notify":[{"ContractAddress":"0x1234","States":{"large":123456789012345678901234567890},"future":null}],"Future":1,"future":2}"#
            .utf8)
    let event = try SmartContractEvent(json: bytes)
    #expect(event.gasConsumed == 9_007_199_254_740_993)
    try preserved(event, input: bytes)
    #expect(event.jsonValue.objectValue?["Future"] != event.jsonValue.objectValue?["future"])
    #expect(throws: JSONValueError.duplicateKey("State")) {
        try SmartContractEvent(json: Data(#"{"State":1,"state":2}"#.utf8))
    }
    #expect(throws: EncodingError.self) { try BlockTransactionHashes(json: Data("null".utf8)) }
    #expect(try SmartContractEvent.decodeList(json: Data("[null]".utf8))?.first == .some(nil))
    #expect(throws: JSONValueError.self) { try SmartContractEvent.decodeList(json: Data("{}".utf8)) }
}

private func preserved<T: JSONModel>(_ model: T, input: Data) throws {
    #expect(try JSONValue(json: model.encoded()) == JSONValue(json: input))
}

private func checkEvent(_ actual: SmartContractEvent, expected: SmartContractEvent) throws {
    #expect(actual.transactionHash == expected.transactionHash)
    #expect(actual.state == expected.state)
    #expect(actual.gasConsumed == expected.gasConsumed)
    #expect(actual.notifications.count == expected.notifications.count)
    for (actual, expected) in zip(actual.notifications, expected.notifications) {
        #expect(actual?.contractAddress == expected?.contractAddress)
        #expect(actual?.states == expected?.states)
    }
}

private func wireHash(_ value: JSONValue) throws -> Hash256 {
    let bytes = try #require(value.arrayValue).map { try $0.integer(UInt8.self) }
    return try Hash256(wireBytes: Data(bytes))
}

private func decode(_ family: String, data: Data) throws {
    switch family {
    case "event": _ = try SmartContractEvent.decodeOptional(json: data)
    case "eventList": _ = try SmartContractEvent.decodeList(json: data)
    case "log": _ = try ContractLog.decodeOptional(json: data)
    case "blockHashes": _ = try BlockTransactionHashes(json: data)
    case "mempoolState": _ = try MempoolTransactionState(json: data)
    case "mempoolCount": _ = try MempoolTransactionCount(json: data)
    case "merkleProof": _ = try MerkleProofResponse(json: data)
    case "crossStatesProof": _ = try CrossStatesProofResponse(json: data)
    default: Issue.record("Unknown fixture family")
    }
}

private struct ResultFixture: Decodable {
    struct Vector: Decodable {
        let family: String
        let json: String
        let accepted: Bool
        let goJSON: String?
        let classification: String?
    }
    let chainResults: [Vector]
}
