# ontology-swift 接入与使用指南

本文对应当前仓库的真实 API，覆盖三个 Package 的接入、账户创建、Keychain 钱包、交易签名及余额查询。示例源码随文提供，并放在既有示例 target 中编译；只编译不会创建钱包、请求节点或广播交易。

## 1. 环境与 Package 选择

最低部署目标为 **iOS16**，manifest 使用 Swift tools6.1、Swift6语言模式。当前验证工具链为 Xcode27.1 / Swift6.4；实际 iOS16 运行测试按用户决定暂缓，未执行，最低系统版本不变。详见 [最终验收](FINAL-AUDIT.md)。

| Package / 目录 | 应用选择的 Product / import | 何时需要 |
| --- | --- | --- |
| `ont-sdk` / 仓库根目录 | `OntSDK` | 常规账户、Keychain、交易、RPC/REST/WebSocket、合约、凭证；聚合导出六个基础模块 |
| `ont-crypto-extra` / `Packages/ont-crypto-extra` | `OntCryptoExtra`，配合 `OntSDK` | P224、SM2/SM3及系统库未覆盖的算法组合；额外链接 OpenSSL |
| `ont-layer2` / `Packages/ont-layer2` | `OntLayer2`，配合 `OntSDK` | Layer2 区块、查询、存储键和 IAVL 证明验证 |

主包不依赖两个扩展包。P256 使用 CryptoKit，secp256k1 使用 swift-secp256k1，普通账户、钱包和主链交易无需 OpenSSL。按模块接入时，主包也提供 `OntCore`、`OntCrypto`、`OntWallet`、`OntClient`、`OntContracts`、`OntCredentials` 六个独立 product。

### Xcode 接入

取得完整仓库，保留以下结构；下文 `ontology-swift` 指**包含根 Package.swift 的 SDK 目录**。如果外层目录还放着 Go 对照仓库，应选择内层 Swift 仓库。

```text
Workspace/
├── ontology-swift/
│   ├── Package.swift
│   ├── Sources/
│   └── Packages/
│       ├── ont-crypto-extra/Package.swift
│       └── ont-layer2/Package.swift
└── WalletApp/
    └── Package.swift
```

1. 使用 Xcode 的添加本地 Package 功能，选择 `ontology-swift/`，把 `OntSDK` product 加到应用 target。
2. 需要扩展算法时，再添加 `ontology-swift/Packages/ont-crypto-extra/`，选择 `OntCryptoExtra`。
3. 需要 Layer2 时，再添加 `ontology-swift/Packages/ont-layer2/`，选择 `OntLayer2`。
4. 应用最低部署版本保持 iOS16，采用 Swift6语言模式。依赖由 SwiftPM 解析，不需要另行手动链接 CryptoSwift、BigInt 或 OpenSSL。

**当前两个扩展 manifest 使用 `.package(name: "ont-sdk", path: "../..")`。** 不要单独复制扩展目录，也不能把同一 Git URL 的子目录当成另一条远程 Package URL。本地仓库当前未配置远程地址，也没有已记录的发布版本可供本指南引用；本指南不虚构 GitHub URL/版本标签；现阶段三个包使用完整本地目录接入。未来独立远程发布扩展时，需要相应调整其主包依赖。

### SwiftPM 接入

SwiftPM业务模块位于上面 `WalletApp/` 时，完整 manifest 如下；该Package提供业务library，实际iOS App仍由Xcode应用target承载。不需要的扩展同时删除 `dependencies` 中的 package 和 target 中对应的 product。

```swift
// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "WalletApp",
    platforms: [.iOS(.v16)],
    products: [.library(name: "WalletApp", targets: ["WalletApp"])],
    dependencies: [
        .package(name: "ont-sdk", path: "../ontology-swift"),
        .package(name: "ont-crypto-extra", path: "../ontology-swift/Packages/ont-crypto-extra"),
        .package(name: "ont-layer2", path: "../ontology-swift/Packages/ont-layer2"),
    ],
    targets: [
        .target(
            name: "WalletApp",
            dependencies: [
                .product(name: "OntSDK", package: "ont-sdk"),
                .product(name: "OntCryptoExtra", package: "ont-crypto-extra"),
                .product(name: "OntLayer2", package: "ont-layer2"),
            ]),
    ],
    swiftLanguageModes: [.v6]
)
```

通常只需 `import OntSDK`。启用可选能力时再分别 `import OntCryptoExtra`、`import OntLayer2`；添加 product 不等于自动导入模块，导入扩展也不会自动注册算法提供者。

