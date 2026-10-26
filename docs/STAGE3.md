# 阶段 3：OntWallet（当前工具链本机验收通过）

2026-10-27，`Tools/verify-stage3.sh` 完整执行退出码 0：阶段 0–2 回归、身份/钱包 Go 互通、82 个声明映射、当前 iOS Simulator 构建和真实 Keychain 宿主测试通过。SDK 全量迁移仍未完成，阶段 4–9 继续待实施；最低环境、真机与发布检查见下表。

## 已实现

- `WalletDocument` 表示完整 Go WalletData：name、version、scrypt、accounts、identities、extra，保留未知扩展及无损 JSON 数字。校验重复地址/身份、非空标签、多个默认项、字段别名及密钥元数据。没有显式默认时查询选择首项，导入原始 flags 保留。
- `Controller` 提供同步签名原语、async TransactionSigner、显式私钥导出和 KeySigner。`ControllerData` 提供加密生成、导入、解密、密钥替换、改密和参数关联。`Identity` 合并 Go Identity / IdentityData 为 Swift 值模型，保留 Extra / IsDefault；支持控制者创建、查询、增删和编辑。
- `WalletRepository` 创建、打开、导入和删除钱包，同仓库每个 ID 共用一个 Wallet actor。钱包支持账户/身份工厂、WIF、标签/默认/lock/方案更新、查询、删除、身份替换、改密、临时解密、签名和加密导出。
- 变更跨 KDF/存储 await 排队，成功持久化后更新内存；失败保留旧值。已提交后取消返回实际成功。删除成功后旧会话报 walletClosed。批量导入全部验证成功才提交一个快照，非空重复标签使用 _1、_2 递增，重复账户地址沿用 Go 的不新增语义。
- `WalletImportPasswords` 是临时验证输入，不持久化或缓存密码/私钥。带密码导入要求完整账户/控制者集合并逐项解密绑定；不带密码仅校验结构/元数据，不能宣称密文认证。
- 同步模型构造与加密原语使用 sync throws；钱包服务通过 async throws / actor 边界访问。串行 worker 执行同步 Keychain 调用和高开销 KDF。SDK 没有整体 MainActor 或 unsafe Sendable 标注。
- `IdentityID` 为 did:ont: + Base58Check(0x41 || RIPEMD160(nonce))，没有账户地址的前置 SHA256。支持固定 nonce 和系统安全随机 32 字节生成。
- `utils.IsFileExist` 直接映射为 `Foundation.FileManager.fileExists(atPath:)`，无需额外 SDK 文件包装 API。8 个 Go/Swift 边界场景覆盖文件、目录、有效/失效链接、缺失路径和文件下子路径；这不构成钱包磁盘存储后端。

## 存储与并发约束

`KeychainWalletStorage` 使用 Generic Password、稳定 wallet ID、可配置 service、WhenUnlockedThisDeviceOnly、synchronizable=false 和 Data Protection Keychain。默认完整快照上限 64 KiB；系统更小限制返回原始错误，不回退磁盘。LAContext 在 worker 内创建且 interactionNotAllowed=true，不跨并发边界传递 Security 对象。

`WalletSnapshotEnvelope` 保存 schemaVersion / walletID / revision / wallet，保留未知字段及数字 token，拒绝未知版本、ID 不符和 revision 溢出。它是编码容器，业务导入由 WalletDocument 校验。密码不持久化，不默认缓存私钥，不承诺 Swift 内存副本绝对清零。

每个 namespace / service 使用一个 repository 所有者；独立 repository 或其他进程并发写入需外部排他，没有跨进程 Keychain CAS 保证。自动原子持久化替代 Go 手动 Save；可先在 WalletDocument 准备值，再显式 create/import。导出只返回加密 Data，由调用方处理文件。

## Go 兼容与差异

