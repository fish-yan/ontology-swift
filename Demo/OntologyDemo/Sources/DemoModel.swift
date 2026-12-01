import Combine
import Foundation
import OntSDK

/// Only UI state is MainActor-isolated; crypto, storage and network use the service actor.
@MainActor
final class DemoModel: ObservableObject {
    @Published var endpointText: String {
        didSet {
            preferences.set(endpointText, forKey: "rpc")
            configurationChanged(clearQueries: true)
        }
    }
    @Published var ontIDText: String {
        didSet {
            preferences.set(ontIDText, forKey: "ontID")
            configurationChanged()
            ontIDStatus = nil
        }
    }
    @Published private(set) var ontIDStatus: DemoONTIDStatus?
    @Published var asset: DemoAsset = .ong { didSet { configurationChanged() } }
    @Published var recipientText = "" { didSet { configurationChanged() } }
    @Published var amountText = "" { didSet { configurationChanged() } }
    @Published var gasPriceText = "500" { didSet { configurationChanged() } }
    @Published var gasLimitText = "20000" { didSet { configurationChanged() } }
    @Published private(set) var wallet: DemoWalletInfo? {
        didSet {
            ontIDText = "did:ont:" + (wallet?.address.base58 ?? "")
        }
    }
    @Published private(set) var ontBalance: DemoBalance?
    @Published private(set) var ongBalance: DemoBalance?
    @Published private(set) var reviewed: DemoReviewedTransaction?
    @Published private(set) var signed: SignedTransaction?
    @Published private(set) var receipt: DemoBroadcastRecord?
    @Published private(set) var nodeDescription: String?
    @Published private(set) var simulation: String?
    @Published private(set) var busy: String?
    @Published private(set) var message: String?
    @Published private(set) var error: String?
    @Published private(set) var receiptQuery: String?

    private let service: DemoWalletService
    private let preferences: UserDefaults
    private var revision: UInt64 = 0
    private var attemptedHashes: Set<String> = []
    private var didRestoreAtLaunch = false

    init(service: DemoWalletService, preferences: UserDefaults, initialEndpoint: String? = nil) {
        self.service = service
        self.preferences = preferences
        ontIDText = preferences.string(forKey: "ontID") ?? ""
        endpointText = preferences.string(forKey: "rpc") ?? initialEndpoint ?? ""
        if let data = preferences.data(forKey: "broadcast"),
            let saved = try? JSONDecoder().decode(DemoBroadcastRecord.self, from: data)
        {
            receipt = saved
            attemptedHashes.insert(saved.hash)
        }
    }

    private func configurationChanged(clearQueries: Bool = false) {
        revision &+= 1
        reviewed = nil
        signed = nil
        simulation = nil
        if clearQueries {
            ontBalance = nil
            ongBalance = nil
            nodeDescription = nil
            ontIDStatus = nil
        }
        message = nil
        error = nil
    }

    private func run(_ title: String, _ operation: () async throws -> Void) async {
        guard busy == nil else { return }
        busy = title
        error = nil
        message = nil
        defer { busy = nil }
        do { try await operation() } catch { self.error = Self.describe(error) }
    }

    private static func describe(_ error: any Error) -> String {
        switch error {
        case CryptoError.invalidMnemonic: return "助记词无效，请检查英文单词、数量及校验和。"
        case CryptoError.decryptionFailed: return "密码不正确或加密数据损坏。"
        case WalletStorageError.notFound: return "未找到本 Demo 的钱包，请先创建账户并保存。"
        case WalletStorageError.alreadyExists: return "钱包已存在，请使用恢复功能；现有数据未覆盖。"
        case is CancellationError: return "操作已取消。"
        case let error as DemoFailure: return error.localizedDescription
        default: return String(String(describing: error).prefix(300))
        }
    }

    func restoreAtLaunch() async {
        guard !didRestoreAtLaunch else { return }
        didRestoreAtLaunch = true
        await run("读取 Keychain") {
            do {
                wallet = try await service.restore()
                message = "已从 Keychain 恢复钱包。"
            } catch WalletStorageError.notFound {}
        }
    }

    func generate() async {
        await run("生成 P256 账户") {
            let value = try await service.generate()
            configurationChanged(clearQueries: true)
            wallet = value
            message = "账户已生成，请设置密码并保存。"
        }
    }