## 2. 应用配置与完整业务示例

将下列两个源文件复制到应用业务模块。它们是**示例自定义类型**，不属于 `OntSDK` 的公开产品；不要通过 `import OntExamples` 使用它们。

应用启动时创建一个 `OntologyWalletExample` 并复用，传入应用配置中的 RPC endpoint 和稳定的 Keychain service，例如 `com.example.wallet.ontology`。RPC 地址必须是该网络实际可用的 JSON-RPC endpoint；主网、测试网及 Layer2 应分别配置，SDK 不会自动选网络。示例不硬编码未经验证的公网节点或真实收款地址。

App target 使用正常的开发团队、有效签名和匹配的 provisioning profile。普通钱包使用应用默认 Keychain 访问组，无需为了本例开启 Keychain Sharing；不要把 `Tools/DeviceSmoke/Simulator.entitlements` 当作真机配置。跨App共享不属于当前默认钱包配置。

节点使用应用选择的 HTTPS endpoint；若连接局域网HTTP测试节点，本地网络权限、`NSLocalNetworkUsageDescription` 与必要的 ATS 配置由App负责。SDK不修改应用的Info.plist，也不把测试宿主的宽松网络配置自动带入产品。

同一个 Keychain service 由一个 `WalletRepository` owner 管理。`walletID` 应使用稳定 ID，例如应用记录的 `primary`，不要每次启动重新生成，也不要在 SwiftUI body / cell 复用过程中反复构造仓库。仓库只读打开并不验证密码，签名或解密时才验证。

### 源文件一：账户、钱包、余额与交易

[OntologyWalletExample.swift](../Examples/OntologyWalletExample.swift)

```swift
import Foundation
import OntSDK

/// Copy this example into the application; it is not part of the OntSDK product.
public struct OntologyWalletExample: Sendable {
    public let sdk: OntologySDK
    public let repository: WalletRepository
    private let worker = WalletWorkQueue()

    public init(rpcEndpoint: URL, keychainService: String) throws {
        let configuration = try KeychainWalletConfiguration(service: keychainService)
        repository = WalletRepository(configuration: configuration)
        sdk = try OntologySDK(
            rpcEndpoint: rpcEndpoint, limits: HTTPClientLimits(timeout: 30), wallets: repository)
    }

    public func createAccount() async throws -> Account {
        try await worker.compute { try Account.generate() }
    }

    public func createWallet(walletID: String, password: Data, account: Account? = nil) async throws -> Wallet {
        // Prepare the entire encrypted document before the first Keychain write.
        let document = try await worker.compute {
            let document = try WalletDocument(name: "Ontology Wallet")
            let encrypted: AccountData
            if let account {
                encrypted = try AccountData(
                    protecting: account, password: password, label: "Primary", parameters: document.scryptParameters)
            } else {
                encrypted = try AccountData.generate(
                    password: password, parameters: document.scryptParameters
                ).updating(label: "Primary")
            }
            return try document.adding(encrypted)
        }
        return try await repository.create(walletID: walletID, document: document)
    }

    public func openWallet(walletID: String) async throws -> Wallet {
        try await repository.open(walletID: walletID)
    }

    public func balances(for owner: Address, format: NativeTransferFormat = .v1) async throws
        -> (ont: NativeBalanceExample, ong: NativeBalanceExample)
    {
        async let ont = balance(of: owner, asset: .ont, format: format)
        async let ong = balance(of: owner, asset: .ong, format: format)
        return try await (ont, ong)
    }

    private func balance(of owner: Address, asset: NativeAsset, format: NativeTransferFormat) async throws
        -> NativeBalanceExample
    {
        let contract = sdk.nativeToken(asset, format: format)
        async let amount = contract.balance(of: owner)
        async let decimals = contract.decimals()
        let (value, scale) = try await (amount, decimals)
        guard value >= 0 else { throw NativeTokenError.invalidAmount }
        return NativeBalanceExample(asset: asset, baseUnits: String(value), decimals: scale)
    }

    public func transferDraft(
        asset: NativeAsset, owner: Address, recipient: Address, amountInBaseUnits: String,
        gasPrice: UInt64, gasLimit: UInt64, payer: Address? = nil,
        format: NativeTransferFormat = .v1, nonce: UInt32? = nil
    ) throws -> TransactionDraft {
        let amount = try JSONNumber(amountInBaseUnits).integer()
        guard amount > 0 else { throw NativeTokenError.invalidAmount }
        let draft = try sdk.nativeToken(asset, format: format).transferDraft(
            from: owner, to: recipient, amount: amount,
            gasPrice: gasPrice, gasLimit: gasLimit, nonce: nonce)
        let effectivePayer: Address
        if let payer, payer != .zero {
            effectivePayer = payer
        } else {
            effectivePayer = owner
        }
        // Deduplicates owner==payer; a third-party payer declares owner as extra.
        return try draft.settingSignerAddresses([effectivePayer, owner])
    }

    /// Single-account signing. A different payer also needs its own signature.
    public func signReviewedDraft(
        _ draft: TransactionDraft, walletID: String, signerAddress: Address, password: Data
    ) async throws -> SignedTransaction {
        let wallet = try await repository.open(walletID: walletID)
        let account = try await wallet.account(address: signerAddress, password: password)
        let partial = try PartiallySignedTransaction(draft: draft, domain: sdk.node.signingDomain)
        let signed = try await partial.addingSignature(using: account)
        return try signed.finalized()
    }

    /// This is the only method in this example that broadcasts a transaction.
    public func broadcastConfirmed(_ transaction: SignedTransaction) async throws -> Hash256 {
        try await sdk.broadcast(transaction)
    }
}

public struct NativeBalanceExample: Sendable {
    public let asset: NativeAsset
    public let baseUnits: String
    public let decimals: UInt8

    /// Formats the exact integer without passing through Double or Decimal.
    public var displayAmount: String {
        let scale = Int(decimals)
        guard scale > 0 else { return baseUnits }
        let digits = String(repeating: "0", count: max(0, scale + 1 - baseUnits.count)) + baseUnits
        let split = digits.index(digits.endIndex, offsetBy: -scale)
        let whole = String(digits[..<split])
        var fraction = String(digits[split...])
        while fraction.last == "0" { fraction.removeLast() }
        return fraction.isEmpty ? whole : whole + "." + fraction
    }
}
```

