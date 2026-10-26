# ont-sdk

Ontology Go SDK 向 Swift 迁移工程。Swift 6.1+ / iOS 16+，Swift 6 语言模式。

**阶段 0 已通过当前 Xcode 下的本机验收，目前仅有包骨架与兼容性探针。阶段 1 尚未实施，尚未提供钱包、交易、网络或合约业务 API，不能用于生产钱包。**

## 包

- 根目录 `ont-sdk`：`OntCore`、`OntCrypto`、`OntWallet`、`OntClient`、`OntContracts`、`OntCredentials`、`OntSDK`。
- `Packages/ont-crypto-extra`：`OntCryptoExtra`，独立 OpenSSL 依赖。
- `Packages/ont-layer2`：`OntLayer2`，独立 Layer2 功能。

普通入口将为 `import OntSDK`；完整功能显式增加 `OntCryptoExtra` 和 `OntLayer2`。目前空模块仅预留依赖边界，不代表功能实现。

## 验证

```sh
swift test
bash Tools/verify-stage0.sh
```

完整互通验证需要 Go 1.23+，以及同级的锁定 `ontology-go-sdk` 源码。工具优先使用 `.tools/go/bin/go`，否则使用 PATH 中的 Go。工具链和下载缓存不纳入版本控制。

`verify-stage0.sh` 不连接节点、不广播交易、不读取用户 Keychain，不重新生成随机签名 fixtures。

状态与完整阶段计划见 [docs/MIGRATION.md](docs/MIGRATION.md)；来源和边界见 [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md)。
