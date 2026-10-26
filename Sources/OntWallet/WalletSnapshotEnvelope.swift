import Foundation
import OntCore

/// Storage envelope for the complete Go wallet JSON, retaining unknown fields
/// and numeric tokens. Wallet business validation is separate from this codec.
public struct WalletSnapshotEnvelope: Sendable, Equatable {
    public let walletID: String
    public let revision: UInt64
    public let wallet: JSONValue
    public let jsonValue: JSONValue

    public init(walletID: String, revision: UInt64 = 0, wallet: JSONValue) throws {
        try validateWalletID(walletID)
        guard wallet.objectValue != nil else { throw WalletStorageError.invalidSnapshot }
        self.walletID = walletID
        self.revision = revision
        self.wallet = wallet
        jsonValue = .object([
            "schemaVersion": .number(try JSONNumber("1")), "walletID": .string(walletID),
            "revision": .number(try JSONNumber(String(revision))), "wallet": wallet,
        ])
    }

    public init(serialized: Data, expectedWalletID: String? = nil) throws {
        let json = try JSONValue(json: serialized)
        guard let fields = json.objectValue, let version = fields["schemaVersion"],
            let id = fields["walletID"]?.stringValue, let revision = fields["revision"],
            let wallet = fields["wallet"], wallet.objectValue != nil
        else { throw WalletStorageError.invalidSnapshot }
        guard try version.integer(UInt64.self) == 1 else { throw WalletStorageError.unsupportedSnapshotVersion }
        try validateWalletID(id)
        guard expectedWalletID == nil || expectedWalletID == id else { throw WalletStorageError.walletIDMismatch }
        walletID = id
        self.revision = try revision.integer(UInt64.self)
        self.wallet = wallet
        jsonValue = json
    }

    public func replacingWallet(_ wallet: JSONValue) throws -> Self {
        guard revision < UInt64.max else { throw WalletStorageError.revisionOverflow }
        guard wallet.objectValue != nil else { throw WalletStorageError.invalidSnapshot }
        var fields = jsonValue.objectValue ?? [:]
        fields["wallet"] = wallet
        fields["revision"] = .number(try JSONNumber(String(revision + 1)))
        return try Self(serialized: JSONValue.object(fields).encoded(), expectedWalletID: walletID)
    }

    public func serialized() throws -> Data { try jsonValue.encoded() }
    public func exportedWalletJSON() throws -> Data { try wallet.encoded() }
}