### 源文件二：首次创建、恢复、查询、确认和备份

[OntologyAppFlowExample.swift](../Examples/OntologyAppFlowExample.swift)

```swift
import Foundation
import OntSDK

public enum OntologyAppFlowExample {
    public static func createAndStoreAccount(
        example: OntologyWalletExample, walletID: String, password: Data
    ) async throws -> Address {
        let account = try await example.createAccount()
        _ = try await example.createWallet(walletID: walletID, password: password, account: account)
        return account.address
    }

    public static func createPrimaryWallet(
        example: OntologyWalletExample, walletID: String, password: Data
    ) async throws -> Address {
        let wallet = try await example.createWallet(walletID: walletID, password: password)
        let snapshot = try await wallet.snapshot()
        guard let account = snapshot.defaultAccount else { throw WalletError.accountNotFound }
        return account.address
    }

    public static func restoredAddress(example: OntologyWalletExample, walletID: String) async throws -> Address {
        let wallet = try await example.openWallet(walletID: walletID)
        let snapshot = try await wallet.snapshot()
        guard let account = snapshot.defaultAccount else { throw WalletError.accountNotFound }
        return account.address
    }

    public static func balanceLabels(example: OntologyWalletExample, walletID: String) async throws -> [String] {
        let owner = try await restoredAddress(example: example, walletID: walletID)
        let (ont, ong) = try await example.balances(for: owner)
        return ["ONT: " + ont.displayAmount, "ONG: " + ong.displayAmount]
    }

    /// Prepare this value for UI review before requesting the wallet password.
    public static func prepareONGTransfer(
        example: OntologyWalletExample, walletID: String, recipientBase58: String,
        amountInBaseUnits: String, gasPrice: UInt64, gasLimit: UInt64
    ) async throws -> TransactionDraft {
        let owner = try await restoredAddress(example: example, walletID: walletID)
        let recipient = try Address(base58: recipientBase58)
        return try example.transferDraft(
            asset: .ong, owner: owner, recipient: recipient, amountInBaseUnits: amountInBaseUnits,
            gasPrice: gasPrice, gasLimit: gasLimit)
    }

    public static func preExecuteForReview(
        example: OntologyWalletExample, draft: TransactionDraft
    ) async throws -> PreExecutionResult {
        let result = try await example.sdk.preExecute(draft)
        guard result.state == 1 else { throw NativeTokenError.executionFailed(state: result.state) }
        return result
    }

    /// Call only after the user approves the exact draft shown by the UI.
    public static func signAfterConfirmation(
        example: OntologyWalletExample, walletID: String, reviewedDraft: TransactionDraft, password: Data
    ) async throws -> SignedTransaction {
        try await example.signReviewedDraft(
            reviewedDraft, walletID: walletID, signerAddress: reviewedDraft.payer, password: password)
    }

    public static func broadcastAfterConfirmation(
        example: OntologyWalletExample, signed: SignedTransaction
    ) async throws -> Hash256 {
        do {
            return try await example.broadcastConfirmed(signed)
        } catch let failure as BroadcastFailure {
            // Save the hash in application transaction history. Never resubmit automatically.
            print("Broadcast outcome uncertain; query hash:", failure.transactionHash.hex)
            throw failure
        }
    }

    public static func exportEncryptedWallet(
        example: OntologyWalletExample, walletID: String
    ) async throws -> Data {
        let wallet = try await example.openWallet(walletID: walletID)
        return try await wallet.exportJSON()
    }

    public static func changePassword(
        example: OntologyWalletExample, walletID: String, address: Address,
        oldPassword: Data, newPassword: Data
    ) async throws {
        let wallet = try await example.openWallet(walletID: walletID)
        try await wallet.changeAccountPassword(
            address: address, oldPassword: oldPassword, newPassword: newPassword)
    }

    public static func importEncryptedWallet(
        example: OntologyWalletExample, walletID: String, json: Data, passwords: WalletImportPasswords
    ) async throws -> Wallet {
        try await example.repository.importWallet(walletID: walletID, json: json, passwords: passwords)
    }
}
```

