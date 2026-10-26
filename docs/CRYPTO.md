# 阶段 2 Crypto API 状态

状态：进行中。正式 native 和 OpenSSL 原语可用，不代表整个 Account、钱包或交易 API 已完成。

## 已实现与互通证据

`PrivateKey` / `PublicKey` 保存明确的 KeyDescriptor；SignatureScheme 与 Go 0–11 编号相同，goName 使用原名称。密钥导入通过成熟后端校验实际曲线点、scalar 与公私钥一致性。编码、原语计算同步 throws；TransactionSigner 为 async throws，允许硬件或远程 signer 实现且不要求私钥 getter。

CryptoContext 为 Sendable 不可变 provider 列表。内置 provider 优先处理可支持的 ECDSA/Ed25519 操作；其他方案由显式注入的扩展处理，不使用全局注册或不安全并发标注。默认 P256 运算使用 CryptoKit。

固定数据位于 `Tests/OntMigrationTests/Fixtures/cryptography.json`：10 个密钥记录，82 个 Go 签名样本，12 个方案名称和 4 个 Go 拒绝签名场景。固定 scalar/seed 是公开测试数据。只有显式运行 Go 导出器才更新随机签名样本；正常验证只核对规格和验证已有样本。

```sh
bash Tools/verify-crypto-native.sh
```

目前 45 组 native 和 37 组生产扩展签名双向验证通过。Go 验证工具要求完整分组、无重复、所有元数据与冻结规格一致，并实际验证 Swift 输出。它同时比较确定性密钥编码及签名规格，不能用修改分组/删除场景制造通过。

## OpenSSL 扩展

```swift
import OntCrypto
import OntCryptoExtra

let context = CryptoContext(additionalProviders: [OpenSSLProvider()])
let key = try PrivateKey.generate(descriptor: .sm2, context: context)
let signature = try key.sign(.message(Data("message".utf8)))
```

`OpenSSLProvider` 使用锁定的正式 OpenSSL 3.6.5000 XCFramework。P224/SM2 曲线点、密钥生成、RIPEMD160 和 SM3 均调用 OpenSSL。ECDSA 接受已计算的摘要，SM2 接受原消息，并由 EVP 计算身份绑定摘要；不会重复计算 ECDSA 摘要。空 SM2 ID 使用 Go 相同的默认 ID，序列化仍保留空 ID。自定义 ID 不允许 NUL，最长 8191 字节。

