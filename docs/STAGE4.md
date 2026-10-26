# 阶段 4：交易与脚本（进行中）

当前只完成不可变交易草稿、标准线格式信封、部署载荷和基础 NeoVM 编码器。没有完成单签/多签服务、完整类型化参数和有限模式 Payload 解析，不将可解析的 witness 当成合法签名或授权，也不接受阶段 4 已完成的结论。

## 草稿与信封

- `OntClient.TransactionDraft` 保存 nonce、gas price/limit、payer、ExtraSigners 和类型化 payload。NeoVM/WASM invoke 与 deploy 共用标准头；version 固定 0。`invokeNeo` 默认使用系统随机 nonce，固定输入允许显式传入 nonce。
- `settingSignerAddresses` 按输入顺序保留第一个 payer，并去重其余地址，最多 15 个 ExtraSigners。构造器拒绝原始重复项；`settingPayer` 返回新草稿并拒绝与 ExtraSigners 重复，不产生 Go 废弃 setter 可生成的无效交易。
- 草稿字段和 unsignedBytes 不可变。修改必须构造新草稿，不能通过修改字段保留原签名。后续 SignedTransaction 将绑定签名与固定草稿；目前不提供假定已签名的类型。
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

完整 witness 程序解析和验证、单签/多签/多账户签名、不可变已签名交易、外部 TransactionSigner、签名后修改规则、原生/NeoVM/WASM 类型化参数、有限模式 Payload 解析、接口阶段归属复核与完整阶段验收。后续网络、合约、凭证及 Layer2 保留原计划范围。
