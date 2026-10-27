# 分阶段迁移与验收

## 完成规则

阶段 0 未验收前不进入阶段 1。用户已再次明确确认严格遵守该顺序，即使 OntCore 不依赖 OpenSSL 也不提前实施。测试探针不是业务 API 实现。每阶段独立提交；未完成的算法、接口或运行环境检查保留 pending，不以删减范围代替验收。

| 阶段 | 模块与范围 | 状态 |
| --- | --- | --- |
| 0 | 锁定基准、三个 Package、依赖互通、Go fixtures、清单、CI | 本机验收通过（当前 Xcode）；发布环境检查见验证记录 |
| 1 | OntCore：地址、编码、哈希、大整数、区块与区块头 | 基础格式本机验收通过（当前 Xcode）；完整交易/密钥语义按阶段 2、4 验收，见 STAGE1.md |
| 2 | OntCrypto / OntCryptoExtra：全部算法、密钥、签名、WIF、多签地址、HD | 本机验收通过：124 个接口映射闭合；完整 Go 互通与当前 Xcode/iOS 目标构建通过，发布环境验证仍待完成 |
| 3 | OntWallet：Keychain、账户与身份、密码、Go 钱包导入导出 | 本机验收通过：84 个声明映射闭合（含阶段 4 审计补齐的 SDK 钱包代理）、Go 钱包往返及 iOS 27.1 真实 Keychain 通过；最低环境/真机发布检查仍待完成 |
| 4 | 交易与脚本：单签、多签、Payer、ExtraSigners、原生/NeoVM/WASM | 本机验收通过（当前 Xcode）：23 项声明映射闭合、Go 全量互通、20 项原生交易模拟器测试；详见 STAGE4-AUDIT.md |
| 5 | OntClient / OntContracts：RPC/REST、ONT/ONG V1/V2、OEP4、NeoVM/WASM | 已于 ca52854 本机验收通过（当前 Xcode）：188 项映射闭合、Go 全量反验及 27 项新增阶段 5 iOS 宿主测试；见 STAGE5-AUDIT.md。阶段 6 增量验证不替代该历史验收记录 |
| 6 | ONT ID、Auth、GlobalParams、当前 Governance 接口 | 当前 Xcode 本机验收通过：136/136 项映射、完整 Go 反验及 78 项 iOS 宿主测试（新增 23 项）；累计 603/770，见 STAGE6-AUDIT.md；最终发布环境仍待验证 |
| 7 | WebSocket、心跳、重连、订阅、异步事件 | 当前 Xcode 本机验收通过：83/83 项映射、完整阶段 0–6 回归、62 项主机与 140 项 iOS 宿主测试，累计 686/770；见 STAGE7-AUDIT.md |
| 8 | OntCredentials：JSON/JWT VC/VP 全流程 | 当前 Xcode 本机完整验收通过：63/63 项声明、62 个模型字段、56 种标准密钥签名组合、状态生命周期和 SDK 配置；阶段 0–7 完整回归及 168 项宿主测试通过，累计 749/770；见 STAGE8-AUDIT.md |
| 9 | OntLayer2：固定 IAVL v0.14.0 证明及最终发布验证 | 当前工具链阶段 0–9 完整技术门禁通过：21/21 项映射、累计 770/770；339 组证明、411 组模型/请求、12 项 Layer2 原生和 180 项宿主测试通过；三组示例 macOS/iOS16 部署目标共六次编译通过；255 项公开/嵌入字段及最终功能/Go 场景语义审计与发布验证待完成，见 STAGE9-AUDIT.md |

2026-10-26：官方 OpenSSL 归档重新下载并校验成功，完整离线门禁及主包/扩展包 iOS 模拟器目标构建通过。按用户指定使用当前 Xcode；Swift 6.1、iOS 16 实际运行与真机验证仍未完成，详见 [VALIDATION.md](VALIDATION.md)。

## 架构约束

- 主包不依赖扩展包。扩展包使用主包协议注入。
- 默认 P-256（secp256r1）签名和公钥运算使用 CryptoKit；secp256k1 仅由 swift-secp256k1 实现。
- CryptoSwift 提供 scrypt/PBKDF2 和补充摘要；OpenSSL 提供 P224、SM2 与系统无法覆盖的方案组合。
- 基础值类型和纯构造同步 throws；网络、钱包与签名服务 async throws。
- 钱包/WebSocket 状态 actor 隔离；跨域模型 Sendable；不整体使用 MainActor。
- 受控工作队列桥接 Keychain 与高开销派生。事件 AsyncThrowingStream，可取消，不阻塞等待。
- 不默认重试广播。交易构造与发送分离。Signer 不强制提供私钥。

## 钱包阶段约束

Generic Password，以可配置 service 和稳定 wallet ID 隔离；每钱包一个版本化完整快照。默认 WhenUnlockedThisDeviceOnly，不同步 iCloud，不默认共享 access group。

Keychain 保存 Go 兼容加密密钥及元数据，保留钱包密码，密码不持久化，不默认缓存明文私钥。导入先验证后写入；密码修改成功持久化后更新内存；失败不破坏原状态。快照过大明确报错，不回退磁盘。

导出显式返回加密数据，不自动写 wallet.dat。保留未知扩展字段；不承诺 Swift 内存副本完全清零。

## 最终发布门槛

- 现有 Go SDK API、算法与原测试场景逐项映射并闭合；修复非法输入问题时记录差异。
- 按用户最新要求使用当前 Xcode 工具链编译，自有代码无警告；包保留 Swift tools 6.1 与 iOS 16 声明，Swift 6.1 最低兼容由 CI 独立验证，iOS 16 模拟器测试仍作为发布验证项；未经实际运行不得宣称通过。
- 真机 Keychain、签名、网络冒烟验证。
- 共享 fixtures、Go 导出工具、示例、兼容差异和依赖清单齐全。
- 转账、部署、撤销等网络测试显式开启，不默认执行，不使用生产资产。
- 编译、主机测试、模拟器测试、真机和链上验证分别报告。
