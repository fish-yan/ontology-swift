# ont-sdk

Ontology Go SDK 向 Swift 迁移工程。Swift 6.1+ / iOS 16+，Swift 6 语言模式。

已实现核心编解码、加密、Keychain 钱包、交易/脚本、RPC/REST/WebSocket、ONT/ONG V1/V2、OEP4、ONT ID/原生扩展、JSON/JWT 凭证和 Layer2 区块/查询/证明验证。固定 Go 提交的 770 项声明均有实现映射；255 个公开/嵌入字段及 26 个外部字段已逐项审核。

已按用户确认的范围完成最终验收：当前 Xcode 完整阶段 0–9 门禁、180 项 iOS 宿主测试及已有真机原生冒烟通过；实际 iOS16 运行测试明确暂缓、未执行，最低支持仍为 iOS16，实际 Swift6.1 编译未实测。接入从 [接入与使用指南](docs/INTEGRATION.md) 开始，包含三个 Package、账户、Keychain 钱包、余额与交易签名的完整源码；更多能力见 [SDK 示例](docs/SDK-EXAMPLES.md)，验收证据与边界见 [最终审计](docs/FINAL-AUDIT.md)。

## 包

- 根目录 `ont-sdk`：`OntCore`、`OntCrypto`、`OntWallet`、`OntClient`、`OntContracts`、`OntCredentials`、`OntSDK`。
- `Packages/ont-crypto-extra`：`OntCryptoExtra`，独立 OpenSSL 依赖。
- `Packages/ont-layer2`：`OntLayer2`，独立 Layer2 功能。

统一入口为 `import OntSDK`；扩展算法和 Layer2 分别显式增加 `OntCryptoExtra` 和 `OntLayer2`。嵌套 Package 使用本地相对依赖，克隆或解包时保留整个目录布局；接入与源码归档说明见 [DISTRIBUTION.md](docs/DISTRIBUTION.md)。

## iOS Demo App

[打开 OntologyDemo.xcodeproj](Demo/OntologyDemo/OntologyDemo.xcodeproj)，选择 `OntologyDemo` scheme。最低部署 iOS16，演示助记词生成/导入/密码验证后导出、Keychain 保存/冷启动恢复、ONT/ONG余额、交易审阅、签名与再次确认后单次广播，提供 ONT ID 生成、状态查询和公钥注册上链流程，并可二次确认后删除钱包及对应本地配置和记录。默认RPC为空；测试只使用本机受控Go服务，不发送真实资产。

运行、签名配置和测试说明见 [Demo README](Demo/OntologyDemo/README.md)。Demo 只链接 `OntSDK`，保留三个SDK Package的结构，不新增第四个Package。

## 验证

```sh
swift test
bash Tools/verify-stage9.sh SIMULATOR_UDID
bash Tools/verify-distribution.sh
```

完整互通验证需要 Go 1.23+，以及同级的锁定 `ontology-go-sdk` 源码。工具优先使用 `.tools/go/bin/go`，否则使用 PATH 中的 Go。工具链和下载缓存不纳入版本控制。

`verify-stage0.sh` 不连接节点、不广播交易、不读取用户 Keychain，不重新生成随机签名 fixtures。阶段 3 门禁使用随机独立测试 service 和公开测试数据访问模拟器 Keychain，需要 xcodeproj 1.25.1；实际运行/零跳过检查见 [测试宿主说明](Tools/KeychainHost/README.md)。

阶段 6 完整门禁和验证边界见 [STAGE6-AUDIT.md](docs/STAGE6-AUDIT.md)；快速增量可运行 `bash Tools/verify-stage6-increments.sh`，不能以它替代完整阶段验收。

WebSocket 完整门禁与证据见 [STAGE7-AUDIT.md](docs/STAGE7-AUDIT.md)，API 用法见 [STAGE7.md](docs/STAGE7.md)；`bash Tools/verify-websocket-requests.sh` 仅验证增量，不能代替完整验收。

状态与完整阶段计划见 [docs/MIGRATION.md](docs/MIGRATION.md)；来源和边界见 [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md)。

