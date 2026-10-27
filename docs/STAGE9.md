# 阶段 9：Layer2 与发布（进行中）

阶段 8 完整本机验收已通过。本阶段先实现最小 IAVL 证明验证器；区块、区块头、存储键、查询、Layer2 SDK 聚合及最终整体/发布验收仍待完成。四项证明声明已有映射，累计 753/770，不以此代替本阶段验收。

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

共享 `Packages/ont-layer2/Tests/OntLayer2Tests/Fixtures/layer2-proof.json` 含 335 组固定输入导出数据。来源为固定 v0.14.0 IAVL 内存树（1/2/3/7/16/63 叶、版本更新、单 key 与不同 limit 范围），实际 Go SDK `VerifyLayer2StoreProof`、原 wrapper 编解码，以及明确标记的篡改/截断/整数极值边界。原 SDK 没有 Layer2 专项测试，不能称这些为原始 Go 测试样例；原 46 项测试索引保留。

Go 有效 142 组，Swift 有效 140 组。两项差异：Go 接受尾随字节；Go 对 Left 非空的 inner node 忽略冗余 Right。Swift 分别拒绝非完整编码和歧义 sibling。原 Go 结果、panic 标记、规范重编码与 Swift 期待结果都保留。其余有效/无效决定一致。截断最后 version 等解码缺陷另由逐前缀拒绝测试覆盖。

`Tools/GoFixtures/layer2proof` 只在内存生成测试树，不读钱包、不连接节点、不使用资产。导出需显式 `-output`，正常 `-verify` 比较冻结数据；新鲜 Swift wire 和决定再由 Go 核对。上游三个证明源文件及许可的 SHA256、完整 Apache-2.0 文本保存在 `ThirdParty/IAVL`，算法适配明确归属 Tendermint。

## 当前验证

`bash Tools/verify-layer2-proof.sh` 通过：3 项实际 Swift 测试、335 组新鲜输出反验、来源和许可、格式及 AST 清单检查。日志 `.tools/stage9-proof-gate.log`，运行目录 `.tools/layer2-proof.Ddar0T`。`ont-layer2` scheme 的 generic iOS Simulator 构建成功，日志 `.tools/stage9-proof-ios-build.log`。首次测试枚举拼写及 iOS scheme 选择失败已修正，失败轮次不作为通过证据。

当前工具链为 Xcode 27.1 / Swift 6.4；本增量没有新增 iOS 宿主运行、Swift 6.1 配套环境、实际 iOS 16、真机、真实节点/资产/共识或远端 CI 通过声明。CI 只加入增量命令，尚未在远端执行。完整 0–9 验收、剩余 17 项 Layer2 映射及发布审计继续保留。
