import BigInt
import Foundation
import OntClient
import OntContracts
import OntCore
import Testing

private struct ContractParameterVectors: Decodable {
    struct Parameter: Decodable {
        let kind: String
        let value: String?
        let elements: [Parameter]?

        var integer: BigInt {
            get throws {
                let text = try #require(value)
                return try #require(BigInt(text))
            }
        }
        var data: Data { get throws { try Hex.decode(value ?? "") } }
        func neo() throws -> NeoVMParameter {
            switch kind {
            case "boolean": return .boolean(value == "true")
            case "integer": return .integer(try integer)
            case "bytes": return .bytes(try data)
            case "string": return .string(try #require(value))
            case "address": return .address(try Address(wireBytes: data))
            case "hash": return .hash(try Hash256(wireBytes: data))
            case "array": return .array(try (elements ?? []).map { try $0.neo() })
            case "structure": return .structure(try (elements ?? []).map { try $0.neo() })
            default: throw ContractParameterError.limitExceeded
            }
        }
        func wasm() throws -> WasmVMParameter {
            switch kind {
            case "boolean": return .boolean(value == "true")
            case "byte":
                let text = try #require(value)
                return .byte(try #require(UInt8(text)))
            case "integer": return .integer(try integer)
            case "bytes": return .bytes(try data)
            case "string": return .string(try #require(value))
            case "address": return .address(try Address(wireBytes: data))
            case "hash": return .hash(try Hash256(wireBytes: data))
            case "array": return .array(try (elements ?? []).map { try $0.wasm() })
            default: throw ContractParameterError.limitExceeded
            }
        }
    }
    struct Record: Decodable {
        let id: String
        let vm: String
        let methodHex: String
        let version: UInt8
        let nonce: UInt32
        let parameters: [Parameter]?
        let parameterHex: String
        let codeHex: String
        let unsignedHex: String
        let hashHex: String
    }
    struct Output: Encodable {
        let id: String
        let parameterHex: String
        let codeHex: String
        let unsignedHex: String
        let hashHex: String
    }
    let goSDKRevision: String
    let addressWireHex: String
    let records: [Record]
    let invalidInt128: [String]
}

@Test func contractParameterScriptsAndTransactionsMatchGo() throws {
    let url = try #require(
        Bundle.module.url(forResource: "contract-parameters", withExtension: "json", subdirectory: "Fixtures"))
    let vectors = try JSONDecoder().decode(ContractParameterVectors.self, from: Data(contentsOf: url))
    #expect(vectors.goSDKRevision == "7be3a87f67896f1f18a0c404107896d244d00f4a")
    #expect(vectors.records.count == 22 && vectors.invalidInt128.count == 2)
    let contract = try Address(wireBytes: Hex.decode(vectors.addressWireHex))
    var output: [ContractParameterVectors.Output] = []
    for record in vectors.records {
        let parameters = record.parameters ?? []
        let method = try Hex.decode(record.methodHex)
        let bytes: Data
        let code: Data
        let draft: TransactionDraft
        switch record.vm {
        case "wasm":
            let parameters = try parameters.map { try $0.wasm() }
            bytes = try ContractScript.wasmParameters(parameters)
            code = try ContractScript.wasmVM(contract: contract, method: method, parameters: parameters)
            draft = try .invokeWasm(
                contract: contract, method: method, parameters: parameters, gasPrice: 500, gasLimit: 20_000,
                nonce: record.nonce)
        case "native":
            let parameters = try parameters.map { try $0.neo() }
            bytes = try ContractScript.neoParameters(parameters)
            code = try ContractScript.native(
                contract: contract, version: record.version, method: method, parameters: parameters)
            draft = try .invokeNative(
                contract: contract, version: record.version, method: method, parameters: parameters, gasPrice: 500,
                gasLimit: 20_000, nonce: record.nonce)
        default:
            #expect(record.vm == "neo")
            let parameters = try parameters.map { try $0.neo() }
            bytes = try ContractScript.neoParameters(parameters)
            code = try ContractScript.neoVM(contract: contract, parameters: parameters)
            draft = try .invokeNeo(
                contract: contract, parameters: parameters, gasPrice: 500, gasLimit: 20_000, nonce: record.nonce)
        }
        #expect(Hex.encode(bytes) == record.parameterHex, "parameters: \(record.id)")
        #expect(Hex.encode(code) == record.codeHex, "code: \(record.id)")
        #expect(Hex.encode(draft.unsignedBytes) == record.unsignedHex, "transaction: \(record.id)")
        #expect(draft.hash.hex == record.hashHex, "hash: \(record.id)")
        output.append(
            .init(
                id: record.id, parameterHex: Hex.encode(bytes), codeHex: Hex.encode(code),
                unsignedHex: Hex.encode(draft.unsignedBytes), hashHex: draft.hash.hex))
    }
    for integer in vectors.invalidInt128 {
        #expect(throws: ContractParameterError.integerOutsideInt128) {
            try ContractScript.wasmParameters([.integer(#require(BigInt(integer)))])
        }
    }
    if let path = ProcessInfo.processInfo.environment["ONT_CONTRACT_PARAMETER_RECORDS"] {
        try JSONEncoder().encode(output).write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}

@Test func contractParametersEnforceDepthValueAndByteLimits() throws {
    #expect(throws: ContractParameterError.limitExceeded) { try ContractParameterLimits(maximumDepth: 129) }
    #expect(throws: ContractParameterError.limitExceeded) { try ContractParameterLimits(maximumBytes: -1) }
    #expect(throws: ContractParameterError.limitExceeded) { try ContractParameterLimits(maximumValues: -1) }
    let none = try ContractParameterLimits(maximumBytes: 0, maximumDepth: 0, maximumValues: 0)
    #expect(try ContractScript.neoParameters([], limits: none).isEmpty)
    #expect(try ContractScript.wasmParameters([], limits: none).isEmpty)
    #expect(throws: ContractParameterError.limitExceeded) {
        try ContractScript.neoParameters([.boolean(false)], limits: none)
    }
    #expect(throws: ContractParameterError.limitExceeded) {
        try ContractScript.wasmParameters([.array([])], limits: none)
    }
    let flat = try ContractParameterLimits(maximumDepth: 0)
    #expect(try ContractScript.neoParameters([.array([])], limits: flat) == Data([0, 0xc1]))
    #expect(throws: ContractParameterError.limitExceeded) {
        try ContractScript.neoParameters([.structure([.integer(1)])], limits: flat)
    }
    #expect(throws: ContractParameterError.limitExceeded) {
        try ContractScript.wasmParameters([.array([.integer(1)])], limits: flat)
    }
    let two = try ContractParameterLimits(maximumValues: 2)
    #expect(throws: ContractParameterError.limitExceeded) {
        try ContractScript.neoParameters([.array([.integer(1), .integer(2)])], limits: two)
    }
    #expect(throws: ContractParameterError.limitExceeded) {
        try ContractScript.wasmParameters([.array([.integer(1), .integer(2)])], limits: two)
    }
    let oneByte = try ContractParameterLimits(maximumBytes: 1)
    #expect(try ContractScript.neoParameters([.boolean(true)], limits: oneByte) == Data([0x51]))
    #expect(try ContractScript.wasmParameters([.byte(255)], limits: oneByte) == Data([255]))
    #expect(throws: (any Error).self) { try ContractScript.neoParameters([.bytes(Data([1]))], limits: oneByte) }
    #expect(throws: ContractParameterError.limitExceeded) {
        try ContractScript.wasmParameters([.bytes(Data([1]))], limits: oneByte)
    }
    let script = try ContractScript.native(contract: .ont, method: Data("m".utf8), parameters: [])
    #expect(
        try ContractScript.native(
            contract: .ont, method: Data("m".utf8), parameters: [],
            limits: ContractParameterLimits(maximumBytes: script.count)) == script)
    #expect(throws: (any Error).self) {
        try ContractScript.native(
            contract: .ont, method: Data("m".utf8), parameters: [],
            limits: ContractParameterLimits(maximumBytes: script.count - 1))
    }
    let wasm = try ContractScript.wasmVM(contract: .ont, method: Data(), parameters: [])
    #expect(
        try ContractScript.wasmVM(
            contract: .ont, method: Data(), parameters: [], limits: ContractParameterLimits(maximumBytes: wasm.count))
            == wasm)
    #expect(throws: ContractParameterError.limitExceeded) {
        try ContractScript.wasmVM(
            contract: .ont, method: Data(), parameters: [],
            limits: ContractParameterLimits(maximumBytes: wasm.count - 1))
    }
    let neo = try ContractScript.neoVM(contract: .ont, parameters: [])
    #expect(neo.count == 21)
    #expect(throws: ContractParameterError.limitExceeded) {
        try ContractScript.neoVM(contract: .ont, parameters: [], limits: ContractParameterLimits(maximumBytes: 20))
    }
    #expect(try ContractScript.neoParameters([.integer(16)]) == Data([1, 16]))
    #expect(try ContractScript.wasmParameters([.integer(16)]).count == 16)
}