### 按应用生命周期调用

| 时机 | 调用 | 结果 / 注意事项 |
| --- | --- | --- |
| 首次创建账户并保存 | `OntologyAppFlowExample.createAndStoreAccount(example:walletID:password:)` | P256账户生成后，将同一个账户加密写入Keychain，返回地址 |
| 首次直接创建钱包 | `OntologyAppFlowExample.createPrimaryWallet(example:walletID:password:)` | 另一种创建入口，内部生成账户；两种首次创建方式二选一 |
| 后续启动 | `OntologyAppFlowExample.restoredAddress(example:walletID:)` | 打开已有钱包，只读取默认账户公开地址，不创建新钱包 |
| 查询余额 | `OntologyAppFlowExample.balanceLabels(example:walletID:)` | 读取 ONT/ONG 余额及各自精度，返回展示文本；不需要钱包密码 |
| 准备 ONG 转账 | `OntologyAppFlowExample.prepareONGTransfer(...)` | 返回已固定付款人、签名者及金额的草稿，尚未签名或广播 |
| 可选预执行 | `OntologyAppFlowExample.preExecuteForReview(example:draft:)` | 发起节点模拟请求，检查 `state == 1`，并返回 gas/result；不广播 |
| 用户确认后签名 | `OntologyAppFlowExample.signAfterConfirmation(...)` | 接收**刚才展示的同一份 draft**和临时密码，返回 SignedTransaction |
| 用户确认发送后 | `OntologyAppFlowExample.broadcastAfterConfirmation(example:signed:)` | 唯一实际广播步骤，返回交易哈希 |

`password` 为应用密码输入转换的 `Data(passwordText.utf8)`，不要使用源码固定口令。`createAccount()` 仅创建内存账户；单独调用不会存储，需将返回账户传入 `createWallet(..., account:)`。`createWallet` 会先在受控工作队列准备完整加密文档，再一次写入 Keychain；不会先保存空钱包再尝试生成账户。

新账户不会自动获得目标网络资产；发起真实转账前需准备足够的转账资产及手续费所需 ONG。本例不执行充值、领水或自动广播。

已有 walletID 调用 create 会抛 `WalletStorageError.alreadyExists`；首次不存在的 ID 调用 open 会抛 `.notFound`。只有业务确定是首次使用时才创建，不要用“捕获所有打开错误后重建钱包”处理 Keychain 锁定或数据错误。

这些入口为 `async throws`，由应用任务调用并处理错误。SDK 和业务辅助类型使用 Sendable/actor，不整体标记 MainActor；UI 状态更新由 UI 层隔离。示例 target 使用非默认 MainActor 隔离；如果应用启用了默认 MainActor，建议把这些辅助类型放在独立的非 MainActor 业务模块，UI 视图模型再单独使用 MainActor。

## 3. 金额、余额与交易签名规则

### 金额及余额

