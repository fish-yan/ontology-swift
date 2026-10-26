import Foundation

public enum DeploymentVM: UInt8, Sendable {
    case legacyNeo = 0
    case neo = 1
    case wasm = 3
}

/// Go strings may contain non-UTF8 bytes. Preserve metadata byte-for-byte;
/// applications can decode explicitly without a lossy transaction round trip.
public struct DeploymentMetadata: Sendable, Equatable {
    public let name: Data
    public let version: Data
    public let author: Data
    public let email: Data
    public let description: Data

    public init(name: Data, version: Data, author: Data, email: Data, description: Data) throws {
        guard [name, version, author, email].allSatisfy({ $0.count <= 252 }), description.count <= 65536 else {
            throw TransactionDecodingError.invalidDeployment
        }
        self.name = name
        self.version = version
        self.author = author
        self.email = email
        self.description = description
    }

    public init(
        name: String = "", version: String = "", author: String = "", email: String = "", description: String = ""
    ) throws {
        try self.init(
            name: Data(name.utf8), version: Data(version.utf8), author: Data(author.utf8), email: Data(email.utf8),
            description: Data(description.utf8))
    }
}

public struct ContractDeployment: Sendable, Equatable {
    public let code: Data
    public let virtualMachine: DeploymentVM
    public let metadata: DeploymentMetadata
    public var address: Address { Address(vmCode: code) }

    public init(code: Data, virtualMachine: DeploymentVM, metadata: DeploymentMetadata) throws {
        guard code.count <= (virtualMachine == .wasm ? 512 * 1024 : 1024 * 1024) else {
            throw TransactionDecodingError.invalidDeployment
        }
        self.code = code
        self.virtualMachine = virtualMachine
        self.metadata = metadata
    }

    public init(serialized: Data, limits: DecodingLimits? = nil) throws {
        var reader = try BinaryReader(data: serialized, limits: limits)
        try self.init(reader: &reader)
        try reader.requireEnd()
    }

    public init(reader: inout BinaryReader) throws {
        var cursor = reader
        let code = try cursor.readVarBytes()
        guard let machine = DeploymentVM(rawValue: try cursor.readByte()) else {
            throw TransactionDecodingError.invalidDeployment
        }
        let metadata = try DeploymentMetadata(
            name: cursor.readVarBytes(), version: cursor.readVarBytes(), author: cursor.readVarBytes(),
            email: cursor.readVarBytes(), description: cursor.readVarBytes())
        try self.init(code: code, virtualMachine: machine, metadata: metadata)
        reader = cursor
    }

    /// JSON hex response used by Go utils.GetSmartContract. Empty/null means
    /// absence; malformed hex or trailing payload data is never silently kept.
    public static func decodeRPCResult(_ json: Data, limits: DecodingLimits? = nil) throws -> Self? {
        let value = try JSONValue(json: json)
        if value == .null { return nil }
        guard let text = value.stringValue else { throw JSONValueError.unexpectedType }
        if text.isEmpty { return nil }
        return try Self(serialized: Hex.decode(text, maximumBytes: 2 * 1024 * 1024), limits: limits)
    }

    public var serialized: Data {
        var writer = BinaryWriter()
        writer.writeVarBytes(code)
        writer.writeByte(virtualMachine.rawValue)
        for field in [metadata.name, metadata.version, metadata.author, metadata.email, metadata.description] {
            writer.writeVarBytes(field)
        }
        return writer.data
    }
}
