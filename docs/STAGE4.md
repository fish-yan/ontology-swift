# 阶段 4：交易与脚本（当前工具链本机验收通过）

已完成不可变交易草稿、标准线格式信封、部署载荷、基础 NeoVM 编码器和单签/多签服务。类型化 NeoVM/原生/WASM 参数已完成；有限模式转账 Payload / 事件解析已完成；标准/legacy EIP155 交易 helper、统一职责审计和本机验收已通过；最低工具链/运行环境及真机仍属最终发布验证。结构解析与完整签名授权使用不同类型。

## 草稿与信封

- `OntClient.TransactionDraft` 保存 nonce、gas price/limit、payer、ExtraSigners 和类型化 payload。NeoVM/WASM invoke 与 deploy 共用标准头；version 固定 0。`invokeNeo` 默认使用系统随机 nonce，固定输入允许显式传入 nonce。
- `settingSignerAddresses` 按输入顺序保留第一个 payer，并去重其余地址，最多 15 个 ExtraSigners。构造器拒绝原始重复项；`settingPayer` 返回新草稿并拒绝与 ExtraSigners 重复，不产生 Go 废弃 setter 可生成的无效交易。
- 草稿字段和 unsignedBytes 不可变。修改必须构造新草稿，不能通过修改字段保留原签名。SignedTransaction 绑定签名与固定草稿，不允许保留旧签名编辑原交易。
- `TransactionEnvelope` 保存草稿和 `RawTransactionWitness` 的 invocation/verification 原始字节，只保证帧格式与上限。它不验证 witness 程序、签名或完整授权。较高层 TransactionDocument 补齐 Go helper 对 witness 结构的检查。
- 完整标准交易最多 1 MiB、16 个 witnesses，复制脚本前先检查剩余预算。解析拒绝非规范 VarUint、截断和尾随字节。Ethereum 不走标准草稿路径，显式返回 separate-semantics 错误；已有 RawTransaction 的 opaque EIP155 路径保持独立；较高层 LegacyEthereumTransaction 校验 Go 接受的 legacy 路径，不扩展为完整 EVM SDK。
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

接口阶段归属复核与完整阶段验收。后续网络、合约、凭证及 Layer2 保留原计划范围。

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


## 类型化合约参数

`OntContracts` 提供 `NeoVMParameter` 与 `WasmVMParameter`，通过 `OntSDK` 聚合导出。`ContractScript` 同步编码，`TransactionDraft.invokeNeo(contract:parameters:...)`、`invokeNative`、`invokeWasm` 返回未签名草稿，不连接节点。BigInt 继续使用已锁定依赖，不增加加密实现。

- NeoVM 支持 Bool、BigInt、Data、String、Address、Hash256、数组及有序结构体字段。参数倒序入栈，数组再写数量 / PACK；结构体逐字段写入 NEWSTRUCT / ALTSTACK / APPEND 指令。Swift 显式提供字段顺序，不使用 Mirror 推断线格式，也不编码 Go 未导出的字段。
- 原生调用附加 method、地址、版本及 Ontology.Native.Invoke SYSCALL。保留 SDK 对空参数列表补一个空字节串的行为；底层空参数编码与原生 SDK wrapper 因而有意不同。
- WASM 按输入顺序编码，普通整数为范围 `-2^127 ... 2^127-1` 内的固定 16 字节小端补码；`.byte` 单独占一个字节，Bool 占 0/1 一个字节。Data / String 使用 VarBytes，Address / Hash256 使用原始线字节；数组带 VarUint 数量。
- WASM method 是首个 ABI 参数，整体为地址 + VarBytes(args)。method 使用 Data 保留 Go string 可能包含的非 UTF-8 字节；文字方法名由调用方以 UTF-8 转换。嵌套、值数量和输出字节均受 `ContractParameterLimits` 限制，默认 64 层 / 65536 个值 / 1 MiB，可进一步收紧；深度不允许超过 128，避免递归栈失控。
- 所有编码在局部值上完成；失败不产生部分交易。任意 WASM bytes 不包含类型标签，不能据此推断原参数类型；后续有限模式解析不会承诺通用反编译或执行。

`contract-parameters.json` 有 22 条确定性向量，标明原始测试与新增边界。包含锁定 core 的 `TestUnexportFields` 原始 aaa/123 数据、所有 Go scalar 编码、嵌套结构体/数组、UInt64.max、I128 两端、空参数、非 UTF-8 方法及 VarBytes 长度边界，另有两个 I128 越界输入。Go 对照脚本、SDK 工厂构造的 unsigned bytes 和 hash，Swift 的实际结果反向逐字段核对。

```sh
bash Tools/verify-contract-parameters.sh
```

门禁复用签名完整回归和两个 iOS 构建，另核对确定性参数向量和重新生成的 Go AST 清单。三个通用离线调用工厂按其职责归入阶段 4；原生业务、NeoVM/WASM 网络调用及部署服务保留后续阶段，不调整总计 770 个声明。当前累计 264 / 770。


## 有限模式转账解析与事件

