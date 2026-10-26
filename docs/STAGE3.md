# 阶段 3：OntWallet（进行中）

当前仅完成存储基础、快照编码与身份 ID，不具备完整钱包业务生命周期，不能作为阶段 3 验收通过或发布依据。

## 已实现

- `WalletStorage` 区分 create / replace，避免导入静默覆盖；`KeychainWalletStorage` 使用 Generic Password、可配置 service、稳定 wallet ID、WhenUnlockedThisDeviceOnly、不参与 iCloud 同步、Data Protection Keychain。单个完整快照默认上限 64 KiB，系统更小限制按原错误返回，不回退到磁盘。
- Keychain 的同步调用放入串行 `WalletWorkQueue`。LAContext 在工作队列内创建并设置 `interactionNotAllowed`，不跨并发边界传递 Security/LocalAuthentication 对象。只传递 Sendable 输入和复制结果；没有 unsafe Sendable 或整体 MainActor 标注。
- `WalletSnapshotEnvelope` 保存 schemaVersion / walletID / revision / wallet，保留未知字段及任意精度 JSON 数字。更新递增 revision，拒绝溢出、错误 wallet ID 和未知版本。它是编码容器，业务导入校验将在钱包模型中实现，不能用任意 JSON 包装来替代该校验。
- 工作队列在提交前检查取消；已派发的持久化操作返回真实结果，避免成功写入被误报取消。只读计算可使用 `compute` 在返回结果前再次检查取消。后续钱包 actor 必须在成功持久化后更新内存，并处理 await 期间的重入。
- `IdentityID` 使用 `did:ont:` + Base58Check(0x41 || RIPEMD160(nonce))，与账户地址的 HASH160 分开。支持固定 nonce 创建、严格解析和系统安全随机 32 字节生成，聚合入口 `OntSDK` 已导出 `OntWallet`。

## Go 对照

`identity-id.json` 的 7 个输入来自锁定 Go SDK 的 CreateID / VerifyID，包含空、单字节、UTF-8、32 字节边界；明确标记为固定输入导出数据。原 SDK 凭证测试使用随机身份，没有可直接复用的固定 ID 期待值。Swift 测试写出实际结果，Go 独立核对全部字段和全部记录。

Go `VerifyID` 没有校验版本字节；Swift 拒绝校验和正确但版本非 0x41 的标识。这是计划允许的非法输入修复，不改动合法 Go ID 的编码。

## 当前验证边界（2026-10-27）

- 主包回归报告 62 项，其中 61 项执行通过、1 项真实 Keychain 测试默认跳过；快照、输入大小、未知字段、版本、取消前后语义与身份 ID 均有测试。
- 当前 Xcode 的 `OntSDK` generic iOS Simulator 构建通过；这是编译结果，不是模拟器实际 Keychain 读写结果。
- 显式开启真实 Keychain 测试后，当前 SwiftPM 命令行宿主返回 errSecMissingEntitlement (-34018)。该次测试失败，没有改成 mock 成功，也没有关闭 Data Protection Keychain 来绕过。
- 真实存储测试仅使用随机独立 service / wallet ID 与非敏感数据，覆盖创建、重复创建、缺失更新、读写、属性和删除。运行需要有 entitlement 的宿主；设置 `ONT_KEYCHAIN_INTEGRATION=1`。失败路径清理已创建的测试条目，不接触默认 service。
- 离线增量门禁为 `bash Tools/verify-wallet-foundation.sh`。当前日志：`.tools/stage3-storage-tests.log`、`.tools/stage3-foundation-regression.log`、`.tools/stage3-keychain-host.log`、`.tools/stage3-foundation-ios.log`。远端 CI、最低 Swift 6.1 / iOS 16 运行与真机尚未新增验证。

## 后续必须完成

Controller / Identity、完整 Go 钱包文档、默认项与标签、账户/身份管理、actor 持久化事务及重入、密码修改与批量操作、Go→Swift→Go 交换、错误写入回滚、Keychain 模拟器及真机验证、阶段完整 API / 测试映射和统一验收门禁。后续阶段 4–9 保持待实施。
