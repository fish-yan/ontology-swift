# 阶段 4：交易与脚本（进行中）

已完成不可变交易草稿、标准线格式信封、部署载荷、基础 NeoVM 编码器和单签/多签服务。完整类型化参数、有限模式 Payload 解析和全阶段审计仍待完成，阶段 4 尚未验收。结构解析与完整签名授权使用不同类型。

## 草稿与信封

- `OntClient.TransactionDraft` 保存 nonce、gas price/limit、payer、ExtraSigners 和类型化 payload。NeoVM/WASM invoke 与 deploy 共用标准头；version 固定 0。`invokeNeo` 默认使用系统随机 nonce，固定输入允许显式传入 nonce。
- `settingSignerAddresses` 按输入顺序保留第一个 payer，并去重其余地址，最多 15 个 ExtraSigners。构造器拒绝原始重复项；`settingPayer` 返回新草稿并拒绝与 ExtraSigners 重复，不产生 Go 废弃 setter 可生成的无效交易。
- 草稿字段和 unsignedBytes 不可变。修改必须构造新草稿，不能通过修改字段保留原签名。SignedTransaction 绑定签名与固定草稿，不允许保留旧签名编辑原交易。
- `TransactionEnvelope` 保存草稿和 `RawTransactionWitness` 的 invocation/verification 原始字节，只保证帧格式与上限。它不验证 witness 程序、签名或完整授权；尚未映射 Go GetMutableTx/GetTxData 的完整语义。
- 完整标准交易最多 1 MiB、16 个 witnesses，复制脚本前先检查剩余预算。解析拒绝非规范 VarUint、截断和尾随字节。Ethereum 不走标准草稿路径，显式返回 separate-semantics 错误；已有 RawTransaction 的 opaque EIP155 路径保持独立，不扩展为完整 EVM SDK。
- 普通 hash 是 double SHA256(unsigned)。`signingHash(chainID:)` 对照 core SigHashForChain：chain 0 等于交易 hash；其他链为 sha256(sha256(unsigned) || UInt32LE(chainID))。这里是协议原语，不代表 Layer2 客户端/证明已完成。

## 部署与基础脚本

- `OntCore.ContractDeployment` 保留 VM flags 0/1/3 和原始代码；Neo/legacy Neo code 最多 1 MiB，WASM 最多 512 KiB。代码地址由成熟 HASH160 原语计算。
- Go string 能包含无效 UTF-8，因此 DeploymentMetadata 保存原始 Data，并提供 String 构造便利接口。name/version/author/email 最多 252 字节，description 最多 65536 字节。不会用替换字符破坏字节往返。
- `decodeRPCResult` 对应 utils.GetSmartContract 的 JSON hex 结果，null/空串返回 nil。Swift 明确拒绝尾随部署数据，修复 Go helper 未检查 EOF 的遗漏。
- `NeoScriptBuilder` 的 parameters / program 模式保留上游两套编码器差异：参数整数 16 编为 01 10，而程序模式用 PUSH16；长度 75 在参数模式用 PUSHDATA1，在程序模式用直接 PUSHBYTES75。其余边界同样由固定向量对照。
- 程序模式空 PushBytes 返回类型化错误，替代 Go ProgramBuilder 的 panic；参数模式空字节串保持合法 PUSH0。所有 append 在错误时保留原状态，不实现 VM 执行器。

## 当前验证

`transaction-draft.json` 来自锁定 SDK / core 版本：8 个交易、42 个脚本记录。覆盖空 invoke、SetPayer、重复输入去重、最多 16 个声明地址、WASM、三种部署 flags、非 UTF-8 元数据、最大 UInt32/UInt64 字段，以及 chain ID 0/1/UInt32.max。

脚本包含 0/1/74/75/76/255/256/65535/65536 字节边界、负数/小整数/大整数，以及原 Go program_test.go TestProgramBuilder_PushBytes 的全部 0…19999 范围。固定输入明确标记为原测试范围或新增派生边界，不重新采样随机签名。

Swift 实际输出交给 Go 完整字段比较，并由 Go TransactionFromRawBytes 重新解析确认 hash。最终 4 项增量测试与 8+42 实际结果通过。覆盖新增 4 个 SDK 声明，累计 258 / 770；其余 SDK 范围保持 pending。