阶段 8 已提供 JSON/JWT 模型、编码、时间、转换、密钥/白名单及请求、VC/VP 签发与签名验证，当前 63/63 项映射，累计 749/770。`bash Tools/verify-credential-signing.sh` 验证七类标准公钥的 56 种签名组合；其余 codec/time/conversion/keys 增量门禁保留。签名通过不代表白名单、日期、状态或共识通过；状态查询、提交、撤销、删除和不可变 SDK 配置已实现，`bash Tools/verify-credential-records.sh` 验证生命周期；完整阶段 0–8 本机验收及 168 项 iOS 宿主测试已通过，见 [STAGE8-AUDIT.md](docs/STAGE8-AUDIT.md)。Layer2 的证明、区块/查询/SDK 增量已验证，累计 770/770 项声明已有映射；完整阶段 0–9 当前工具链技术门禁及 180 项宿主测试已通过；三组示例的 macOS/iOS16 部署目标已编译；字段审计已闭合；后续最终验收以 [FINAL-AUDIT.md](docs/FINAL-AUDIT.md) 的当前结论为准，阶段历史见 [STAGE9-AUDIT.md](docs/STAGE9-AUDIT.md)。


## 已实现的核心类型

```swift
import OntSDK

let address = try Address(base58: Address.ont.base58)
let displayHex = address.hex // reversed wire order, matching the Go SDK
var writer = BinaryWriter()
writer.writeVarUInt(253)
var reader = try BinaryReader(data: writer.data)
let value = try reader.readVarUInt()
try reader.requireEnd()
```

`RawBlockHeader`、`RawTransaction`、`RawBlock` 提供结构解析、哈希与交易 Merkle 根校验，不认证共识节点或交易签名；这些 Raw 类型不验证 EIP155 的 RLP、发送者和 chain ID；需要完整读取语义时使用 TransactionDocument / BlockDocument，其 Ethereum 分支由 LegacyEthereumTransaction 校验。阶段 1 基础格式验收见 [docs/STAGE1.md](docs/STAGE1.md)；逐项覆盖与剩余工作见 [docs/core-coverage.json](docs/core-coverage.json)。

## 钱包入口

```swift
import OntSDK

let configuration = try KeychainWalletConfiguration(service: "your.application.ont-wallet")
let repository = WalletRepository(configuration: configuration)
let document = try WalletDocument()
let wallet = try await repository.create(walletID: "stable-wallet-id", document: document)
let encryptedExport = try await wallet.exportJSON()
```

每个 service 保持一个 repository 所有者，通过它复用每个钱包 actor。构造 WalletDocument 不写存储，create/import 和后续成功变更会持久化完整快照；导出返回加密 Data，由调用方处理。带密码的导入验证所有加密项，不带密码只校验结构/元数据。完整 API、Go 差异及发布验证边界见 [STAGE3.md](docs/STAGE3.md)。

## 离线交易签名

```swift
import Foundation
import OntSDK

func signInvocation(code: Data, signer: any TransactionSigner) async throws -> SignedTransaction {
    let draft = try TransactionDraft.invokeNeo(code: code, gasPrice: 500, gasLimit: 20_000)
    return try await draft.signAll(using: [signer])
}
```

多账户传入多个 signer；多签地址先创建 `VerificationProgram(publicKeys:threshold:)`，再通过草稿 `settingSignerAddresses` 固定全部签名组，逐次调用 `PartiallySignedTransaction.addingSignature(using:for:)`。收齐门限后 `finalized()` 返回不可变 SignedTransaction。外部 signer 只需提供公钥、方案和签名，不要求导出私钥。

上述操作不广播。标准 witness 支持主链及显式 Layer2 签名域；任意 VM 脚本执行和 EIP155 签名语义不属于此入口。阶段 4 已提供 NeoVM/原生/WASM 类型化参数及有限模式原生转账 Payload / 事件解析；已补齐交易/块 RPC helper 和 legacy EIP155 读取；当前工具链完整阶段验收已通过，详见 [STAGE4.md](docs/STAGE4.md)。


HTTP 增量使用 `RPCClient(endpoint:transport:limits:)` / `RESTClient`，通过 `NodeQueryClient.query` 发起读取。返回无损 JSONValue，storeProof 仅为查询，不验证证明。低层提交必须显式调用且选择 preExecute；高层显式广播与出块等待由 NodeClient 提供。完整操作、兼容差异及回环测试见 [STAGE5.md](docs/STAGE5.md)。

最终审计进度及证据缺口见 [FINAL-AUDIT.md](docs/FINAL-AUDIT.md)，可实际编译的源码示例与命令见 [SDK-EXAMPLES.md](docs/SDK-EXAMPLES.md)。