    func importMnemonic(_ phrase: String) async {
        await run("导入助记词") {
            let value = try await service.importMnemonic(phrase)
            configurationChanged(clearQueries: true)
            wallet = value
            message = "已导入账户，请设置密码并保存至 Keychain。"
        }
    }

    func exportMnemonic(password: Data) async -> String? {
        var phrase: String?
        await run("解密助记词") {
            guard wallet?.isStored == true else { throw DemoFailure.unsavedAccount }
            phrase = try await service.exportMnemonic(password: password)
        }
        return phrase
    }

    func save(password: Data) async {
        await run("加密并保存钱包") {
            let value = try await service.save(password: password)
            configurationChanged(clearQueries: true)
            wallet = value
            message = "账户已加密保存到 Keychain。"
        }
    }

    func restore() async {
        await run("恢复钱包") {
            let value = try await service.restore()
            configurationChanged(clearQueries: true)
            wallet = value
            message = "已从 Keychain 恢复钱包。"
        }
    }

    func deleteWallet() async {
        await run("删除钱包") {
            // Do not discard the UI or public settings if Keychain deletion fails.
            try await service.deleteWallet()
            wallet = nil
            endpointText = ""
            ontIDText = ""
            preferences.removeObject(forKey: "ontID")
            asset = .ong
            recipientText = ""
            amountText = ""
            gasPriceText = "500"
            gasLimitText = "20000"
            preferences.removeObject(forKey: "rpc")
            preferences.removeObject(forKey: "broadcast")
            receipt = nil
            receiptQuery = nil
            attemptedHashes.removeAll()
            configurationChanged(clearQueries: true)
            message = "钱包、节点配置和交易记录已删除，可重新创建或导入账户。"
        }
    }

    func checkNode() async {
        await run("查询节点") {
            let endpoint = try DemoFailure.endpoint(endpointText)
            let current = revision
            let value = try await service.nodeDescription(endpoint: endpoint)
            guard current == revision else { throw DemoFailure.changedDraft }
            nodeDescription = value
            message = "节点查询成功。"
        }
    }

    func refreshBalances() async {
        await run("查询余额") {
            guard wallet?.isStored == true else { throw DemoFailure.unsavedAccount }
            let endpoint = try DemoFailure.endpoint(endpointText)
            let current = revision
            let values = try await service.balances(endpoint: endpoint)
            guard current == revision else { throw DemoFailure.changedDraft }
            ontBalance = values.ont
            ongBalance = values.ong
            message = "余额已更新。"
        }
    }

    func prepare() async -> DemoReviewedTransaction? {
        await run("构造交易") {
            reviewed = nil
            signed = nil
            simulation = nil
            guard let wallet else { throw DemoFailure.missingAccount }
            guard wallet.isStored else { throw DemoFailure.unsavedAccount }
            let endpoint = try DemoFailure.endpoint(endpointText)
            guard let amount = DemoFailure.unsignedInteger(amountText), amount > 0 else {
                throw DemoFailure.invalidAmount
            }
            guard let price = DemoFailure.unsignedInteger(gasPriceText),
                let limit = DemoFailure.unsignedInteger(gasLimitText), limit > 0
            else { throw DemoFailure.invalidGas }
            let input = DemoTransferInput(
                endpoint: endpoint, asset: asset,
                recipient: try Address(base58: recipientText.trimmingCharacters(in: .whitespacesAndNewlines)),
                amountInBaseUnits: String(amount), gasPrice: price, gasLimit: limit)
            let current = revision
            let value = try await service.prepare(input: input, owner: wallet.address)
            guard current == revision else { throw DemoFailure.changedDraft }
            reviewed = value
            signed = nil
            simulation = nil
            message = "草稿已固定，尚未签名或广播。"
        }
        return reviewed
    }

    func generateONTID() async {
        await run("生成 ONT ID") {
            ontIDText = try await service.generateONTID().rawValue
            message = "标识已在本地生成，尚未注册上链。"
        }
    }