完整主包回归报告 80 项（79 项实际通过、1 项真实 Keychain 在普通宿主默认跳过），当前 Xcode generic iOS Simulator 构建通过。完整日志 `.tools/stage4-draft-gate.log`；最终补充 SetPayer / 原始重复 signer 输入后，定向回归 `.tools/stage4-draft-final-tests.log` 与 Go 复核 `.tools/stage4-draft-output-gate.log` 再次通过。没有新增真机、最低环境、节点或广播结果。

```sh
bash Tools/verify-transaction-drafts.sh
```

CI 复用阶段 3 的完整回归生成实际输出，再调用 `--verify-outputs`；该模式不单独产生测试结果，不替代完整运行。阶段 3 的源码哈希报告是验收时的历史快照，后续交易 API 增量由本阶段门禁和未来统一门禁核对。

## 后续工作

原生/NeoVM/WASM 类型化参数、有限模式 Payload 解析、接口阶段归属复核与完整阶段验收。后续网络、合约、凭证及 Layer2 保留原计划范围。

## 不可变签名与外部签名器

- `VerificationProgram` 解析标准 CHECKSIG / CHECKMULTISIG，不执行任意 VM 程序。保留导入的非最短 push 编码与公钥顺序；地址按 Go 的公钥规范化和多签排序规则计算。Ethereum 单签保留特殊地址规则。
- `TransactionWitness` 只保证结构；`PartiallySignedTransaction` 验证全部现有签名，允许缺少门限成员或声明组；`SignedTransaction` 要求每组满足门限且 payer / ExtraSigners 均完成授权。解析未签名数据或部分签名请使用相应较低层类型。
- 单签、多账户签名与多签组都使用 `TransactionSigner`，不读取私钥。`addingSignature` 等待外部签名器后重新检查取消，并验证返回的方案、公钥和当前签名 hash；失败丢弃结果，原值不变。已签名成员重复调用不会再次调用签名器。
- `signAll` 与 Go SignAllToTransaction 对应，先固定完整 payer / ExtraSigners 再签名。`addingSignature` 要求调用方预声明全部签名组，不复制 Go 首签时修改交易的隐式行为。不同多签门限使用不同地址，不能仅以公钥集合识别组。
- 离线合并只接受相同草稿、签名域和声明策略；同一成员的随机签名保留左侧结果，不重复计入门限。不同组、未声明 signer、陈旧 hash 和无效签名均拒绝。序列化不包含签名域，调用方必须显式选择 `.ontology` / `.layer2`，不能根据交易字节猜测。
- `ExtraSignerPolicy.declared` 要求实际签名组与声明集合一致；`.legacy` 不允许 ExtraSigners，要求 payer 签名但允许额外签名组。账本是否激活 ExtraSigners 由调用方提供，SDK 不从离线数据推断。
- 完整授权只描述密码学验证，不代表 VM 执行、gas / nonce 检查、节点接纳或广播结果。GetTxData / GetMutableTx 等更宽入口仍保持 pending，不能用严格 SignedTransaction 替代其未签名及 opaque EIP155 语义。

`transaction-signing.json` 明确标记为派生固定输入，复用 cryptography.json 的全部 76 个密钥 / 方案组合，并补充 P256 固定测试私钥：25 个密钥、169 个交易记录。主链及 Layer2 各验证全部方案，包含多账户、payer + 多签组、混合 P256/P224/SM2、2/3、16/16、不同门限同成员、非最短脚本、部分签名及非法尾随签名。随机 EC/SM2 签名只由显式 `-output` 导出；正常校验不重新采样。

Go 主链验证调用实际 `validation.VerifyTransaction`；Layer2 调用 Go core 的链域验签并核对声明集合。Swift 反向输出还逐项绑定每个签名的方案、公钥、顺序、组门限和全部导入字节，避免只依赖 Go 对前 m 个签名的宽松检查。106 个原生及 60 个扩展的有效 Swift 结果均交回 Go，另有 3 个非法或部分场景。

```sh
bash Tools/verify-transaction-signing.sh
```

该增量门禁运行主包及扩展完整测试、固定 Go 数据校验、实际 Swift 签名反验、格式检查及两个当前工具链的 generic iOS Simulator 构建；CI 复用阶段 3 全量测试输出后执行 `--verify-outputs`。没有节点广播、真机或 iOS 16 runtime 验证。新增三个签名 API 映射后累计 261 / 770；其余阶段范围保持不变。
