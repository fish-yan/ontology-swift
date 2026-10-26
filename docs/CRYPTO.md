# 阶段 2 Crypto API 状态

状态：进行中。正式 native 原语可用，不代表整个 Account、钱包或交易 API 已完成。

## 已实现与互通证据

`PrivateKey` / `PublicKey` 保存明确的 KeyDescriptor；SignatureScheme 与 Go 0–11 编号相同，goName 使用原名称。密钥导入通过成熟后端校验实际曲线点、scalar 与公私钥一致性。编码、原语计算同步 throws；TransactionSigner 为 async throws，允许硬件或远程 signer 实现且不要求私钥 getter。

CryptoContext 为 Sendable 不可变 provider 列表。内置 provider 优先处理可支持的 ECDSA/Ed25519 操作；其他方案由显式注入的扩展处理，不使用全局注册或不安全并发标注。默认 P256 运算使用 CryptoKit。

固定数据位于 `Tests/OntMigrationTests/Fixtures/cryptography.json`：10 个密钥记录，82 个 Go 签名样本，12 个方案名称和 4 个 Go 拒绝签名场景。固定 scalar/seed 是公开测试数据。只有显式运行 Go 导出器才更新随机签名样本；正常验证只核对规格和验证已有样本。

```sh
bash Tools/verify-crypto-native.sh
```

目前 45 组 native 签名双向验证通过，剩余 37 组是生产扩展的待验收项。Go 验证工具要求完整分组、无重复、所有元数据与冻结规格一致，并实际验证 Swift 输出。它同时比较确定性密钥编码及签名规格，不能用修改分组/删除场景制造通过。

## secp256k1 桥接

继续使用 `21-DOT-DEV/swift-secp256k1` 0.23.2，新增依赖其同版本公开 product `libsecp256k1`，没有引入另一种曲线库。

该版本 Swift recovery 初始化器在底层恢复失败时调用 fatalError（Shared/Keys/PublicKeyImplementation.swift）。生产代码需要处理不可信签名，因此 CSecpBridge 调用同一库的 C API，检查每一步返回码，将无效恢复转为 false。没有实现自己的曲线、ECDSA 或 RFC6979。

私钥操作为每次调用创建/销毁 context，并用 Security 的系统随机源进行 blinding randomization；公钥解析/验签使用库提供的只读 static context。没有跨任务共享可变 C handle。Swift 对所有跨界数据和缓冲区长度进行检查，C 层也检查可变长参数与返回值。并发测试覆盖同一 Sendable 私钥值的并行调用；这不等于已运行 Thread Sanitizer 或真机测试。

PrivateKey 的描述、调试描述及 Mirror 均不包含 scalar；PublicKey 的 Mirror 不暴露 context/provider。导出必须显式调用 exportRawRepresentation / exportSerialized。不承诺 Swift 内存副本物理清零，也没有默认持久化或访问 Keychain。

## 剩余范围

- 生产 OpenSSL provider：P224、SM2、RIPEMD160 及其余 EC 组合。既有 test-only C probe 不是该 provider。
- 普通/多签地址的 RIPEMD160、排序规则、WIF、助记词及 Go P256 HD 派生。
- 完整 Account / protected key / helper 映射和阶段 2 全量验收。
- 最低 Swift 6.1 配套环境、iOS 16 运行及真机验证仍是发布条件。

当前仅按用户要求使用当前 Xcode 工具链验证；不提前开始阶段 3。
