# 阶段 4 验收审计

2026-10-27，`Tools/verify-stage4.sh` 完整成功，阶段 4 当前工具链本机验收通过。本文件核对用户计划的交易与脚本范围；后续服务仍按原计划执行。全项目最终发布还要求 Swift 6.1、iOS 16 runtime、真机及网络验证，不能用当前工具链/模拟器结果替代。

## 计划要求与证据入口

| 要求 | 实现 | 核验证据 |
| --- | --- | --- |
| 构造与解析、单签、多签、付款人 | TransactionDraft / TransactionDocument / PartiallySignedTransaction / SignedTransaction | transaction-draft.json、transaction-signing.json、transaction-documents.json；实际 Swift 字节/hash/签名交回 Go |
| ExtraSigners 在签名前固定，区分多账户和多签地址 | settingSignerAddresses、signAll、VerificationProgram；不可变草稿/域/策略 | declared / legacy、payer + 多签、同成员不同 m、多账户、合并、未声明组及 stale hash 固定场景 |
| 外部 TransactionSigner，不要求私钥导出 | async signer metadata/sign、返回结果验签与取消 | 恶意公钥/方案、重复调用、await 中取消、并行分支合并测试 |
| 原生/NeoVM/WASM 参数与部署 | ContractScript、NeoVMParameter / WasmVMParameter、ContractDeployment | 22 个参数场景、I128 越界、原 Go TestUnexportFields；三种 deploy flags、元数据原始字节、程序/参数编码边界 |
| 有限模式 Payload 解析 | NativeTransferPayload / NativeTransferEvent；检查固定语法，不执行 VM | 81 个 payload/交易 + 17 个通知；截断、错误 opcode/count/SYSCALL、精度和负数边界 |
| 签名后修改规则 | replacingDraft 丢弃旧 witness；合并必须同 draft/domain/policy | 不可变已签名值及原值不变、去重、缺少签名、签名后字段变化测试 |
| 全部现有交易 helper，包含 SDK 可读取的 EIP155 | TransactionDocument / BlockDocument / LegacyEthereumTransaction | 180 个标准交易、8 个块、32 个冻结 Ethereum 场景；原字节、Go 规范化、sender、hash、字段和恢复位核对 |
| Swift 风格与并发 | 同步纯编解码、async signer、Sendable；不整体 MainActor，不要求导出私钥 | Swift 6 完整编译、格式检查；Swift 6.1+ / iOS 16 声明保持不变 |
| 不隐式广播、修复非法输入 | 纯构造/解析无网络；未实现网络发送单独 pending | 源码无节点请求；已知 Go 遗漏逐项记录于 COMPATIBILITY.md |
| 复用 Go 测试数据 | 固定来源及原测试名、确定性派生边界、显式冻结签名 | 原始数据、派生数据在每份 fixture.source / record.source 区分；正常验证不重新采样 EC/SM2 签名 |

当前 Xcode 的主包/扩展完整测试、两个 generic iOS Simulator 构建、Go AST 清单重生成、所有前置阶段 Go 互通与真实 Keychain 运行都包含在统一门禁。阶段 4 的 20 个原生测试额外在 iOS App 宿主运行，连同 8 个 Keychain/钱包测试要求零失败、零跳过。OpenSSL 扩展算法有主机运行及 iOS 构建证据，不将其描述为真机或独立 iOS 扩展测试已运行。

## 八项文件级误归类

初始 Go 清单按文件猜测，ont_sdk.go 混合了离线交易、钱包、网络、凭证及 Layer2。对照函数体作如下审计，机器清单见 stage4-api-responsibilities.json。

| 声明 | 归属 | 当前结论 |
| --- | --- | --- |
| OntologySdk / NewOntologySdk | 5：ClientMgr 与合约服务聚合 | pending，不能用离线 codec 或空聚合模块代替实现 |
| Layer2Sdk / NewLayer2Sdk | 9：Layer2ClientMgr 聚合 | pending，不能把 chain 1 签名 hash 当作完整 Layer2 |
| OntologySdk.CreateWallet / OpenWallet | 3：NewWallet / OpenWallet 代理 | 映射 WalletRepository，补查 Go SDK 代理创建、重复创建、保存后打开及 missing 输入；Swift 以 Keychain ID 取代文件路径 |
| OntologySdk.SetCredContractAddress | 8：Credential 服务配置 | pending，不能用 Address(hex:) 代替完整配置行为 |
| OntologySdk.SendTransaction | 5：ClientMgr 广播代理 | pending，不能用序列化当作广播 |

钱包两个代理没有新增独立算法；沿用已验收的 Keychain 原子 create/open、错误及会话所有权规则。Go CreateWallet 在 Save 前不写文件，Swift create 即保存完整初始快照，这是原计划存储规则的明确替换。历史阶段 3 的 82 项报告保留，当前审计补齐代理后为 84 项。其他六项只更正阶段，保持 pending，全部 770 个声明及 46 个上游测试仍保留，总覆盖为 279/770。

## 明确的验证边界

- 结构解析和验签分开：TransactionDocument 接受结构正确的部分/无效签名字节；SignedTransaction 检查全部签名及授权。
- EIP155 零链及 Homestead：原 core NewPragueSigner(0) panic。对应两个有效结果由同版成熟 go-ethereum EIP155Signer 独立核验；不记作原 SDK 接受。正常八个有效结果由原 core 接受。
- Go 的高版本偏移、错误数组数/系统指令、重复签名门限、V1 截断、空 push panic、EIP 重编码错误等差异保留实测记录，不靠放宽断言获得一致。
- 构造、参数编码、header/交易读取和 sender recovery 不证明交易会被节点接纳，不认证共识，不执行 NeoVM/WASM/EVM。
- 尚无真机、最低 iOS 16 runtime 或节点广播结果；这些仍是最终发布要求。当前宿主测试框架最低版本由 Xcode 自带框架决定，不改变 SDK 的最低系统声明。
