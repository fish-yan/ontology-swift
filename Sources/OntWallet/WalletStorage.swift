import Foundation

public enum WalletStorageError: Error, Equatable, Sendable {
    case invalidIdentifier
    case invalidSnapshot
    case unsupportedSnapshotVersion
    case walletIDMismatch
    case revisionOverflow
    case snapshotTooLarge(maximum: Int, actual: Int)
    case notFound
    case alreadyExists
    case keychainStatus(Int32)
}

/// Stores one complete serialized snapshot per stable wallet ID. Creation and
/// replacement are distinct to avoid an import silently overwriting a wallet.
/// Implementations must atomically replace a snapshot: throwing must preserve
/// the previous bytes. Once committed, return success even after cancellation.
public protocol WalletStorage: Sendable {
    func load(walletID: String) async throws -> Data?
    func create(walletID: String, snapshot: Data) async throws
    func replace(walletID: String, snapshot: Data) async throws
    func remove(walletID: String) async throws
}

func validateWalletID(_ walletID: String) throws {
    guard !walletID.isEmpty, walletID.utf8.count <= 256, !walletID.utf8.contains(0) else {
        throw WalletStorageError.invalidIdentifier
    }
}
