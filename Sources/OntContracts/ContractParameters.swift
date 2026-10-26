import BigInt
import Foundation
import OntClient
import OntCore

/// Struct fields are explicitly ordered; Swift reflection is not a wire schema.
public indirect enum NeoVMParameter: Sendable, Equatable {
    case boolean(Bool)
    case integer(BigInt)
    case bytes(Data)
    case string(String)
    case address(Address)
    case hash(Hash256)
    case array([NeoVMParameter])
    case structure([NeoVMParameter])
}

/// WASM integers occupy 16 signed little-endian bytes; .byte is a distinct ABI type.
public indirect enum WasmVMParameter: Sendable, Equatable {
    case boolean(Bool)
    case byte(UInt8)
    case integer(BigInt)
    case bytes(Data)
    case string(String)
    case address(Address)
    case hash(Hash256)
    case array([WasmVMParameter])
}

public enum ContractParameterError: Error, Equatable, Sendable {
    case limitExceeded
    case integerOutsideInt128
}

public struct ContractParameterLimits: Sendable, Equatable {
    public let maximumBytes: Int
    public let maximumDepth: Int
    public let maximumValues: Int

    public init(maximumBytes: Int = 1024 * 1024, maximumDepth: Int = 64, maximumValues: Int = 65536) throws {
        guard (0...1024 * 1024).contains(maximumBytes), (0...128).contains(maximumDepth), maximumValues >= 0 else {
            throw ContractParameterError.limitExceeded
        }
        self.maximumBytes = maximumBytes
        self.maximumDepth = maximumDepth
        self.maximumValues = maximumValues
    }
}

/// Encoding only. No signing, network access or VM execution.
public enum ContractScript {
    public static func neoParameters(_ parameters: [NeoVMParameter], limits: ContractParameterLimits? = nil) throws
        -> Data
    {
        let limits = try limits ?? ContractParameterLimits()
        var builder = try NeoScriptBuilder(maximumBytes: limits.maximumBytes)
        var budget = ParameterBudget(limits: limits)
        try appendNeo(parameters, depth: 0, builder: &builder, budget: &budget)
        return builder.bytes
    }

    public static func neoVM(contract: Address, parameters: [NeoVMParameter], limits: ContractParameterLimits? = nil)
        throws -> Data
    {
        let limits = try limits ?? ContractParameterLimits()
        guard limits.maximumBytes >= 21 else { throw ContractParameterError.limitExceeded }
        let argumentLimits = try ContractParameterLimits(
            maximumBytes: limits.maximumBytes - 21, maximumDepth: limits.maximumDepth,
            maximumValues: limits.maximumValues)
        return try neoParameters(parameters, limits: argumentLimits) + Data([0x67]) + contract.wireBytes
    }

    /// The SDK native wrapper inserts an empty argument when no parameters were supplied.
    public static func native(
        contract: Address, version: UInt8 = 0, method: Data, parameters: [NeoVMParameter],
        limits: ContractParameterLimits? = nil
    ) throws -> Data {
        let limits = try limits ?? ContractParameterLimits()
        var builder = try NeoScriptBuilder(maximumBytes: limits.maximumBytes)
        var budget = ParameterBudget(limits: limits)
        try appendNeo(parameters.isEmpty ? [.bytes(Data())] : parameters, depth: 0, builder: &builder, budget: &budget)
        try builder.pushBytes(method)
        try builder.pushBytes(contract.wireBytes)
        try builder.pushInteger(BigInt(version))
        try builder.appendOpcode(0x68)
        try builder.pushBytes(Data("Ontology.Native.Invoke".utf8))
        return builder.bytes
    }

    public static func wasmParameters(_ parameters: [WasmVMParameter], limits: ContractParameterLimits? = nil) throws
        -> Data
    {
        let limits = try limits ?? ContractParameterLimits()
        var writer = ParameterWriter(maximumBytes: limits.maximumBytes)
        var budget = ParameterBudget(limits: limits)
        try appendWasm(parameters, depth: 0, writer: &writer, budget: &budget)
        return writer.data
    }

    /// Method bytes are the first ABI argument, followed by parameters in input order.
    public static func wasmVM(
        contract: Address, method: Data, parameters: [WasmVMParameter], limits: ContractParameterLimits? = nil
    ) throws -> Data {
        let limits = try limits ?? ContractParameterLimits()
        let arguments = try wasmParameters([.bytes(method)] + parameters, limits: limits)
        var writer = ParameterWriter(maximumBytes: limits.maximumBytes)
        try writer.append(contract.wireBytes)
        try writer.appendVarBytes(arguments)
        return writer.data
    }

