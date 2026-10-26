import BigInt
import Foundation
import OntSDK
import Testing

@Test func dynamicJSONPreservesAllNumericTokensAndUnicode() throws {
    let input = Data(
        #"{"huge":1234567890123456789012345678901234567890,"gas":18446744073709551615,"fraction":-0.123456789012345678901234567890,"exponent":1.23456789E+9999,"values":[null,true,false,"本体\n\uD83D\uDE80",-0]}"#
            .utf8)
    let value = try JSONValue(json: input)
    let object = try #require(value.objectValue)
    #expect(try object["huge"]?.integer() == BigInt("1234567890123456789012345678901234567890"))
    #expect(try object["gas"]?.integer() == BigInt(UInt64.max))
    #expect(object["fraction"] == .number(try JSONNumber("-0.123456789012345678901234567890")))
    #expect(object["exponent"] == .number(try JSONNumber("1.23456789E+9999")))
    #expect(object["values"]?.arrayValue?[3] == .string("本体\n🚀"))
    #expect(try JSONValue(json: value.encoded()) == value)
    #expect(throws: JSONValueError.invalidNumber) { try object["exponent"]?.integer() }
    #expect(throws: JSONValueError.unexpectedType) { try JSONValue.string("123").integer() }
    for valid in ["0", "-0", "-1", "100000000000000000000000000000", "1.0", "1e0", "1E+10", "1e-10"] {
        #expect(try JSONNumber(valid).rawValue == valid)
        #expect(try JSONValue(json: Data(valid.utf8)) == .number(JSONNumber(valid)))
    }
}

@Test func dynamicJSONRejectsMalformedInputAndAmbiguousKeys() throws {
    let invalid = [
        "", " ", "[", "{", "[1,]", "{\"a\":1,}", "[1 2]", "{a:1}", "null true", "truex",
        "01", "-01", "+1", "1.", "1e", "1e+", "NaN", "Infinity", "\"\\x\"", "\"\\uD800\"", "\"\n\"",
    ]
    for input in invalid {
        #expect(throws: (any Error).self) { try JSONValue(json: Data(input.utf8)) }
    }
    #expect(throws: JSONValueError.duplicateKey("a")) {
        try JSONValue(json: Data(#"{"a":1,"a":2}"#.utf8))
    }
    // Swift String equality normalizes Unicode: reject ambiguity rather than drop a field.
    #expect(throws: JSONValueError.self) {
        try JSONValue(json: Data(#"{"é":1,"e\u0301":2}"#.utf8))
    }
    #expect(throws: JSONValueError.self) { try JSONValue(json: Data([34, 255, 34])) }
    for invalid in ["", "00", "1 ", "1x", "--1", "1..0", "1e-", "٠"] {
        #expect(throws: JSONValueError.invalidNumber) { try JSONNumber(invalid) }
    }
}

@Test func jsonParsingAndWritingEnforceResourceLimits() throws {
    #expect(throws: JSONValueError.limitExceeded) {
        try JSONValue(json: Data("[[[0]]]".utf8), limits: JSONLimits(maximumDepth: 2))
    }
    #expect(throws: JSONValueError.limitExceeded) {
        try JSONValue(json: Data("[0,1]".utf8), limits: JSONLimits(maximumValues: 2))
    }
    #expect(throws: JSONValueError.limitExceeded) {
        try JSONValue(json: Data("null".utf8), limits: JSONLimits(maximumBytes: 3))
    }
    #expect(throws: JSONValueError.limitExceeded) {
        try JSONValue(json: Data("\"abc\"".utf8), limits: JSONLimits(maximumStringBytes: 2))
    }
    let value = JSONValue.array([.array([.number(JSONNumber(integer: 1))])])
    #expect(throws: JSONValueError.limitExceeded) { try value.encoded(limits: JSONLimits(maximumDepth: 1)) }
    #expect(throws: JSONValueError.limitExceeded) { try value.encoded(limits: JSONLimits(maximumValues: 1)) }
    #expect(throws: JSONValueError.limitExceeded) { try value.encoded(limits: JSONLimits(maximumBytes: 1)) }
    #expect(throws: JSONValueError.limitExceeded) {
        try JSONValue.string("abc").encoded(limits: JSONLimits(maximumStringBytes: 2))
    }
}

