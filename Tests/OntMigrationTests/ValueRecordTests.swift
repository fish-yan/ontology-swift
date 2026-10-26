import BigInt
import Foundation
import OntSDK
import Testing

@Test func transferRecordsMatchAllEightGoStructShapes() throws {
    for vector in try ValueFixture.load().transferRecords {
        let delegated = vector.family.hasPrefix("delegated")
        let state = vector.family.lowercased().contains("state")
        let large = vector.family.hasSuffix("V2")
        switch (state, large) {
        case (false, false):
            try checkTransfer(
                vector, decode: { try TokenTransferInfo(json: $0, delegated: delegated) },
                rebuild: { TokenTransferInfo(from: $0.from, to: $0.to, amount: $0.amount, sender: $0.sender) })
        case (false, true):
            try checkTransfer(
                vector, decode: { try TokenTransferInfoV2(json: $0, delegated: delegated) },
                rebuild: { TokenTransferInfoV2(from: $0.from, to: $0.to, amount: $0.amount, sender: $0.sender) })
        case (true, false):
            try checkTransfer(
                vector, decode: { try TokenTransfer(json: $0, delegated: delegated) },
                rebuild: { TokenTransfer(from: $0.from, to: $0.to, amount: $0.amount, sender: $0.sender) })
        case (true, true):
            try checkTransfer(
                vector, decode: { try TokenTransferV2(json: $0, delegated: delegated) },
                rebuild: { TokenTransferV2(from: $0.from, to: $0.to, amount: $0.amount, sender: $0.sender) })
        }
    }
}

private func checkTransfer<P, A>(
    _ vector: ValueFixture.Transfer,
    decode: (Data) throws -> TransferRecord<P, A>, rebuild: (TransferRecord<P, A>) -> TransferRecord<P, A>
) throws {
    let data = Data(vector.json.utf8)
    if !vector.accepted {
        #expect(throws: (any Error).self) { try decode(data) }
        return
    }
    let value = try decode(data)
    let expectedJSON = Data(try #require(vector.goJSON).utf8)
    let expected = try decode(expectedJSON)
    #expect(value.from == expected.from)
    #expect(value.to == expected.to)
    #expect(value.amount == expected.amount)
    #expect(value.sender == expected.sender)
    #expect(try JSONValue(json: value.encoded()) == JSONValue(json: data))
    #expect(try JSONValue(json: rebuild(value).encoded()) == JSONValue(json: expectedJSON))
}

@Test func responseScalarsMatchPinnedGoAtAllNumericBoundaries() throws {
    for vector in try ValueFixture.load().responseValues {
        let input = Data(vector.json.utf8)
        if vector.accepted {
            #expect(try scalar(vector.family, data: input) == vector.expected)
        } else {
            #expect(throws: (any Error).self) { try scalar(vector.family, data: input) }
        }
    }
}

private func scalar(_ family: String, data: Data) throws -> String {
    switch family {
    case "version", "crossChainMessage": return try ResponseValue.string(from: data)
    case "uint32": return String(try ResponseValue.integer(UInt32.self, from: data))
    case "uint64": return String(try ResponseValue.integer(UInt64.self, from: data))
    case "int64": return String(try ResponseValue.integer(Int64.self, from: data))
    case "hash": return try ResponseValue.hash(from: data).hex
    case "storage": return Hex.encode(try ResponseValue.bytes(from: data))
    default:
        Issue.record("Unknown scalar fixture family")
        return ""
    }
}

@Test func parameterAndAssetValuesMatchGoAndRetainUnknownFields() throws {
    let fixture = try ValueFixture.load()
    for vector in fixture.globalParameters {
        let input = Data(vector.json.utf8)
        if !vector.accepted {
            #expect(throws: (any Error).self) { try GlobalParameter(json: input) }
            continue
        }
        let value = try GlobalParameter(json: input)
        #expect(value.key == vector.key)
        #expect(value.value == vector.value)
        #expect(try JSONValue(json: value.encoded()) == JSONValue(json: input))
        let constructed = GlobalParameter(key: value.key, value: value.value)
        #expect(try GlobalParameter(json: constructed.encoded()) == constructed)
    }
    for vector in fixture.nativeAssets {
        if vector.accepted {
            #expect(Hex.encode(try NativeAsset(symbol: vector.symbol).address.wireBytes) == vector.wireHex)
        } else {
            #expect(throws: NativeAssetError.unsupportedSymbol) { try NativeAsset(symbol: vector.symbol) }
        }
    }
    #expect(ProtocolConstants.transactionVersion == 0)
}

private struct ValueFixture: Decodable {
    struct Transfer: Decodable {
        let family: String
        let json: String
        let accepted: Bool
        let goJSON: String?
    }
    struct Scalar: Decodable {
        let family: String
        let json: String
        let accepted: Bool
        let expected: String?
    }
    struct Parameter: Decodable {
        let json: String
        let accepted: Bool
        let key: String?
        let value: String?
    }
    struct Asset: Decodable {
        let symbol: String
        let accepted: Bool
        let wireHex: String?
    }
    let transferRecords: [Transfer]
    let responseValues: [Scalar]
    let globalParameters: [Parameter]
    let nativeAssets: [Asset]

    static func load() throws -> ValueFixture {
        let url = try #require(Bundle.module.url(forResource: "core", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
}

@Test func hashStringRecordsRemainUnvalidatedUntilRequested() throws {
    struct Vector: Decodable {
        let json: String
        let accepted: Bool
        let goJSON: String?
    }
    struct Fixture: Decodable { let hashStrings: [Vector] }
    let url = try #require(Bundle.module.url(forResource: "core", withExtension: "json", subdirectory: "Fixtures"))
    let vectors = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url)).hashStrings
    for vector in vectors {
        let input = Data(vector.json.utf8)
        if !vector.accepted {
            #expect(throws: (any Error).self) { try BlockTransactionHashStrings(json: input) }
            continue
        }
        let actual = try BlockTransactionHashStrings(json: input)
        let expected = try BlockTransactionHashStrings(json: Data(#require(vector.goJSON).utf8))
        #expect(actual.hash == expected.hash)
        #expect(actual.height == expected.height)
        #expect(actual.transactions == expected.transactions)
        #expect(try JSONValue(json: actual.encoded()) == JSONValue(json: input))
        if (try? Hash256(hex: actual.hash)) == nil {
            #expect(throws: (any Error).self) { try actual.validated() }
        } else {
            #expect(try actual.validated().hash.hex == actual.hash)
        }
    }
}
