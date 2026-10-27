import Foundation

/// An Ontology address. Hex display uses reversed wire bytes; Base58 uses wire bytes.
public struct Address: Hashable, Sendable, CustomStringConvertible {
    public static let zero = Address(uncheckedBytes: Data(repeating: 0, count: 20))
    public static let ont = Address(uncheckedBytes: Data([UInt8](repeating: 0, count: 19) + [1]))
    public static let ong = Address(uncheckedBytes: Data([UInt8](repeating: 0, count: 19) + [2]))
    public static let ontID = Address(uncheckedBytes: Data([UInt8](repeating: 0, count: 19) + [3]))
    public static let globalParameters = Address(uncheckedBytes: Data([UInt8](repeating: 0, count: 19) + [4]))
    public static let authorization = Address(uncheckedBytes: Data([UInt8](repeating: 0, count: 19) + [6]))
    public static let governance = Address(uncheckedBytes: Data([UInt8](repeating: 0, count: 19) + [7]))
    public let wireBytes: Data

    public init(wireBytes: Data) throws {
        guard wireBytes.count == 20 else {
            throw EncodingError.invalidLength(expected: 20, actual: wireBytes.count)
        }
        self.wireBytes = wireBytes
    }

    public init(hex: String) throws {
        try self.init(wireBytes: Data(Hex.decode(hex, maximumBytes: 20).reversed()))
    }

    public init(vmCode: Data) {
        wireBytes = Hashing.ripemd160(Hashing.sha256(vmCode))
    }

    public init(contractCodeHex: String, maximumBytes: Int = 16 * 1024 * 1024) throws {
        self.init(vmCode: try Hex.decode(contractCodeHex, maximumBytes: maximumBytes))
    }

    public init(base58: String) throws {
        let payload = try Base58Check.decode(base58)
        guard payload.count == 21 else {
            throw EncodingError.invalidLength(expected: 21, actual: payload.count)
        }
        guard payload.first == 23 else { throw EncodingError.invalidAddressVersion }
        try self.init(wireBytes: Data(payload.dropFirst()))
    }

    public var hex: String { Hex.encode(Data(wireBytes.reversed())) }
    public var base58: String { Base58Check.encode(Data([23]) + wireBytes) }
    public var description: String { base58 }

    private init(uncheckedBytes: Data) {
        wireBytes = uncheckedBytes
    }
}