@Test func preExecutionKeepsGasPrecisionAndGoVMConversionBehavior() throws {
    let result = try PreExecutionResult(
        json: Data(#"{"State":1,"Gas":18446744073709551615,"Result":["01","ff","6869",["8000",""]]}"#.utf8))
    #expect(result.state == 1)
    #expect(result.gas == UInt64.max)
    let values = try #require(result.result).array()
    #expect(try values[0].boolean())
    #expect(try !values[1].boolean())
    #expect(try values[1].integer() == -1)
    #expect(try values[2].string() == "hi")
    #expect(try values[3].array()[0].integer() == 128)
    #expect(try values[3].array()[1].integer() == 0)
    let missing = try PreExecutionResult(json: Data(#"{"State":0,"Gas":9007199254740993}"#.utf8))
    #expect(missing.result == nil)
    #expect(missing.gas == 9_007_199_254_740_993)
    for json in [
        #"{"State":256,"Gas":0}"#, #"{"State":-1,"Gas":0}"#, #"{"State":1,"Gas":18446744073709551616}"#,
        #"{"State":1,"Gas":-1}"#, #"{"State":1,"Gas":1.5}"#, #"{"State":1,"Gas":"1"}"#,
        #"{"State":1}"#, #"{"Gas":0}"#, #"{"State":1,"Gas":0,"Result":null}"#, #"{"State":1,"Gas":0,"Result":[true]}"#,
    ] {
        #expect(throws: (any Error).self) { try PreExecutionResult(json: Data(json.utf8)) }
    }
    #expect(throws: JSONValueError.unexpectedType) { try VMResult.array([]).boolean() }
    #expect(throws: EncodingError.invalidHex) { try VMResult.scalar("gg").bytes() }
    #expect(throws: EncodingError.invalidUTF8) { try VMResult.scalar("ff").string() }
}

@Test func preExecutionConversionsMatchPinnedGoFixtures() throws {
    let url = try #require(Bundle.module.url(forResource: "core", withExtension: "json", subdirectory: "Fixtures"))
    let fixture = try JSONDecoder().decode(PreExecutionFixture.self, from: Data(contentsOf: url))
    for vector in fixture.preExecutions {
        let value = try PreExecutionResult(json: Data(vector.json.utf8))
        #expect(value.state == vector.state)
        #expect(value.gas == UInt64(vector.gas))
        try compare(try #require(value.result), with: vector.result)
    }
    let difference = fixture.preExecutionPrecisionDifference
    #expect(difference.observedGoGas != difference.expectedSwiftGas)
    #expect(try PreExecutionResult(json: Data(difference.json.utf8)).gas == UInt64(difference.expectedSwiftGas))
}

private func compare(_ value: VMResult, with expected: PreExecutionFixture.Result) throws {
    if let children = expected.array {
        let values = try value.array()
        #expect(values.count == children.count)
        for (value, child) in zip(values, children) { try compare(value, with: child) }
        return
    }
    #expect(try value.boolean() == expected.boolean)
    if let bytes = expected.bytesHex {
        #expect(Hex.encode(try value.bytes()) == bytes)
    } else {
        #expect(throws: EncodingError.self) { try value.bytes() }
    }
    if let integer = expected.integerDecimal { #expect(try value.integer() == BigInt(integer)) }
    if let text = expected.text { #expect(try value.string() == text) }
}

private struct PreExecutionFixture: Decodable {
    struct Result: Decodable {
        let array: [Result]?
        let boolean: Bool?
        let bytesHex: String?
        let integerDecimal: String?
        let text: String?
    }
    struct Vector: Decodable {
        let json: String
        let state: UInt8
        let gas: String
        let result: Result
    }
    struct Difference: Decodable {
        let json: String
        let observedGoGas: String
        let expectedSwiftGas: String
    }
    let preExecutions: [Vector]
    let preExecutionPrecisionDifference: Difference
}
