import Foundation
import OntSDK
import Security
import SwiftUI

private enum SmokeError: Error { case assertion(String) }
private func require(_ condition: Bool, _ label: String) throws {
    if !condition { throw SmokeError.assertion(label) }
}

private struct SignatureRecord: Codable, Sendable {
    let keyID: String
    let scheme: String
    let publicKeyHex: String
    let signatureHex: String
    let messageHex: String
}
private struct SmokeReport: Encodable, Sendable {
    let schemaVersion = 1
    let runID: String
    let phase: String
    let passed: Bool
    let operatingSystem: String
    let walletRevision: UInt64
    let keychainCleared: Bool
    let walletJSON: String?
    let signatures: [SignatureRecord]
    let networkVersion: String?
    let keychainAttributes: [String: String]
    let error: String?
}

private enum Smoke {
    static func run(phase: String, runID: String, endpoint: String?) async throws -> SmokeReport {
        try require(runID.count == 32 && runID.allSatisfy { "0123456789abcdef".contains($0) }, "run ID")
        let service = "org.ontsdk.device-smoke." + runID
        let configuration = try KeychainWalletConfiguration(service: service, maximumSnapshotBytes: 4096)
        let storage = KeychainWalletStorage(configuration: configuration)
        let repository = WalletRepository(configuration: configuration)
        let walletID = "public-scalar-one"
        let expected = try Account(privateKeyBytes: Data(repeating: 0, count: 31) + Data([1]))
        if phase == "create" {
            try require(try await storage.load(walletID: walletID) == nil, "fresh keychain service")
            let parameters = try ScryptParameters(n: 16, r: 8, p: 1)
            let encrypted = try AccountData(protecting: expected, password: Data([1]), parameters: parameters)
            let wallet = try await repository.create(
                walletID: walletID, document: WalletDocument(parameters: parameters).adding(encrypted))
            let original = try await wallet.exportJSON()
            do {
                try await wallet.changeAccountPassword(
                    address: expected.address, oldPassword: Data([3]), newPassword: Data([2]))
                throw SmokeError.assertion("wrong password accepted")
            } catch CryptoError.decryptionFailed {}
            try require(try await wallet.exportJSON() == original, "wrong password preserves snapshot")
            do {
                try await wallet.update(name: String(repeating: "x", count: 6000))
                throw SmokeError.assertion("oversize write accepted")
            } catch WalletStorageError.snapshotTooLarge {}
            try require(try await wallet.exportJSON() == original, "oversize write preserves snapshot")
            try await wallet.changeAccountPassword(
                address: expected.address, oldPassword: Data([1]), newPassword: Data([2]))
            try await wallet.update(name: "physical-device-committed", extra: runID)
            return SmokeReport(
                runID: runID, phase: phase, passed: true,
                operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
                walletRevision: try await wallet.revision(), keychainCleared: false,
                walletJSON: String(decoding: try await wallet.exportJSON(), as: UTF8.self), signatures: [],
                networkVersion: nil, keychainAttributes: [:], error: nil)
        }
        try require(phase == "verify", "known phase")
        let wallet = try await repository.open(walletID: walletID)
        do {
            try require(try await wallet.revision() == 2, "revision survives process restart")
            try require(
                try await wallet.snapshot().name == "physical-device-committed", "metadata survives process restart")
            let recovered = try await wallet.account(address: expected.address, password: Data([2]))
            try require(recovered.publicKey == expected.publicKey, "private key survives process restart")
            let attributes = try await WalletWorkQueue().compute {
                let query: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: service, kSecAttrAccount as String: walletID,
                    kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitOne,
                ]
                var result: CFTypeRef?
                let status = SecItemCopyMatching(query as CFDictionary, &result)
                guard status == errSecSuccess, let fields = result as? [String: Any] else {
                    throw SmokeError.assertion("keychain attribute query")
                }
                let accessibility = fields[kSecAttrAccessible as String] as? String ?? ""
                let synchronized = (fields[kSecAttrSynchronizable as String] as? Bool) ?? false
                try require(accessibility == (kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String), "accessibility")
                try require(!synchronized, "no iCloud synchronization")
                return ["accessibility": accessibility, "synchronizable": String(synchronized)]
            }
            let message = Data(("Ontology Swift physical-device Go interop:" + runID).utf8)
            var signatures: [SignatureRecord] = []
            for descriptor: KeyDescriptor in [.p256, .secp256k1, .ed25519] {
                let raw =
                    descriptor == .ed25519 ? Data((0..<32).map(UInt8.init)) : Data(repeating: 0, count: 31) + Data([1])
                let account = try Account(privateKey: PrivateKey(rawRepresentation: raw, descriptor: descriptor))
                let signature = try await account.sign(.message(message))
                try require(try account.publicKey.verify(signature, for: .message(message)), "local signature")
                signatures.append(
                    SignatureRecord(
                        keyID: descriptor == .p256 ? "P256" : descriptor == .secp256k1 ? "secp256k1" : "Ed25519",
                        scheme: account.scheme.goName,
                        publicKeyHex: Hex.encode(account.publicKey.serialized),
                        signatureHex: Hex.encode(signature.serialized),
                        messageHex: Hex.encode(message)))
            }
            guard let endpoint, let url = URL(string: endpoint), url.path == "/" + runID else {
                throw SmokeError.assertion("test endpoint missing")
            }
            let client = try NodeClient(backend: RPCClient(endpoint: url))
            let version = try await client.version()
            try require(version == "ont-sdk-physical-smoke-v1", "controlled network response")
            let exported = try await wallet.exportJSON()
            let revision = try await wallet.revision()
            try await repository.remove(walletID: walletID)
            try require(try await storage.load(walletID: walletID) == nil, "test wallet removed")
            return SmokeReport(
                runID: runID, phase: phase, passed: true,
                operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
                walletRevision: revision, keychainCleared: true, walletJSON: String(decoding: exported, as: UTF8.self),
                signatures: signatures, networkVersion: version,
                keychainAttributes: attributes, error: nil)
        } catch {
            try? await repository.remove(walletID: walletID)
            throw error
        }
    }
}

@main
private struct DeviceSmokeApp: App {
    @State private var status = "SDK device smoke running"
    var body: some Scene {
        WindowGroup {
            Text(status).padding(16).task {
                let env = ProcessInfo.processInfo.environment
                let phase = env["ONT_SMOKE_PHASE"] ?? "unknown"
                let runID = env["ONT_SMOKE_RUN_ID"] ?? ""
                let report: SmokeReport
                do {
                    report = try await Smoke.run(phase: phase, runID: runID, endpoint: env["ONT_SMOKE_ENDPOINT"])
                } catch {
                    report = SmokeReport(
                        runID: runID, phase: phase, passed: false,
                        operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString, walletRevision: 0,
                        keychainCleared: false, walletJSON: nil,
                        signatures: [], networkVersion: nil, keychainAttributes: [:], error: String(describing: error))
                }
                do {
                    let data = try JSONEncoder().encode(report)
                    let directory = try FileManager.default.url(
                        for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                    try data.write(to: directory.appendingPathComponent(phase + ".json"), options: .atomic)
                    print("ONT_DEVICE_SMOKE " + String(decoding: data, as: UTF8.self))
                    status =
                        report.passed
                        ? "SDK device smoke \(phase) passed" : "SDK device smoke failed: \(report.error ?? "unknown")"
                } catch { status = "Cannot save smoke report: \(error)" }
            }
        }
    }
}
