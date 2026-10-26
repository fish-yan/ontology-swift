# ont-sdk

Ontology Go SDK 向 Swift 迁移工程。Swift 6.1+ / iOS 16+，Swift 6 语言模式。

**阶段 0、阶段 1 的基础格式已通过当前 Xcode 下的本机验收。已提供 OntCore 值类型、编解码和原始区块/查询结果；阶段 2 实施中，已提供 native / OpenSSL 密钥与签名原语、地址/多签、公钥排序、WIF、助记词、P256 HD 私钥派生和异步 signer；完整 Account/密钥保护、公开 HD 子派生，以及钱包、交易构造、网络及合约业务 API 尚未完成，不能用于生产钱包。**

## 包

- 根目录 `ont-sdk`：`OntCore`、`OntCrypto`、`OntWallet`、`OntClient`、`OntContracts`、`OntCredentials`、`OntSDK`。
- `Packages/ont-crypto-extra`：`OntCryptoExtra`，独立 OpenSSL 依赖。
- `Packages/ont-layer2`：`OntLayer2`，独立 Layer2 功能。

统一入口为 `import OntSDK`；完整功能显式增加 `OntCryptoExtra` 和 `OntLayer2`。目前空模块仅预留依赖边界，不代表功能实现。

## 验证

```sh
swift test
bash Tools/verify-stage1.sh
```

完整互通验证需要 Go 1.23+，以及同级的锁定 `ontology-go-sdk` 源码。工具优先使用 `.tools/go/bin/go`，否则使用 PATH 中的 Go。工具链和下载缓存不纳入版本控制。

`verify-stage0.sh` 不连接节点、不广播交易、不读取用户 Keychain，不重新生成随机签名 fixtures。

状态与完整阶段计划见 [docs/MIGRATION.md](docs/MIGRATION.md)；来源和边界见 [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md)。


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

`RawBlockHeader`、`RawTransaction`、`RawBlock` 提供结构解析、哈希与交易 Merkle 根校验，不认证共识节点或交易签名；EIP155 的 RLP、发送者和 chain ID 语义尚未验证。阶段 1 基础格式验收见 [docs/STAGE1.md](docs/STAGE1.md)；逐项覆盖与剩余工作见 [docs/core-coverage.json](docs/core-coverage.json)。