    private static func appendNeo(
        _ parameters: [NeoVMParameter], depth: Int, builder: inout NeoScriptBuilder, budget: inout ParameterBudget
    ) throws {
        try budget.requireValues(parameters.count)
        for parameter in parameters.reversed() {
            try budget.consume(depth: depth)
            switch parameter {
            case .boolean(let value): try builder.pushBoolean(value)
            case .integer(let value): try builder.pushInteger(value)
            case .bytes(let value): try builder.pushBytes(value)
            case .string(let value):
                guard value.utf8.count <= builder.maximumBytes else { throw ContractParameterError.limitExceeded }
                try builder.pushBytes(Data(value.utf8))
            case .address(let value): try builder.pushBytes(value.wireBytes)
            case .hash(let value): try builder.pushBytes(value.wireBytes)
            case .array(let values):
                try appendNeo(values, depth: depth + 1, builder: &builder, budget: &budget)
                try builder.pushInteger(BigInt(values.count))
                try builder.appendOpcode(0xc1)
            case .structure(let fields):
                try budget.requireValues(fields.count)
                try builder.pushInteger(0)
                try builder.appendOpcode(0xc6)
                try builder.appendOpcode(0x6b)
                for field in fields {
                    try appendNeo([field], depth: depth + 1, builder: &builder, budget: &budget)
                    try builder.appendOpcode(0x6a)
                    try builder.appendOpcode(0x7c)
                    try builder.appendOpcode(0xc8)
                }
                try builder.appendOpcode(0x6c)
            }
        }
    }

    private static func appendWasm(
        _ parameters: [WasmVMParameter], depth: Int, writer: inout ParameterWriter, budget: inout ParameterBudget
    ) throws {
        try budget.requireValues(parameters.count)
        for parameter in parameters {
            try budget.consume(depth: depth)
            switch parameter {
            case .boolean(let value): try writer.append(Data([value ? 1 : 0]))
            case .byte(let value): try writer.append(Data([value]))
            case .integer(let value):
                let bound = BigInt(1) << 127
                guard value >= -bound, value < bound else { throw ContractParameterError.integerOutsideInt128 }
                let bits = value < 0 ? value + (BigInt(1) << 128) : value
                var bytes = Data(bits.magnitude.serialize().reversed())
                bytes.append(Data(repeating: 0, count: 16 - bytes.count))
                try writer.append(bytes)
            case .bytes(let value): try writer.appendVarBytes(value)
            case .string(let value):
                try writer.requireCapacity(value.utf8.count)
                try writer.appendVarBytes(Data(value.utf8))
            case .address(let value): try writer.append(value.wireBytes)
            case .hash(let value): try writer.append(value.wireBytes)
            case .array(let values):
                try budget.requireValues(values.count)
                try writer.appendVarUInt(UInt64(values.count))
                try appendWasm(values, depth: depth + 1, writer: &writer, budget: &budget)
            }
        }
    }
}

private struct ParameterBudget {
    let limits: ContractParameterLimits
    private var consumed = 0
    init(limits: ContractParameterLimits) { self.limits = limits }
    func requireValues(_ count: Int) throws {
        guard count <= limits.maximumValues - consumed else { throw ContractParameterError.limitExceeded }
    }
    mutating func consume(depth: Int) throws {
        guard depth <= limits.maximumDepth else { throw ContractParameterError.limitExceeded }
        try requireValues(1)
        consumed += 1
    }
}

private struct ParameterWriter {
    let maximumBytes: Int
    private var writer = BinaryWriter()
    var data: Data { writer.data }
    init(maximumBytes: Int) { self.maximumBytes = maximumBytes }
    func requireCapacity(_ count: Int) throws {
        guard count <= maximumBytes - writer.data.count else { throw ContractParameterError.limitExceeded }
    }
    mutating func append(_ bytes: Data) throws {
        try requireCapacity(bytes.count)
        writer.writeBytes(bytes)
    }
    mutating func appendVarUInt(_ value: UInt64) throws {
        var prefix = BinaryWriter()
        prefix.writeVarUInt(value)
        try append(prefix.data)
    }
    mutating func appendVarBytes(_ bytes: Data) throws {
        var prefix = BinaryWriter()
        prefix.writeVarUInt(UInt64(bytes.count))
        try requireCapacity(prefix.data.count)
        guard bytes.count <= maximumBytes - writer.data.count - prefix.data.count else {
            throw ContractParameterError.limitExceeded
        }
        writer.writeBytes(prefix.data)
        writer.writeBytes(bytes)
    }
}

extension TransactionDraft {
    public static func invokeNeo(
        contract: Address, parameters: [NeoVMParameter], gasPrice: UInt64, gasLimit: UInt64, nonce: UInt32? = nil,
        limits: ContractParameterLimits? = nil
    ) throws -> Self {
        try invokeNeo(
            code: ContractScript.neoVM(contract: contract, parameters: parameters, limits: limits), gasPrice: gasPrice,
            gasLimit: gasLimit, nonce: nonce)
    }

    public static func invokeNative(
        contract: Address, version: UInt8 = 0, method: Data, parameters: [NeoVMParameter], gasPrice: UInt64,
        gasLimit: UInt64,
        nonce: UInt32? = nil, limits: ContractParameterLimits? = nil
    ) throws -> Self {
        try invokeNeo(
            code: ContractScript.native(
                contract: contract, version: version, method: method, parameters: parameters, limits: limits),
            gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
    }

    public static func invokeWasm(
        contract: Address, method: Data, parameters: [WasmVMParameter], gasPrice: UInt64, gasLimit: UInt64,
        nonce: UInt32? = nil, limits: ContractParameterLimits? = nil
    ) throws -> Self {
        try Self(
            payload: .invokeWasm(
                ContractScript.wasmVM(contract: contract, method: method, parameters: parameters, limits: limits)),
            nonce: nonce ?? UInt32.random(in: .min ... .max), gasPrice: gasPrice, gasLimit: gasLimit)
    }
}
