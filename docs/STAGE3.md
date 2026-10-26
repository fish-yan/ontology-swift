# 阶段 3：OntWallet（进行中）

当前已实现存储基础、完整 Go 钱包文档、Controller / Identity 值模型及钱包 actor 生命周期；真实 Keychain 运行与阶段完整审计尚未通过，不能作为阶段 3 验收通过或发布依据。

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

- 主包最新回归报告 75 项，其中 74 项执行通过、1 项真实 Keychain 测试默认跳过；扩展包 14 项执行通过；快照、输入大小、未知字段、版本、取消前后语义与身份 ID 均有测试。
- 当前 Xcode 的 `OntSDK` generic iOS Simulator 构建通过；这是编译结果，不是模拟器实际 Keychain 读写结果。
- 显式开启真实 Keychain 测试后，当前 SwiftPM 命令行宿主返回 errSecMissingEntitlement (-34018)。该次测试失败，没有改成 mock 成功，也没有关闭 Data Protection Keychain 来绕过。
- 真实存储测试仅使用随机独立 service / wallet ID 与非敏感数据，覆盖创建、重复创建、缺失更新、读写、属性和删除。运行需要有 entitlement 的宿主；设置 `ONT_KEYCHAIN_INTEGRATION=1`。失败路径清理已创建的测试条目，不接触默认 service。
- 离线增量门禁为 `bash Tools/verify-wallet-foundation.sh`。当前日志：`.tools/stage3-storage-tests.log`、`.tools/stage3-foundation-regression.log`、`.tools/stage3-keychain-host.log`、`.tools/stage3-foundation-ios.log`。远端 CI、最低 Swift 6.1 / iOS 16 运行与真机尚未新增验证。

## 后续必须完成

utils.IsFileExist 的平台替代映射、真实 Keychain 模拟器及真机验证、完整阶段审计、发布环境检查与验证门禁整合。钱包业务代码的完整映射不能替代这些运行结果；后续阶段 4–9 保持待实施。

## Controller / Identity 里程碑（2026-10-27）

- Controller 提供签名方案、公钥、同步签名原语、async TransactionSigner、显式私钥导出及 KeySigner 适配。ControllerData 提供生成、受保护密钥导入、Go JSON 解析、解密、密钥替换、改密及参数关联，不保留密码或解密结果。
- Identity 合并 Go Identity / IdentityData 为 Swift 值模型，包含默认项、标签、lock、extra、控制者列表及无损原始 JSON。编辑返回新值，未知扩展和大数不丢失。控制者支持 ID / 公钥 / 数组索引查询、增加、删除和创建。`at:` 使用 Swift 0 起始索引，`goIndex:` 明确保留 Go 1 起始约定。
- 解析拒绝空控制者 ID、重复 ID、重复规范公钥、无效身份 ID、不匹配的地址/公钥/密钥类型、含糊的已知字段别名及 null 控制者。解密后再次绑定实际私钥的公钥和地址；这是对 Go 宽松导入和元数据遗漏的修复。
- Go NewIdentityFromIdentityData 丢失 Extra、ToIdentityData 遗漏 IsDefault，Swift 按交换数据保留。Go Identity.NewController 未传入身份的自定义 scrypt，Swift 继承该参数。修改字段、参数和控制者不会通过可变别名影响旧副本。lock 仍为 Go 兼容元数据，不在值模型中增加隐式认证策略。
- `identity.json` 重用已有全部 19 条 Go 账户加密向量，包含 GCM / CTR 与原生及扩展曲线。13 条原生、6 条扩展的实际 Swift 交换、改密和签名结果由真实 Go GetController / signature.Verify 接受；11 个工厂方案按 8 + 3 分组，新生成的加密数据及签名也由 Go 接受。随机签名不比较字节，固定交换格式比较完整字段。
- 身份里程碑门禁：`bash Tools/verify-identity.sh`。CI 复用阶段 2 已执行的两个完整测试集和 iOS 构建，再使用 `--verify-outputs` 核对实际结果，避免重复运行昂贵 KDF。该选项不自行产生结果，不能单独当作完整门禁。
- 身份文件的 35 个钱包相关声明已有映射，累计 207 / 770。另有 6 个 DDO / 密钥状态声明按实际用途归入阶段 6，均保持 pending；总清单仍为 770 项。完整钱包生命周期、钱包 Go 往返和 Keychain 平台验收继续 pending。