`NativeTransferPayload` 严格识别 SDK 的 `transfer`、`transferFrom`、`transferV2`、`transferFromV2` 四种构造模式。`format: .v1/.v2` 对应原 Go 的两组入口；不传 format 可识别两组。原始 script 和完整序列化交易分别提供初始化入口。

- 解析逐条检查结构体 NEWSTRUCT / ALTSTACK / APPEND、委托转账的嵌套状态、PACK 数量、方法、地址、版本、SYSCALL 名称及 EOF。只允许至多两层固定结构，不执行任意 opcode、不猜测其他合约方法。
- V1 金额必须属于 UInt64，V2 保留有符号 BigInt；负 V2 字面量可以读取，但这不代表原生合约接受负数转账。公开结果包含 method、contract、version、typed Address / amount / optional sender，asset 使用 OntCore 已有 NativeAsset；未知合约保留地址、asset 为 nil。
- 多转账结果按脚本顺序提供，与 Go ParsePayload 的输出一致，因此相对构造时的 packed 输入列表倒序；不将此顺序描述为 VM 执行顺序。空 packed 列表能识别为空结果，Go helper 会错误读取地址并失败。
- NativePayloadLimits 约束输入、条数及整数长度，默认 1 MiB / 4096 / 4096 字节。非最短但合法的 PUSHDATA 形式可读取；资源错误、截断和错误 opcode 返回错误。
- 完整交易入口先检查 TransactionEnvelope 及每个 TransactionWitnessLayout，包含 public-key 程序与 invocation push 结构；不要求签名字节有效或齐全。此语义对齐 Go GetSig，避免把结构解析误当成验签；实际授权仍使用 SignedTransaction。默认 CryptoContext 可以由调用方显式扩展以读取额外曲线。
- `NativeTransferEvent` 使用 JSONValue / JSONNumber 保留数字词法，不经过 Double。V1 要求四个字段和 UInt64 金额；V2 接受四或五个字段，五字段金额按 whole × 10^9 + fraction 组合。两种事件的 function 都是 transfer。保留生产者提供的 from/to 字符串，不隐式认证合约或地址。
- V2 事件使用 BigInt 消除 Go helper 不必要的 Int64 上限，保留负整数字段的 Go 算术语义，拒绝指数/小数 token、字符串金额、错误类型或字段数。JSON 导出使用 Go FuncName/From/To/Amount 字段，实际结果由 Go TransferEvent / TransferEventV2 解码核对。数字位数也可进一步限制。

`native-payload.json` 有 81 个脚本/交易记录和 17 个通知记录。原始固定 script 通过 Go AST 从 TestParsePayload 提取；复用其他原测试的公开私钥、账户/金额和 TestNewOntologySdk 事件数据。网络测试中的固定金额使用确定测试账户替代钱包依赖，明确标为派生输入，不执行其网络部分。

新增边界覆盖四种方法、0/15/16/17 等整数、UInt64.max、宽整数、批量 0/2/15/16/17 条、未知 asset、版本 15/16/255、非最短 push、签名无效但结构正确的 witness、空部分 witness，以及错误结构/数量/SYSCALL 和 V1 溢出。Go 实测结果及错误保存在 fixture；Swift 额外拒绝 Go 忽略的非法脚本，补齐 Go 明确遗漏的合法模式。

```sh
bash Tools/verify-native-payload.sh
```

该门禁复用之前的完整回归、参数/签名反验、两项 generic iOS 构建及 AST 清单核对，另检查 76 个实际 Swift Payload 结果、7 个有效事件及 Go JSON 模型往返。8 个公开声明新增映射，累计 272 / 770。阶段 4 尚未验收，Go GetMutableTx / GetTxData、RPC JSON helper 和完整接口归属审计仍待闭合，网络/合约业务/凭证/Layer2 保留原阶段范围。


## 交易 document、RPC JSON 和 legacy EIP155

`TransactionDocument` 对应 Go 的 GetMutableTx / TransactionFromHexString / GetTransaction。它保留标准草稿、witness layout 和原始字节，不把部分或未验证签名描述为授权。`normalizedSerialization()` 对应 GetTxData 的 witness 重建；`serialized` 保留输入字节。修改使用 `replacingDraft` 返回新无签名 document，自动丢弃旧 witness，不能带旧签名编辑已签名字段。

`BlockDocument` 对应 GetBlock：在 RawBlock 的帧、重复交易及 Merkle root 校验基础上，解析 bookkeeper 公钥和每笔 TransactionDocument，包括 legacy Ethereum sender 检查；不验证共识签名。RPC 入口只接受 JSON hex 字符串，null/空字符串、非法 hex、尾随数据等返回错误，不沿用部署查询的 optional 语义。标准/扩展公钥通过显式 CryptoContext 注入，与签名路径一致。

`LegacyEthereumTransaction` 专门实现 Go core EIP155 包装的 legacy 九字段 RLP，不接收 access-list / dynamic-fee 等 typed 交易。校验 canonical flat RLP、整数前导零、地址长度、nonce ≤ UInt32.max、gas limit ≤ UInt64.max、gas price wei ≤ UInt64.max 且为 10^9 倍数。金额和 chain ID 使用 BigUInt，destination=nil 表示创建；不补充余额、intrinsic gas 或执行检查。

