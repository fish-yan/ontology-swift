# 阶段 9：Layer2 与发布（进行中）

阶段 8 完整本机验收已通过。本阶段先实现最小 IAVL 证明验证器；区块、区块头、存储键、查询与 SDK 聚合也已实现并通过增量验证（见后文）。当前 21/21 项 Layer2 声明、全库 770/770 项已有映射，阶段 0–9 当前工具链完整技术门禁现已通过，详见 STAGE9-AUDIT.md；最终功能核对和发布验收仍待完成。

## IAVL 存储证明

`import OntLayer2` 后使用不可变 Sendable 的 `Layer2StoreProof`、`IAVLInnerNode`、`IAVLLeaf`。可选包依赖主包，主包不反向依赖 Layer2，最低 iOS 16 和 Swift tools 6.1 保持。

```swift
let proof = try Layer2StoreProof(serialized: proofBytes)
try proof.verify(key: storageKey, value: valueBytes, trustedStateRoot: trustedRootBytes)
let originalWireBytes = try proof.serialized()
```

变量由调用方提供。trustedStateRoot 是原始 32 字节根哈希，不使用 Hash256 的倒序 hex 展示转换；它必须来自调用方信任来源。不能直接把同一节点响应或未经认证区块头中的根当作可信输入。每次验证都重新比较根，不缓存“已认证”状态。

证明 wire 复现 Go SDK `utils/store_proof.go`：uint32 小端路径计数，Int8 height、Int64 小端 size/version，Ontology VarBytes sibling 和叶字段。节点哈希则使用 IAVL v0.14.0 Amino：signed varint 为 Go binary.PutVarint zigzag，byte slice 前缀为 Uvarint，SHA256 哈希。不能用 NeoVM 数字、Ontology VarUint 或普通区块 double-SHA256 代替。

验证先检查完整 range 结构、严格递增叶 key、单侧 sibling、根和中间 subtree 哈希，再验证指定 key 的 SHA256(value)。支持实际 GetWithProof 与多叶 GetRangeWithProof 输入；只有范围根正确而没有指定键/值，不能通过包含验证。缺失键证明不等于成员证明。此入口对应 SDK `VerifyLayer2StoreProof`，不移植数据库、可变树、证明生成或完整 IAVL API。

解码检查每一次读取和结束位置，限制总输入、单个字节串、所有集合累计数量及路径/递归深度（128）。编码在追加前检查累计字节预算，避免程序构造的重复大字段在最终大小检查之前扩大分配。默认沿用主包 DecodingLimits；调用方可降低限制。

## Go 数据与差异

共享 `Packages/ont-layer2/Tests/OntLayer2Tests/Fixtures/layer2-proof.json` 现含 339 组数据。来源为固定 v0.14.0 IAVL 内存树（1/2/3/7/16/63 叶、版本更新、单 key 与不同 limit 范围），实际 Go SDK `VerifyLayer2StoreProof`、原 wrapper 编解码，以及明确标记的篡改/截断/整数极值边界。其中 335 组为固定输入导出或新增边界；另从 `ont_sdk_test.go::TestOntologySdk_VerifyLayer2StoreProof` 的 AST 原样提取 key/value/proof/stateRoot 四个 hex 字面量（record 335），并派生三组错误根/值/key 反例（336–338）。没有执行会打开 wallet.dat 的 Go 测试包 init；原公开 verifier 对原始数据实际执行通过。原 46 项测试索引保留。

Go 有效 143 组，Swift 有效 141 组。两项差异：Go 接受尾随字节；Go 对 Left 非空的 inner node 忽略冗余 Right。Swift 分别拒绝非完整编码和歧义 sibling。原 Go 结果、panic 标记、规范重编码与 Swift 期待结果都保留。其余有效/无效决定一致。截断最后 version 等解码缺陷另由逐前缀拒绝测试覆盖。

`Tools/GoFixtures/layer2proof` 只在内存生成测试树，不读钱包、不连接节点、不使用资产。导出需显式 `-output`，正常 `-verify` 比较冻结数据；新鲜 Swift wire 和决定再由 Go 核对。上游三个证明源文件及许可的 SHA256、完整 Apache-2.0 文本保存在 `ThirdParty/IAVL`，算法适配明确归属 Tendermint。

## 当前验证

`bash Tools/verify-layer2-proof.sh` 通过：3 项实际 Swift 测试、335 组新鲜输出反验、来源和许可、格式及 AST 清单检查。日志 `.tools/stage9-proof-gate.log`，运行目录 `.tools/layer2-proof.Ddar0T`。`ont-layer2` scheme 的 generic iOS Simulator 构建成功，日志 `.tools/stage9-proof-ios-build.log`。首次测试枚举拼写及 iOS scheme 选择失败已修正，失败轮次不作为通过证据。

当前工具链为 Xcode 27.1 / Swift 6.4；本增量没有新增 iOS 宿主运行、Swift 6.1 配套环境、实际 iOS 16、真机、真实节点/资产/共识或远端 CI 通过声明。CI 只加入增量命令，尚未在远端执行。此为证明增量当时的验证边界；剩余映射已在后续增量补齐，完整 0–9 验收及发布审计继续保留。

## 区块、查询与 SDK 聚合增量

当前 Layer2 的 21/21 项公开声明、区块头/区块/响应的 18 个公开字段均有实现与测试映射，完整 SDK 累计 770/770。接口/字段职责保存在 `stage9-api-responsibilities.json`。这不是阶段 9、最终行为一致性或发布验收通过声明。