- 身份 ID 7 个固定输入、19 个控制者/身份交换记录、11 个工厂方案、19 个完整钱包均由固定 Go SDK 导出/核对。钱包复用现有全部 account / identity 加密向量；原测试没有固定身份 ID 时明确使用派生数据。随机签名只验证，不比较字节。
- Swift 实际输出分为 13 条原生和 6 条扩展钱包，真实 Go OpenWallet 分别恢复账户与控制者私钥并验证钱包签名。未知大数 9007199254740993 用 UseNumber 完整比较。11 个控制者工厂的加密数据和签名按 8+3 分组由 Go 接受。
- 修复 Go VerifyID 未校验版本、身份恢复丢 Extra / 导出漏 IsDefault、新控制者未继承自定义 scrypt、账户/控制者元数据未绑定、标签旧索引残留、身份唯一性遗漏、SetSigScheme 判断反向、默认账户 flags 不一致、批量参数关联/标签判断及部分提交等问题。完整说明见 COMPATIBILITY.md。
- `at:` 索引遵循 Swift 0 起始；`goIndex:` 明确保留 Go 1 起始。lock 为兼容元数据，不增加隐式认证策略。
- 阶段 3 的 82 个声明都有来源/API/测试映射，累计 254 / 770。DDO / 密钥状态的 6 个声明仍属于阶段 6，保持 pending，没有缩减 SDK 总范围。

## 验证记录与边界

| 范围 | 当前证据 |
| --- | --- |
| macOS 主包 | 76 项报告：75 项执行通过，1 项真实 Keychain 在普通 SwiftPM 宿主中默认跳过 |
| macOS 扩展包 | 14 项通过；正式锁定 OpenSSL XCFramework，完整历史 crypto 回归通过 |
| Go | 身份/控制者/钱包双向验证及既有阶段 0–2 全部门禁通过；8 个 Foundation 文件语义结果一致 |
| iOS 编译 | 主包和扩展包 generic iOS Simulator 构建通过；SDK 最低 iOS 16 保持不变 |
| 真实 Keychain | iOS 27.1 / arm64 模拟器的专用 App 宿主 8 项通过、零失败/跳过，实际属性/CRUD、改密、失败保留数据、重开和签名通过 |
| Swift 6.1 配套 SDK / iOS 16 运行 | 未验证；当前用户指定工具链为 Xcode 27.1 / Swift 6.4 |
| 真机 / 远端 CI / 网络集成 | 尚未验证；保留最终发布要求 |

完整门禁日志 `.tools/stage3-acceptance.log` 退出码 0。最后匹配当前 XCTest/Testing 框架最低版本后，宿主单独回归 `.tools/stage3-keychain-final.log` 再次通过；SDK 和宿主 App 仍为 iOS 16，测试 bundle 仅按工具链自身 minimum=17 配置，不替代 iOS 16 验收。自有 Swift 编译/并发检查和格式检查通过；Xcode 的无 AppIntents 元数据提示及既有上游 manifest 提示保留在日志，未全局屏蔽。

可复核摘要 `validation/stage3-keychain-simulator.json` 包含真实 xcresult 统计、8 个测试名称、设备/系统、模拟器 Mach-O 权限和源码 SHA256。完整 xcresult 位于忽略目录 `.tools/keychain-host.*/Result.xcresult`，CI 保存为 artifact；远端执行结果尚未产生。

早期 macOS CLI 和独立 iOS xctest 均实际返回 -34018；没有测试目标的 OntSDK 产品 scheme 构建也不算运行证据。最终改用专用 App 宿主，复用原测试并读取实际 `__TEXT,__entitlements` 验证访问组。仅停止了已失败独立测试的诊断收集子进程，保留失败记录，没有更换存储策略或将失败改成 mock 成功。

## 重现

```sh
bash Tools/verify-stage3.sh SIMULATOR_UDID
# 仅检查真实 Keychain 组件：
bash Tools/verify-keychain-host.sh SIMULATOR_UDID
```

宿主依赖和设备状态处理见 `Tools/KeychainHost/README.md`。测试只使用随机独立 service / ID 和公开测试密钥，不接触用户钱包 service、不连接节点、不广播交易。普通 swift test 的跳过不能替代实际 Keychain 运行；--verify-outputs 仅复核已有输出，不能单独当成完整阶段门禁。


阶段 4 职责审计补齐 ont_sdk.go 的 CreateWallet / OpenWallet 两个纯代理映射，当前共 84 项；历史 82 项验收报告保持为当时快照。Go 钱包 verifier 直接调用 SDK 代理，另检查创建已存在/不存在、保存后打开及 missing 文件；Swift 对应既有 repository 原子 create/open 与错误/会话测试。Go create 到 Save 才写文件，Swift 按已批准的 Keychain 规则立即保存初始快照，不恢复 wallet.dat 磁盘存储。完整当前门禁通过 verify-stage4 执行，见 STAGE4-AUDIT.md。
