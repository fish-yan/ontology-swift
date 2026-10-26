# 阶段 2 验收

状态：当前 Xcode 本机验收通过。以 Go SDK `7be3a87` 和已锁定协议/依赖为基准，阶段 2 的 124 个公开声明均有实现及测试映射，连同阶段 1 共 172 / 770。阶段 3–9 保持原完整范围。

```sh
bash Tools/verify-stage2.sh
```

这个门禁一次执行两套完整 Swift 测试，将真实输出交给 Go 验证；同时核对固定 fixture、依赖/源码锁定、Go AST 和映射、格式及两个 iOS 目标构建。独立功能门禁仍可用于定位问题，CI 使用完整门禁以避免反复运行同一套高开销 KDF 测试。

| 要求 | 实现与证据 |
|---|---|
| 全部签名方案、密钥编解码 | 10 个固定密钥、82 个 Go 签名；Swift→Go 45+37 个原语签名及 45+37 个账户服务签名；SM2 ID 与实际编码严格绑定 |
| 默认 P256 与 secp256k1 后端 | CryptoKit / 同一固定版本 swift-secp256k1；非法 recovery 输入不会终止进程 |
| 扩展曲线/摘要 | 正式 OpenSSL XCFramework；P224、SM2/SM3 和 ECDSA-on-SM2 组合；默认 RIPEMD160 为固定 Bitcoin Core 原语 |
| 地址/脚本/多签/公钥顺序 | 16 个点、6 个多签、4 个代码地址及原始 TestSort；完整 Y 比较和重复公钥计数 |
| WIF | 原始 TestKey2WIF/TestWIF2Key 数据及两组边界；3 组完整往返，非法版本/标记/标量拒绝 |
| BIP39/私有 HD | 12 个种子、108 个完整节点；原始 TestGenerateMemory 四个私钥、UTF-8 passphrase、完整参数与 xprv/xpub |
| 公开 HD | 24 个节点与 Go 私有 CKD 后公钥一致；修复 Go 公开解压错误，zero/N tweak、无穷远、hardened/depth 和并发覆盖 |
| 账户与保护格式 | 20 个 GCM/CTR 保护数据、19 个账户、11 个工厂方案、179 个账户 helper 场景；错误密码、绑定校验、复制与未知 metadata |
| BIP44 coin | 固定 Go SDK 的 94 个 hardened 常量，与当前 SLIP44 注册表分开；typed 枚举保持原数值，任意 raw coin 路径仍可用 |
| utils 签名辅助 | 9 个公钥多重集、328 个 HasAlreadySig 场景；重复数、顺序、反向点、无效签名及篡改消息 |
| 并发/API | Sendable 值与 actor signer；TransactionSigner 不强制导出私钥；没有整体 MainActor 或不安全并发标注 |

最终主包 53 项、扩展包 12 项测试通过，两套完整 iOS Simulator 目标构建成功。所有确定性 fixture 及本轮 Swift 实际导出均通过 Go 校验，原有基础阶段回归保持通过。

## 审计修复与边界

SM2 私钥生成范围为 1...N-2，因为签名需要 `(1+d)^-1 mod N`。审计中直接调用 N-1 的后端签名未能及时结束，已终止该测试进程并增加 Swift/C 双重前置范围检查。现有 N-1 密钥仍可导入并用于 SM2 曲线上的 ECDSA；SM2 签名返回 invalidPrivateKey，避免复制 Go 的生成遗漏。新的定向边界与完整门禁均通过。

其他与 Go 的有意差异包括严格无效私钥/格式检查、Ed25519 seed/public 一致性、账户地址/公钥绑定、CTR 地址核对、深度溢出拒绝、未知字段保留和值复制，详见 `COMPATIBILITY.md` / `CRYPTO.md`。这些差异没有通过删减算法或提高最低系统版本来替代互通。

Swift tools 6.1、Swift 6 模式和 iOS 16 最低声明保持不变。验收执行环境按用户要求为当前 Xcode 27.1 / Swift 6.4；Swift 6.1 配套环境、iOS 16 实际运行、真机及远端 CI 仍是未完成的发布检查，不能用 generic Simulator 构建推导通过。没有链上广播或生产资产验证。

账户/保护模型仅提供内存操作与显式加密导出。阶段 3 将实现 Keychain actor 钱包、工作队列、快照原子替换、默认账户/身份和导入导出生命周期，不自动回退磁盘。

完整本机日志：`.tools/stage2-acceptance.log`（退出码 0）。