本轮完整增量门禁 `.tools/stage3-identity-gate.log` 退出码 0：主包 65 项实际通过（另 1 项真实 Keychain 默认跳过）、扩展包 13 项通过、19 条交换/改密和 11 个工厂的 Go 验证、两个包的当前 Xcode generic iOS Simulator 构建通过。最后新增的类型化 protected-key 初始化由 `.tools/stage3-identity-final-targeted.log` 再次定向验证。没有新增真实 Keychain、最低环境、真机、远端 CI 或网络成功结果。

## 完整钱包业务与 actor 事务（2026-10-27，阶段未验收）

- `WalletDocument` 解析完整 Go WalletData，包含 name / version / scrypt / accounts / identities / extra，保留未知根字段和 scrypt 扩展。校验重复地址/身份、重复非空标签、多个默认项和无效加密元数据。无显式默认时查询选择首项，并按有效默认项阻止删除，保留导入原始 flags。
- `WalletRepository` 提供 create / open / import / remove，同一仓库对每个 wallet ID 返回同一 Wallet actor。仓库操作和钱包变更分别排队，跨 KDF / Keychain await 保持排他提交；失败保留原内存和旧快照。提交后取消按实际成功返回，不让内存滞后。删除成功后旧会话报 walletClosed。
- 每个存储 namespace / Keychain service 应只有一个 repository 所有者。独立 repository 或其他进程并发写入需要外部排他；当前没有 Keychain 跨进程 CAS，不将普通 revision 检查冒充原子事务。重新打开可使用新 repository，但不能与旧所有者同时变更同一钱包。
- `WalletImportPasswords` 仅作为临时调用参数，镜像隐藏密码，仓库和钱包不保存它。不传密码时只验证结构与密钥元数据（Go OpenWallet 同等能力）；提供密码时要求完整账户/控制者集合并逐项解密绑定后才写入。不能把不带密码的解析称为认证过密文。
- 钱包提供账户/身份生成、WIF 导入、标签/默认/lock/方案更新、查询与删除、身份替换、账户改密、临时解密和签名。同步模型构造与加密原语继续 sync throws，钱包服务以 async throws / actor 边界暴露，重型 KDF 经串行 worker 执行。
- 批量账户导入全部成功后只提交一次快照；失败不会部分导入。按目标 scrypt 重加密，非空重复标签使用 _1、_2 递增，重复地址沿用 Go 的不新增语义。选定账户导出返回 Go 兼容加密 JSON，可改变 scrypt，不写 wallet.dat。
- 自动持久化替代 Go 手动 Save；调用方可先在 WalletDocument 上准备值，再显式 create/import。Go path 参数改为独立 wallet ID 和 storage/service；文件导入/导出由调用方处理 Data。底层值模型复制替代 Go Clone 的可变别名。
- `wallet.json` 由既有全部 19 条 account / identity 数据组合，新增一个明确标记的未知大数边界。真实 Go OpenWallet 验证账户和身份控制者解密；Swift 导入、持久化、重开、导出和签名后，Go 再接受 13 条原生及 6 条扩展完整记录。测试内存 storage 只用于业务故障注入，不能作为 Keychain 成功证据。
- 定向测试覆盖 50 次并发变更 revision=50、同仓库会话复用、未知字段、默认与标签一致性、写入失败、错误密码、批量原子性、取消、失效会话及账户/身份工厂。
- `bash Tools/verify-wallet.sh` 完整执行退出码 0。主包 75 项报告（74 项实际通过、1 项真实 Keychain 默认跳过），扩展包 14 项通过；Go 接受 19 条完整钱包往返和签名；两个当前 Xcode generic iOS Simulator 构建通过。日志 `.tools/stage3-wallet-gate.log`。CI 在已有完整回归后使用 `--verify-outputs` 核对钱包实际输出，不重复运行全部 KDF。
- 钱包阶段共 82 个声明，目前 81 个业务声明有映射，累计 253 / 770；utils.IsFileExist 的平台替代映射仍 pending。真实 Keychain 仍缺少可运行的 entitled 宿主结果，阶段 3 不因此标记验收通过。最低 Swift 6.1 / iOS 16 运行、真机、远端 CI、网络均未新增验证。