    func queryONTID() async {
        await run("查询 ONT ID 注册状态") {
            ontIDStatus = nil
            let identity = try IdentityID(ontIDText)
            let endpoint = try DemoFailure.endpoint(endpointText)
            let current = revision
            let value = try await service.ontIDStatus(identity: identity, endpoint: endpoint)
            guard current == revision else { throw DemoFailure.changedDraft }
            ontIDStatus = value
        }
    }

    func prepareONTID() async -> DemoReviewedTransaction? {
        await run("构造 ONT ID 注册交易") {
            // Starting a failed preparation must not reopen an older draft.
            reviewed = nil
            signed = nil
            simulation = nil
            guard wallet?.isStored == true else { throw DemoFailure.unsavedAccount }
            guard ontIDStatus != .registered else { throw DemoFailure.identityAlreadyRegistered }
            let identity = try IdentityID(ontIDText)
            let endpoint = try DemoFailure.endpoint(endpointText)
            guard let price = DemoFailure.unsignedInteger(gasPriceText),
                let limit = DemoFailure.unsignedInteger(gasLimitText), limit > 0
            else { throw DemoFailure.invalidGas }
            let current = revision
            let value = try await service.prepareONTID(
                identity: identity, endpoint: endpoint, gasPrice: price, gasLimit: limit)
            guard current == revision else { throw DemoFailure.changedDraft }
            reviewed = value
            message = "注册草稿已固定，尚未签名或广播。"
        }
        return reviewed
    }

    func preExecute(_ review: DemoReviewedTransaction) async {
        await run("预执行") {
            guard reviewed == review else { throw DemoFailure.changedDraft }
            let current = revision
            let gas = try await service.preExecute(review)
            guard current == revision, reviewed == review else { throw DemoFailure.changedDraft }
            simulation = "预执行成功 · Gas \(gas)（不代表真实执行结果）"
        }
    }

    func sign(_ review: DemoReviewedTransaction, password: Data) async {
        await run("签名交易") {
            guard reviewed == review else { throw DemoFailure.changedDraft }
            let current = revision
            let value = try await service.sign(review, password: password)
            guard current == revision, reviewed == review, value.draft == review.draft else {
                throw DemoFailure.changedDraft
            }
            signed = value
            message = "签名已生成，尚未广播。"
        }
    }

    func canBroadcast(_ review: DemoReviewedTransaction) -> Bool {
        reviewed == review && signed?.draft == review.draft && busy == nil
            && !attemptedHashes.contains(review.draft.hash.hex)
    }

    private func persist(_ record: DemoBroadcastRecord) throws {
        // Record the hash before submission for follow-up queries and relaunch.
        preferences.set(try JSONEncoder().encode(record), forKey: "broadcast")
        receipt = record
        receiptQuery = nil
    }

    func broadcast(_ review: DemoReviewedTransaction) async {
        guard canBroadcast(review), let signed else { return }
        await run("广播交易") {
            if case .registerONTID = review.purpose { ontIDStatus = nil }
            attemptedHashes.insert(signed.hash.hex)
            var record = DemoBroadcastRecord(hash: signed.hash.hex, endpoint: review.endpoint, outcome: .pending)
            try persist(record)
            do {
                _ = try await service.broadcast(signed, endpoint: review.endpoint)
                record.outcome = .accepted
                try persist(record)
                message = record.message
            } catch {
                record.outcome = .uncertain
                try persist(record)
                self.error = "\(record.message) \(Self.describe(error))"
            }
        }
    }

    func queryReceipt() async {
        await run("按哈希查询") {
            guard let receipt else { return }
            // Use the original submission endpoint, even after settings change.
            receiptQuery = try await service.query(receipt)
        }
    }
    #if DEBUG && targetEnvironment(simulator)
        func cleanupUITest(namespace: String) async {
            await run("清理本轮测试") {
                try await service.removeUITestWallet(namespace: namespace)
                preferences.removeObject(forKey: "rpc")
                preferences.removeObject(forKey: "ontID")
                preferences.removeObject(forKey: "broadcast")
                wallet = nil
                receipt = nil
                configurationChanged(clearQueries: true)
                let directory = try FileManager.default.url(
                    for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                let data = try JSONSerialization.data(withJSONObject: ["namespace": namespace, "removed": true])
                try data.write(to: directory.appendingPathComponent("uitest-cleanup.json"), options: .atomic)
                message = "本轮测试钱包已清理。"
            }
        }
    #endif

}
