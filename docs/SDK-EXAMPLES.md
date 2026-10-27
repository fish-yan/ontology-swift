# SDK 当前能力示例

以下使用已实现的网络和常用合约。ONT ID/管理已在阶段 6 实现。WebSocket 请求/传输、订阅与事件见 STAGE7.md；WebSocket 阶段已完整本机验收，凭证与 Layer2 已有实现，下面的源码入口可实际编译；最终验收及实际 iOS16 运行暂缓项见 [FINAL-AUDIT.md](FINAL-AUDIT.md)。新接入请先阅读 [接入与使用指南](INTEGRATION.md)。示例中的 endpoint、地址、signer 由应用传入，代码不会在初始化 SDK 时自动请求或广播。

## 选择节点并构造预执行

```swift
import Foundation
import OntSDK

func inspectTransfer(
    endpoint: URL, owner: Address, recipient: Address
) async throws -> PreExecutionResult {
    let sdk = try OntologySDK(rpcEndpoint: endpoint)
    let draft = try sdk.ong.transferDraft(
        from: owner, to: recipient, amount: 1000,
        gasPrice: 500, gasLimit: 20_000)
    return try await sdk.preExecute(draft)
}
```

金额为基本单位；V2 用 `sdk.nativeToken(.ong, format: .v2)`，方法后缀切换为 V2，原生 version 字节仍为 0。业务需要十进制大整数时可 `import BigInt` 并构造 BigInt，不先经过 Double。OEP4 使用 `sdk.oep4(at: contractAddress)`。

节点查询统一在 sdk.node，例如 `try await sdk.node.currentBlockHeight()`、`try await sdk.node.transaction(hash)`。REST 使用 `OntologySDK(restEndpoint:)`；自定义配置、签名域、Ethereum chain ID 与加密扩展通过 `OntologySDK(node:)` 注入 NodeClient。没有隐含 RPC/REST 优先级或失败回退。

## 签名后显式广播

```swift
func sendReviewedDraft(
    _ draft: TransactionDraft,
    signer: any TransactionSigner,
    sdk: OntologySDK
) async throws -> Hash256 {
    let signed = try await draft.signAll(
        using: [signer], domain: sdk.node.signingDomain)
    do {
        return try await sdk.broadcast(signed)
    } catch let failure as BroadcastFailure {
        // failure.transactionHash 可用于节点状态核对。
        // 保留 underlyingError；这里不自动重试。
        throw failure
    }
}
```

TransactionSigner 不要求私钥导出；多账户传完整 signers 数组，第一位为 payer。需要独立 payer 时也可以显式调用 `sdk.ong.transfer(from:to:amount:gasPrice:gasLimit:payer:)`。`broadcastUnverified` 只用于明确选择提交未签/部分签名 document 的调用方，不把解析成功当作授权。

## 共享 Keychain 仓库

```swift
let configuration = try KeychainWalletConfiguration(
    service: "com.example.ontology.wallets")
let repository = WalletRepository(configuration: configuration)
let sdk = try OntologySDK(rpcEndpoint: endpoint, wallets: repository)

// 首次使用显式 create；已有 wallet ID 用 open。
let wallet = try await repository.open(walletID: "primary")

let restNode = try NodeClient(backend: RESTClient(endpoint: restEndpoint))
let anotherSDK = sdk.using(restNode)
// anotherSDK.wallets 和 sdk.wallets 仍指向同一个 repository actor。
```

同一 Keychain service 保持一个仓库 owner，由应用持有并注入；不要随 SDK 副本或网络切换创建竞争 owner。没有注入仓库时 sdk.wallets 为 nil，网络服务仍可独立使用。SDK 不自行创建钱包、不写 wallet.dat，不缓存钱包密码。

## 验证范围

SDKTests 仅 import OntSDK，验证上述组合的构造、预执行/广播路径、RPC/REST 选择、参数限制、签名域及共享钱包 actor。真实 Keychain 的阶段 3/4 证据单独记录；SDK 聚合测试使用可控存储，不冒充本轮新增真机/Keychain 运行结果。完整状态见 VALIDATION.md 和 STAGE5.md。


## WebSocket 聚合入口

```swift
func webSocketHeight(endpoint: URL) async throws -> UInt32 {
    let sdk = try OntologySDK(webSocketEndpoint: endpoint)
    guard let session = sdk.webSocketClient else { throw WebSocketError.notConnected }
    do {
        try await session.connect()
        let height = try await sdk.node.currentBlockHeight()
        await session.close()
        return height
    } catch {
        await session.close()
        throw error
    }
}
```

默认心跳/重连行为、独立生命周期和事件流见 STAGE7.md。关闭是终态，构造和查询不隐式广播。需要多个网络 backend 时保留不同 SDK/session 引用或使用不可变 `using(_:)`，避免共享可变默认客户端。


## 已编译源码入口

以下三个非发布 target 位于既有 Package 内，不新增第四个 Package，也不改变主包/扩展依赖方向。它们没有自动运行入口，编译不会打开钱包、请求节点或广播；调用这些示例函数时才执行相应显式操作。

| 源码 | 示例内容 | 编译 target |
| --- | --- | --- |
| `../Examples/OntExamples.swift` | Go 兼容加密钱包导出、整数金额 V2 草稿、opaque signer、显式广播、WebSocket 关闭、VC 签发/分项验证、提交草稿、Go HD 路径 | OntExamples |
| `../Packages/ont-crypto-extra/Examples/OntCryptoExtraExamples.swift` | OpenSSL context 注入、P224/SM2 signer、P256 公开 HD child、凭证扩展 context | OntCryptoExtraExamples |
| `../Packages/ont-layer2/Examples/OntLayer2Examples.swift` | Layer2 读取、独立根证明验证、签名域 1、显式广播 | OntLayer2Examples |
| `../Examples/OntologyWalletExample.swift` | 接入指南完整业务类型：P256账户、加密Keychain钱包、精确余额、冻结草稿与签名 | OntExamples |
| `../Examples/OntologyAppFlowExample.swift` | 创建/恢复、余额、预执行、用户确认后签名及广播、密码和导入导出 | OntExamples |
| `../Packages/ont-crypto-extra/Examples/IntegrationExtraExample.swift` | 完整SM2创建及共享OpenSSL context的钱包/SDK配置 | OntCryptoExtraExamples |
| `../Packages/ont-layer2/Examples/IntegrationLayer2Example.swift` | 从endpoint到存储键、证明验证和value读取的完整流程 | OntLayer2Examples |

```sh
bash Tools/verify-examples.sh
```

该命令实际构建三个 target 的 macOS 版本和 `arm64-apple-ios16.0-simulator` 版本，保存六份构建日志并检查自有代码无警告。后者使用当前 Xcode SDK，证明 iOS 16 部署目标编译，不是 iOS 16 运行、Swift 6.1 编译器或真机验证。

示例仍要求调用方决定 endpoint、钱包 ID、signer、合约地址、金额和可信根。凭证验签回执只认证 `authenticatedJSON` 的 Go 已知字段投影；状态查询不认证共识。示例返回加密钱包 JSON，调用方自行保存，不自动生成 wallet.dat。
