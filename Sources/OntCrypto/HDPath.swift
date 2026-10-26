import Foundation

public struct HDPath: Hashable, Sendable, CustomStringConvertible {
    public static let bip44Purpose: UInt32 = 0x8000_002c
    public let indices: [UInt32]

    public init(indices: [UInt32]) throws {
        guard indices.count <= 255 else { throw CryptoError.derivationDepthExceeded }
        self.indices = indices
    }

    public init(_ string: String) throws {
        guard string.utf8.count <= 4096 else { throw CryptoError.invalidDerivationPath }
        let components = string.split(separator: "/", omittingEmptySubsequences: false)
        guard components.first == "m" else { throw CryptoError.invalidDerivationPath }
        var indices: [UInt32] = []
        for component in components.dropFirst() {
            let hardened = component.last == "'"
            let number = hardened ? component.dropLast() : component[...]
            guard !number.isEmpty, number.utf8.allSatisfy({ (48...57).contains($0) }),
                number == "0" || number.first != "0", let index = UInt32(number), index < 0x8000_0000
            else { throw CryptoError.invalidDerivationPath }
            indices.append(index | (hardened ? 0x8000_0000 : 0))
        }
        try self.init(indices: indices)
    }

    public static func ontology(index: UInt32) -> Self {
        Self(unchecked: [bip44Purpose, 0x8000_0400, 0x8000_0000, 0, index])
    }

    /// Raw Go BIP44 child indices: callers explicitly supply hardened bits.
    public static func bip44(coin: UInt32, account: UInt32, chain: UInt32, address: UInt32) -> Self {
        Self(unchecked: [bip44Purpose, coin, account, chain, address])
    }

    public var description: String {
        "m" + indices.map { "/\($0 & 0x7fff_ffff)\($0 >= 0x8000_0000 ? "'" : "")" }.joined()
    }

    private init(unchecked indices: [UInt32]) { self.indices = indices }
}
