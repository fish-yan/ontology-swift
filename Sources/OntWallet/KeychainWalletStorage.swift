import Foundation
import LocalAuthentication
import Security

public struct KeychainWalletConfiguration: Sendable {
    public let service: String
    public let maximumSnapshotBytes: Int

    public init(service: String = "org.ont-sdk.wallet", maximumSnapshotBytes: Int = 64 * 1024) throws {
        guard !service.isEmpty, service.utf8.count <= 512, !service.utf8.contains(0), maximumSnapshotBytes > 0 else {
            throw WalletStorageError.invalidIdentifier
        }
        self.service = service
        self.maximumSnapshotBytes = maximumSnapshotBytes
    }
}

/// Generic Password, WhenUnlockedThisDeviceOnly, synchronizable=false. There is
/// no disk fallback. Platform errors (including smaller system limits) propagate.
public struct KeychainWalletStorage: WalletStorage {
    public let configuration: KeychainWalletConfiguration
    private let worker: WalletWorkQueue

    public init(configuration: KeychainWalletConfiguration, worker: WalletWorkQueue = WalletWorkQueue()) {
        self.configuration = configuration
        self.worker = worker
    }

    public func load(walletID: String) async throws -> Data? {
        try validateWalletID(walletID)
        let configuration = configuration
        return try await worker.run {
            var query = Self.query(walletID: walletID, service: configuration.service)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            query[kSecUseAuthenticationContext as String] = Self.authenticationContext()
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecItemNotFound { return nil }
            try Self.check(status)
            guard let data = result as? Data else { throw WalletStorageError.invalidSnapshot }
            try Self.checkSize(data, configuration: configuration)
            return data
        }
    }

    public func create(walletID: String, snapshot: Data) async throws {
        try validateWalletID(walletID)
        try Self.checkSize(snapshot, configuration: configuration)
        let configuration = configuration
        try await worker.run {
            var attributes = Self.query(walletID: walletID, service: configuration.service)
            attributes[kSecValueData as String] = snapshot
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            try Self.check(SecItemAdd(attributes as CFDictionary, nil))
        }
    }

    public func replace(walletID: String, snapshot: Data) async throws {
        try validateWalletID(walletID)
        try Self.checkSize(snapshot, configuration: configuration)
        let configuration = configuration
        try await worker.run {
            var query = Self.query(walletID: walletID, service: configuration.service)
            query[kSecUseAuthenticationContext as String] = Self.authenticationContext()
            let attributes: [String: Any] = [
                kSecValueData as String: snapshot,
                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            ]
            try Self.check(SecItemUpdate(query as CFDictionary, attributes as CFDictionary))
        }
    }

    public func remove(walletID: String) async throws {
        try validateWalletID(walletID)
        let service = configuration.service
        try await worker.run {
            var query = Self.query(walletID: walletID, service: service)
            query[kSecUseAuthenticationContext as String] = Self.authenticationContext()
            try Self.check(SecItemDelete(query as CFDictionary))
        }
    }

    private static func query(walletID: String, service: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: walletID,
            kSecAttrSynchronizable as String: false,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    private static func authenticationContext() -> LAContext {
        let context = LAContext()
        context.interactionNotAllowed = true
        return context
    }

    private static func checkSize(_ data: Data, configuration: KeychainWalletConfiguration) throws {
        guard data.count <= configuration.maximumSnapshotBytes else {
            throw WalletStorageError.snapshotTooLarge(maximum: configuration.maximumSnapshotBytes, actual: data.count)
        }
    }

    private static func check(_ status: OSStatus) throws {
        switch status {
        case errSecSuccess: return
        case errSecItemNotFound: throw WalletStorageError.notFound
        case errSecDuplicateItem: throw WalletStorageError.alreadyExists
        default: throw WalletStorageError.keychainStatus(status)
        }
    }
}
