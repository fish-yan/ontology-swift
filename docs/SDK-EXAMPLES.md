# SDK 当前能力示例

以下使用已实现的网络和常用合约。ONT ID/管理已在阶段 6 实现。WebSocket 请求/传输、订阅与事件见 STAGE7.md；WebSocket 阶段已完整本机验收，凭证与 Layer2 仍按原计划推进。示例中的 endpoint、地址、signer 由应用传入，代码不会在初始化 SDK 时自动请求或广播。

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