- 金额参数是**当前资产、当前 V1/V2 合约方法的最小单位整数文本**，例如 `"1000"` 表示1000个基本单位，不是1000枚代币。不要先转 Double，也不要把显示金额直接当基本单位。
- 默认 `.v1`，V1金额受 UInt64 范围限制；`.v2` 使用大整数及 `transferV2` / `balanceOfV2` / `decimalsV2` 等方法，合约 version 字节默认仍为0。应用应明确选择节点支持的格式，并保持余额和转账格式一致。
- 示例通过对应 format 的 `decimals()` 查询精度，使用整数文本格式化显示；没有把 ONT、ONG、V1、V2 的精度混用或写死。`displayAmount` 不做浮点舍入。
- `balances(for:)` 可对任意公开地址查询，不依赖 Keychain 或密码；`balanceLabels` 只是先从本地钱包取得地址。多个并发查询不保证来自同一个区块快照。
- 业务把用户输入的小数金额转换为基本单位后，再传 `amountInBaseUnits`。本例拒绝零和负转账金额；该限制属于示例业务校验。

### 付款人与 ExtraSigners

示例 `transferDraft` 在签名前固定付款人：省略 payer 或传 `.zero` 时用 owner；payer等于owner时不附加 ExtraSigners；只有第三方payer时才把owner列入ExtraSigners。

示例使用默认 `.declared` 签名策略；目标网络是否支持 ExtraSigners 需由应用确认。单账户流程针对 owner 自付手续费。第三方 payer 场景需双方签名：先对固定草稿创建 `PartiallySignedTransaction`，分别调用 `addingSignature(using:)`，收齐后 `finalized()`。只提供owner或payer之一会报缺失签名，不会悄悄修改付款人。多签地址还需传入 `VerificationProgram(publicKeys:threshold:)` 作为签名组，不等于多个单签账户。

`TransactionDraft.signAll(using:)` 会按输入 signer 顺序重新设置 payer / ExtraSigners，首位为payer。需要保持用户审阅后的原始草稿时，使用本例的 `PartiallySignedTransaction` 路径；金额、收款人、payer、gas或签名者改变后，需要重新审阅和签名。主链使用 `.ontology`；Layer2使用 `.layer2`，不能混用签名域。

### 预执行、广播与后续查询

`gasPrice` / `gasLimit` 由应用依据当前网络策略和预执行结果决定，示例没有假定固定值始终有效。需要调整gas时生成新草稿并重新审阅。预执行成功不保证真实执行成功或已经上链。

广播不自动重试。`BroadcastFailure.transactionHash` 保留本地哈希；超时、取消或响应异常时，交易可能已到节点，应先按该哈希核对 `sdk.node.transaction(hash)`、`sdk.node.events(transaction: hash)` 或 mempool 状态。查询暂时失败/未找到也不能直接推断没有提交。广播返回哈希不等于执行成功，应继续查看事件 state 和业务需要的确认状态；`waitForBlocks` 只是等新增区块，不证明指定交易已包含或成功执行。

## 4. Keychain、密码与导入导出

存储为 Generic Password，使用 service + walletID 标识版本化完整钱包快照；默认 `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`，关闭iCloud同步，不自动回退磁盘。默认快照大小上限64KiB；这属于SDK边界，不是系统保证，平台错误也会直接抛出。应在设备解锁时访问，普通无签名命令行进程不能替代正确签名App的Keychain环境。

钱包 actor 不缓存密码或解密账户。本例签名时从 Keychain 读取并临时解密，返回签名交易；应用也不应把 `Account` 或 `KeySigner` 长期放入页面状态。当前存储方案没有自动启用 Face ID、Secure Enclave 私钥或Keychain共享访问组；这些不是调用普通钱包API后自动获得的能力。

`exportEncryptedWallet` 返回 **Go兼容加密JSON的Data**，不写 wallet.dat；由应用提供导出、分享或备份界面。它不是明文私钥，也不是内部 Keychain 快照。导入使用新的未占用 walletID，并通过 `WalletImportPasswords(accounts: [address: password], controllers: ...)` 提供每个加密账户/控制者的密码，再调用 `importEncryptedWallet`，验证成功后才写入。本例导入函数强制传密码表；底层 `importWallet` 若省略 passwords，只验证结构和元数据，不能证明能解密。

`changePassword` 替换对应账户的加密记录，成功落盘后更新内存；钱包可含多账户、多控制者，修改一个账户密码不会自动修改其余条目。稳定 service / ID 不代替备份；ThisDeviceOnly并非跨设备同步或迁移保证，SDK也不承诺 Swift 内存副本绝对清零。

