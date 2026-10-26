import Foundation
import OntCore

/// Canonical Go-compatible verification scripts. Parsing arbitrary VM programs
/// and constructing invocation scripts belong to the transaction layer.
public struct VerificationScript: Hashable, Sendable {
    public let bytes: Data

    public init(publicKey: PublicKey) {
        let key = publicKey.serialized
        bytes = Data([UInt8(key.count)]) + key + Data([0xac])
    }

    public init(publicKeys: [PublicKey], threshold: Int) throws {
        guard publicKeys.count > 1, publicKeys.count <= 16, threshold >= 1, threshold <= publicKeys.count else {
            throw CryptoError.invalidMultisignature
        }
        var script = Data([UInt8(0x50 + threshold)])
        for key in try PublicKey.sorted(publicKeys) {
            let serialized = key.serialized
            script.append(UInt8(serialized.count))
            script.append(serialized)
        }
        script.append(contentsOf: [UInt8(0x50 + publicKeys.count), 0xae])
        bytes = script
    }

    public var address: Address { Address(vmCode: bytes) }
}

extension Address {
    public init(publicKeys: [PublicKey], threshold: Int) throws {
        self = try VerificationScript(publicKeys: publicKeys, threshold: threshold).address
    }

    public init(bookkeepers: [PublicKey]) throws {
        if bookkeepers.count == 1 {
            self = try bookkeepers[0].address()
            return
        }
        try self.init(publicKeys: bookkeepers, threshold: bookkeepers.count - (bookkeepers.count - 1) / 3)
    }
}