OpenSSL 3 的 EC key manager 明确拒绝导入 SM2 命名曲线，而 Go 支持在 SM2 曲线上使用普通 ECDSA。仅这一组合调用 OpenSSL 保留的 `EC_KEY` / `ECDSA_do_sign` / `ECDSA_do_verify` 兼容 API；该 helper 局部关闭弃用诊断并有固定 Go 矩阵保护。其余签名走 EVP，不更改曲线参数，也不实现自己的椭圆曲线或 ECDSA。这一兼容路径需要在升级 OpenSSL 时持续回归；不能改为 SM2 签名来替代其协议行为。依据：[OpenSSL 3.6 EC key manager](https://github.com/openssl/openssl/blob/openssl-3.6.0/providers/implementations/keymgmt/ec_kmgmt.c) 的 `common_check_sm2` / `common_import`。

```sh
bash Tools/verify-crypto-extra.sh
```

该门禁比较两个包的共享 fixture、验证全部 Go 样本、测试正式 Swift provider，再由 Go 验证完整 37 组扩展签名。额外覆盖密钥生成、非法 scalar/曲线点、ID 篡改、摘要固定向量以及 32 个并发签名任务。每次操作使用独立 C handle；未运行 Thread Sanitizer。

## secp256k1 桥接

继续使用 `21-DOT-DEV/swift-secp256k1` 0.23.2，新增依赖其同版本公开 product `libsecp256k1`，没有引入另一种曲线库。

该版本 Swift recovery 初始化器在底层恢复失败时调用 fatalError（Shared/Keys/PublicKeyImplementation.swift）。生产代码需要处理不可信签名，因此 CSecpBridge 调用同一库的 C API，检查每一步返回码，将无效恢复转为 false。没有实现自己的曲线、ECDSA 或 RFC6979。

私钥操作为每次调用创建/销毁 context，并用 Security 的系统随机源进行 blinding randomization；公钥解析/验签使用库提供的只读 static context。没有跨任务共享可变 C handle。Swift 对所有跨界数据和缓冲区长度进行检查，C 层也检查可变长参数与返回值。并发测试覆盖同一 Sendable 私钥值的并行调用；这不等于已运行 Thread Sanitizer 或真机测试。

PrivateKey 的描述、调试描述及 Mirror 均不包含 scalar；PublicKey 的 Mirror 不暴露 context/provider。导出必须显式调用 exportRawRepresentation / exportSerialized。不承诺 Swift 内存副本物理清零，也没有默认持久化或访问 Keychain。

## 剩余范围

- 助记词及 Go P256 HD 派生。
- 完整 Account / protected key / helper 映射和阶段 2 全量验收。
- 最低 Swift 6.1 配套环境、iOS 16 运行及真机验证仍是发布条件。

当前仅按用户要求使用当前 Xcode 工具链验证；不提前开始阶段 3。

## WIF

`PrivateKey(wif:)` 导入 Ontology 的 ECDSA P256 WIF；`exportWIF()` 显式导出。它使用 `0x80 || scalar32 || 0x01` 的 Base58Check 编码；字符串本身没有曲线标识。secp256k1、Ethereum、Ed25519 和其他 descriptor 均不能调用此导出接口。钱包的密码加密和持久化入口仍留在阶段 3。

`wif.json` 直接复用 ontology-crypto v1.2.2 `keypair/wif_test.go` 的原始标量和字符串，同时加入固定 scalar 1 / P256 阶减 1，由锁定 Go 导出。每条记录保留数据来源；`Tools/verify-wif.sh` 验证全部字段与完整集合，并让 Go 的 `WIF2Key`、`GetP256KeyPairFromWIF` 验证互通。正常验证不更新 fixture。

Swift 拒绝截断、无效字符、空白、超长输入、错误校验和、错误版本字节/压缩标记，以及零或越界 scalar。非法 scalar 统一报告 `invalidPrivateKey`，格式问题报告 `invalidWIF`。这修复了 Go 中遗漏的头部校验与短输入可能 panic 的问题，差异记录见 `COMPATIBILITY.md`。测试和工具仅含公开测试私钥。

## 地址与公钥排序

`PublicKey.address()` 计算单钥地址。普通密钥使用 `VerificationScript(publicKey:)` 的 `PUSH key; CHECKSIG`，再计算 SHA256 / RIPEMD160。Ethereum descriptor 直接使用未压缩点的 X/Y 的 Keccak 末 20 字节，Go Address 的 wire 字节不反转；显示 hex 仍遵循统一 Address 规则。`Address(contractCodeHex:maximumBytes:)` 与 `Address(vmCode:)` 提供合约代码地址，hex 输入严格且大小上限可配置。

`VerificationScript(publicKeys:threshold:)`、`Address(publicKeys:threshold:)` 支持 Go 的 `1 <= m <= n`、`2 <= n <= 16`。排序先比较算法编号、EC 曲线编号，再按 X 和完整 Y 的数值顺序比较；不能直接比较压缩编码或奇偶前缀。`PublicKey.uncompressedRepresentation()` 通过各成熟后端导出坐标。自定义 provider 可以实现该方法，默认抛出 unsupportedOperation，不影响仅签名的 provider。输入数组不被修改。与 Go 一样，重复公钥会保留并参与脚本；调用者应按实际权限模型选择密钥。

`Address(bookkeepers:)` 对单个密钥采用单钥地址，对多个密钥采用 `n - (n - 1) / 3` 门限。空集合和超限集合抛错。

默认 HASH160 使用固定 Bitcoin Core RIPEMD160 子集，详情见 `DEPENDENCIES.md`。默认 context 也能计算 RIPEMD160 摘要并在 native 曲线上执行相应 ECDSA；已有 45/37 签名分组保持原冻结规格，37 组中包含的 RIPEMD160 native 曲线现在无需扩展也可计算。

`Tools/verify-addresses.sh` 比较两个包的共享 fixture 与测试适配器，再由 Go 核对 Swift 导出的全部 16 个公钥/地址、6 个多签场景、12 个 RIPEMD160 输入和 4 个合约代码地址。另直接复用 `keypair/publist_test.go` 的原始 `TestSort` 七个公钥与期待顺序。场景包含反向点相同 X、混合算法/曲线、16 钥边界、重复密钥、输入排列变化与 Ethereum 特殊地址，不接触节点或资产。