## 5. 可选扩展：OntCryptoExtra

添加扩展 Package 和 product 后，显式创建带 `OpenSSLProvider` 的 `CryptoContext`。默认系统提供者仍优先处理原生能力，无需改写P256实现。以下完整源码同时展示创建SM2账户和把同一个context注入节点及钱包仓库。

[IntegrationExtraExample.swift](../Packages/ont-crypto-extra/Examples/IntegrationExtraExample.swift)

```swift
import Foundation
import OntCryptoExtra
import OntSDK

public enum IntegrationExtraExample {
    public static func createSM2Account() async throws -> Account {
        try await WalletWorkQueue().compute {
            let context = CryptoContext(additionalProviders: [OpenSSLProvider()])
            return try Account.generate(scheme: .sm3SM2, context: context)
        }
    }

    public static func makeSDK(endpoint: URL, keychainService: String) throws -> OntologySDK {
        let context = CryptoContext(additionalProviders: [OpenSSLProvider()])
        let configuration = try KeychainWalletConfiguration(service: keychainService)
        let repository = WalletRepository(configuration: configuration, context: context)
        return try OntologySDK(rpcEndpoint: endpoint, wallets: repository, context: context)
    }
}
```

`createSM2Account()` 返回内存账户，尚未保存或广播。使用扩展算法导入/解密钱包时，也要给 WalletRepository 注入该context；只在某一次签名中加入provider不足以覆盖后续读取。

## 6. 可选扩展：OntLayer2

连接实际 Layer2 endpoint 后使用 `Layer2SDK(backend:)`，其节点签名域固定为`.layer2`，查询接口通过`layer2`访问，主包合约/钱包聚合通过`sdk`访问。

[IntegrationLayer2Example.swift](../Packages/ont-layer2/Examples/IntegrationLayer2Example.swift)

```swift
import Foundation
import OntLayer2
import OntSDK

public enum IntegrationLayer2Example {
    public static func verifiedValue(
        endpoint: URL, contract: Address?, key: Data, trustedStateRoot: Data
    ) async throws -> Data {
        let backend = try RPCClient(endpoint: endpoint)
        let sdk = try Layer2SDK(backend: backend)
        let storageKey = try Layer2StorageKey.encode(contract: contract, key: key)
        let response = try await sdk.layer2.storeProof(key: storageKey)
        try response.verify(key: storageKey, trustedStateRoot: trustedStateRoot)
        return try response.value()
    }
}
```

`trustedStateRoot` 必须由调用方从独立可信来源提供；不能把同一个未认证查询返回的root直接当信任根。此例先正确编码存储键，再验证证明，最后读取value。该包只提供证明验证和相关模型/查询，不内嵌IAVL数据库或运行完整节点。

## 7. 验证与更多文档

已提供可直接打开的 [iOS Demo App](../Demo/OntologyDemo/OntologyDemo.xcodeproj) 与 [运行说明](../Demo/OntologyDemo/README.md)。它把本文账户、Keychain、余额和交易流程做成可操作的 SwiftUI 界面，并提供英文 BIP39 助记词导入与密码验证后导出，签名与显式广播分别触发，包含 ONT ID 生成、状态查询与公钥注册流程，并支持确认后删除 Demo 钱包及节点配置、交易记录，最低部署 iOS16。

```sh
bash Tools/verify-examples.sh
```

在SDK根目录运行。该脚本编译三个既有示例target的macOS和`arm64-apple-ios16.0-simulator`版本，检查六次构建与自有Swift源码警告，并校验格式；不会执行示例函数。设备target编译通过、模拟器部署目标iOS16编译通过和真实iOS16运行通过是三种不同证据。

本指南新增示例的编译结果不代表又执行了公网余额查询、真实Keychain或资产转账。既有最终验收基于当前Xcode完整阶段0–9门禁、180项宿主测试，以及已有真机Keychain/三种原生签名/受控网络和Go反验；实际iOS16运行仍是明确暂缓项。依赖解析需要已锁定版本可用；完整Go互通测试另需锁定的Go对照源码，普通App接入不需要安装Go。

- [其他能力与已编译示例](SDK-EXAMPLES.md)
- [源码分发与依赖材料](DISTRIBUTION.md)、[依赖清单](DEPENDENCIES.md)
- [Go兼容及有意差异](COMPATIBILITY.md)
- [最终审计与暂缓项](FINAL-AUDIT.md)