签名恢复调用锁定 swift-secp256k1 的 libsecp256k1 recovery，并由其 normalize API 拒绝 Homestead high-s，不自行实现曲线或椭圆运算。`Signature.recoverEthereumPublicKey` 仅接受 Ethereum r/s/v、32 字节 digest、v=0/1；与普通 Go-compatible Ethereum verify 忽略 recovery byte 的语义分开。

- `hash.hex` 保留 Ontology Hash256 的显示字节序；常规 Ethereum hash 字节可取 `hash.wireBytes`。
- `signatureDigest` 是实际恢复发送者的 digest。未保护 Homestead 使用六字段，EIP155 使用九字段。
- `ontologySigningHash` 保留 Go TransactionFromEIP155 的九字段 hashUnsigned 计算；`signingHash(chainID:)` 对应 Go SigHashForChain 的 EIP 九字段域，和标准草稿的双 SHA256 规则不同。
- 网络 chain ID 校验通过 `expectedEthereumChainID` 显式配置，不复制 Go 可变 CheckChainID 全局开关。
- pinned Go 的 NewPragueSigner 对 chain 0 panic，影响其 chain-zero / Homestead 读取和所有 EIP SigHashForChain(0)。Swift 修复此遗漏。固定向量保留真实 Go panic；该分支由同版 go-ethereum 成熟 EIP155Signer 独立核对，未修改基准源码，不能宣称原 SDK 接受。
- Go GetMutableTx 虽能读取正常 EIP155，但 GetTxData 会返回 wrong transaction payload type；Swift immutable Ethereum document 保留正确重编码结果，明确记录为修复。标准空 invocation push 可以读取，Go 重新构造会 panic；Swift 显式规范化时返回类型化错误，原始 bytes 仍可读取。

`ethereum-transactions.json` 显式冻结 32 个场景的成熟 Go 签名，正常 verifier 不签名或重采样，并独立绑定场景 ID、输入规格、非法变体和固定公钥。10 个有效 Swift 结果中，8 个由原 Ontology core 接受，2 个零链/Homestead 结果由成熟 EIP155Signer 参考核对。覆盖 chain 0/1/58/5851/UInt32.max/大整数、恢复位翻转、创建、极值字段、high-s/零 r/s/错误 v、非法 RLP、typed 交易与尾随数据。

`transaction-documents.json` 复用全部 169 个已冻结签名交易、8 个草稿和原 core 的 3 个标准交易，共 180 条；120 个原生 / 60 个扩展结果的原始字节、Go 规范化和 hash 逐项核对。8 个原始/异常块记录中 5 个有效，另检查不合法 header key；已有 core 的合法 EIP155 块一并经较高层读取。

```sh
bash Tools/verify-transaction-documents.sh
```

门禁复用本阶段完整回归、全部已完成增量的 Go 反验与两种 iOS 构建。新增 5 个 helper 映射后累计 277 / 770。当前还不能把文件级猜测归到阶段 4 的 SDK 聚合/钱包快捷入口、网络广播、凭证设置和 Layer2 facade 视作完成；下一步按实际职责逐项审计，保持完整 SDK 范围和阶段顺序。


## 统一验收结论（2026-10-27）

`Tools/verify-stage4.sh` 完整退出码 0。阶段 0–3 回归、全部阶段 4 Go 正反向验证、当前主包/扩展 iOS generic 构建和 iOS App 宿主 28 项运行通过；其中 20 项为完整原生交易测试，8 项为真实 Keychain/钱包测试，零失败/跳过。主机主包报告 96 项（95 项实际通过，普通宿主 Keychain 默认跳过 1 项），扩展包 16 项实际通过。

职责审计闭合当前阶段 23 项声明，两项钱包纯代理补到已完成的阶段 3，六项服务仍 pending 并归还计划中的阶段 5/8/9；完整 770 项范围及 46 个原 Go 测试没有删除，累计 279 项实现映射。审计见 [STAGE4-AUDIT.md](STAGE4-AUDIT.md)，含来源 SHA256 的历史快照见 validation/stage4-local-acceptance.json，完整日志 `.tools/stage4-acceptance.log`。

本结论接受当前 Xcode 下的本机阶段 4；不声称 Swift 6.1 最低编译器、iOS 16 runtime、真机、共识或节点广播已通过。前述逐增量“尚未验收”段落保留为当时的进展记录，以本统一验收为当前状态。现在可按计划进入阶段 5。


最终原始测试数据复核补充：`TestOntologySdk_TrabsferFrom` 的六段 payloadHex 赋值已通过 AST 原样提取，记录实际 Go 对其中两段中间 transferFrom 脚本的 unexpected EOF，其余四段成功；Swift 决定一致。当前 native-payload.json 为 87 个脚本/交易、17 个通知，有效 Swift 输出 80/7；此前 81/17 为阶段 4 历史验收时的数量，不改写该历史记录。此补充未修改生产解析器。