`Layer2Header` 解析 StateRoot、完整共识字段、Bookkeepers 与 SigData，保留密钥的原始编码并解析为 PublicKey；支持显式 CryptoContext 注入。reader 版本在失败时不前移。所有 EOF/非规范长度检查逐次执行，构造与解析保持输入、字节串、计数及累计编码大小限制。公开 unsignedBytes/serialized 是编码数据，不提供未经 Go API 定义或共识认证的 block hash 承诺。

`Layer2Block` 解码普通和 EIP155 交易，验证重复交易和 Merkle root；`TransactionDocument` 校验交易布局、Ethereum 编码与恢复地址。只读解析不授权普通 witness 或认证共识。RPC hex 解析按照配置的二进制限额计算 JSON 十六进制字符串限额，另有超过 1 MiB hex 的合法区块回归测试，避免通用 JSON 字符串默认值错误拒绝大块。

`Layer2StorageKey.encode(contract:key:)` 使用 `0x05 || contract.wireBytes || key`；无 contract 时原样返回 key。字符串兼容入口严格验证 20 字节地址，修复 Go 忽略非法 hex、奇数长度和过短地址。`Layer2ProofResponse` 保留 Type/Value/Proof/Height 和未知 JSON，null/省略字段采用 Go 零值规则；歧义大小写别名拒绝，修复 Go 最后字段覆盖。Value/Proof 的 hex 延迟到显式解码，Type 和 Height 都不建立信任。

`Layer2Client(node:)` 重用 NodeQuery.block/storeProof，RPC、REST、WebSocket 三种 backend 相同；`block(.height/.hash)` 使用 Layer2 解码，遵守 NodeClient 显式 Ethereum chain ID 策略。查询不会广播，取消在查询前后检查；`verifyStoreProof` 只做本地证明验证。普通 `.sdk.node.block` 仍是主链模型，Layer2 区块应调用 `.layer2.block`。

```swift
import OntSDK
import OntLayer2

let backend = try RPCClient(endpoint: endpoint)
let layer2 = try Layer2SDK(backend: backend, context: cryptoContext)
let block = try await layer2.layer2.block(.height(height))
let key = try Layer2StorageKey.encode(contract: contractAddress, key: originalKey)
let response = try await layer2.layer2.storeProof(key: key)
try response.verify(key: key, trustedStateRoot: independentlyTrustedRoot)
```

示例输入由调用方提供。`Layer2SDK` 用 sdk 属性保留普通钱包、合约和网络服务；初始化无 I/O，默认系统 ID/签名域为 1，拒绝将主链 NodeClient 包装成 Layer2SDK。可通过 `Layer2SDK(sdk:context:limits:)` 保留已有钱包 repository、参数限额和 backend 所有权。构造草稿不广播；签名时显式选择 `.layer2`，再使用 `.sdk.broadcast`。主链域交易被拒绝，失败不自动重试并保留本地 hash。

共享 `layer2-models.json` 包含 186 组头（Go 14 / Swift 13 有效）、183 组块（Go 6 / Swift 5 有效）、21 组 key（Swift 12 合法）、12 组响应（Go 6 / Swift 5 有效）以及 9 类实际 Go 请求（RPC/REST/WS 各三类）。Swift 和 Go 的头/块差异为拒绝尾随字节；响应差异为拒绝歧义别名；非法地址差异单独记录。这些块/查询数据属于固定输入导出或新增边界；原始 Layer2 证明测试单列于 proof fixture。交易与密钥复用之前已冻结的导出数据，不重新生成签名。

`verify-layer2-models.sh` 执行 6 项实际测试及全部 411 组 Swift 新输出 Go 反验；既有 proof 门禁保留其 3 项精确测试，不因新增衔接测试扩大过滤范围。本轮 Go 原方法使用实际本地 HTTP/WS 服务，Swift 网络通过可注入 HTTPTransport/WebSocketConnection 重放，不能据此声称新增 Swift URLSession 真连接已通过。

完整主包回归报告 236（227 实际通过、9 条件跳过），OpenSSL 扩展 21 项实际通过。当前 Xcode `ont-layer2` generic iOS Simulator 构建成功。阶段 0–9 完整门禁、Layer2 宿主及实际 Swift 回环网络、最终 API/原 Go 测试场景审计、所有发布环境检查仍待完成。


## 原始证明数据来源更正

整体验收前的原 Go 测试索引审查发现已有 `TestOntologySdk_VerifyLayer2StoreProof`。此前“没有原始 Layer2 测试”的表述错误，已修正当前工具、fixture 与职责文档并补入原样四个 hex 数据。历史增量验收 JSON 的源码摘要和 335 组执行结果保持原样，作为当时实际证据，不冒充覆盖此新增原样输入。首轮整体门禁 `.tools/stage9-gate.jTkLxV` 因此明确停止、未验收；修正后的 339 组证明已通过独立 Go/Swift 门禁，整体门禁必须从新快照重跑。


## 最新技术验收

修正原始证明来源后，完整阶段 0–9 门禁已通过，含 339 组证明、411 组模型/请求、12 项 Layer2 原生测试（包括 3 项 Foundation 真回环）、180 项 App 宿主测试和 iOS 构建；源码快照及实际 xcresult/peer 日志已复核。详细当前结论以 STAGE9-AUDIT.md 及 validation/stage9-local-acceptance.json 为准。前文增量的 335 组结果、注入网络和宿主 pending 为各历史时点的边界，原证据不改写。

最终公开字段/原 Go 测试场景一致性审计、可编译完整示例、分发清单和所有发布环境仍保留，不将 770/770 映射或本机技术门禁等同于整个任务完成。
