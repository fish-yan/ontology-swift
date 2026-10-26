# 阶段 6：ONT ID 与原生扩展

状态：进行中。已完成九类只读查询、十一种基础写入和十二种控制者/恢复组交易布局，不能据此验收整个阶段。

## 已实现的查询增量

`OntologySDK.ontID` 与 `NativeContract.ontID` 返回不可变、Sendable 的 `ONTIDContract`。通过 `ONTIDQuery` 明确选择公钥 JSON、属性 JSON、属性二进制、按键属性、服务、密钥状态、控制者 JSON、文档 JSON 和旧版 DDO 查询。

`queryDraft` 同步构造零 Gas 预执行交易，不签名、不广播。`query` 使用节点预执行并返回原始 `Data`；`queryJSON` 是显式的无损 JSON 解码入口。身份和选择器使用 Data，保留 Go string 可携带的非 UTF-8 字节。调用方可使用 `Data(identity.utf8)`。密钥索引保留 Go 64 位 int 边界；不会把负索引截断为无符号整数。

```swift
import OntSDK

let sdk = try OntologySDK(rpcEndpoint: endpoint)
let identityBytes = Data(identity.utf8)
let document = try await sdk.ontID.queryJSON(.document(identity: identityBytes))
let attribute = try await sdk.ontID.query(.attribute(identity: identityBytes, key: Data("1".utf8)))
let state = try await sdk.ontID.keyState(identity: identityBytes, index: 1)
```

密钥状态的字符串入口严格检查 UTF-8，并保留未知状态文本；需要原始字节时使用 `.keyState` 查询。返回的数据由所选节点提供，不构成链共识或身份证明。

## Go 数据与验证

`Tests/OntMigrationTests/Fixtures/ontid-queries.json` 固定 Go SDK 7be3a87 的真实公共查询结果。`Tools/GoFixtures/ontidqueries` 在本地 httptest 中捕获 SDK 实际提交的交易，将随机 nonce 规范为 77，不连接链、不使用钱包、不生成签名。

- 原测试数据：`native_contract_test.go:TestOntId` 的属性选择器 `1`。
- 导出数据：用 `CreateID` 和固定 nonce 字节 `ont-sdk-stage6-query` 替代原测试随机创建的身份，再调用九个实际公共查询接口。
- 新增边界：空/非 UTF-8 身份、中文/NUL/emoji 选择器、Int64 两端、空/二进制/大整数 JSON 结果、奇数 Hex、数组、缺失/null 结果、VM fault。

243 组向量逐项比较完整无签名交易字节、是否接受及返回原始字节。Go 接受 135 组，其中 27 组忽略 VM fault；Swift 接受 108 组并拒绝这些 fault。Go 缺少 Result 时的 27 次 panic 已记录，Swift 明确抛错。Go ToString 允许非 UTF-8 字节，Swift 原始查询保留字节，字符串便捷入口则报 invalidUTF8。

执行 `bash Tools/verify-ontid-queries.sh` 可重建 Go 确定性期待、比对冻结 fixture、运行三项 Swift 测试、将新鲜 Swift 结果交给 Go 反验并检查格式。验证输出使用每轮独立目录，避免复用旧结果。正常验证不重新采样签名。另已执行一次篡改请求字节的负向校验，Go 校验器按预期拒绝。

本机 Xcode 27.1 / Swift 6.4 上三项测试和 243 组双向查询核对通过，OntSDK generic iOS Simulator 构建通过。本增量没有重新运行阶段 0–5 完整门禁；没有 iOS 实际运行、真机、Swift 6.1 或远端 CI 验证。CI 已添加查询增量门禁，但未在远端触发。

## 覆盖与待完成项

首次查询增量新增九个查询和两个协议常量的映射，累计 478/770；随后基础写入增量新增 23 项，基础写入时累计 501/770；控制者/恢复组增量再增加 25 项，当前累计 526/770，阶段 6 为 59/136。Go AST 清单的全部 770 项身份与 46 个原测试条目保留；本增量没有执行原 TestOntId 的节点写入流程。

DDO 文档/Owner 模型、身份权限验证预执行、认证密钥、服务/上下文写入、Auth、GlobalParams、Governance 和阶段 6 完整验收仍待完成。`OntId` 聚合声明保持 pending，直到其全部职责完成；阶段 7–9 不提前开始。

## 基础写入增量

`ONTIDOperation` 统一表达注册、带属性注册、撤销、密钥增删及属性增删。`ONTIDKeyAuthorization.publicKey` / `.index` 选择 Go 对应的授权布局，覆盖十一种实际 native 方法。`ONTIDAttribute` 的字段顺序固定为 Key、ValueType、Value，不使用 Swift reflection。字节字段保留 NUL、非 UTF-8、重复/空属性及空的新密钥输入；与 Go 相同，构造成功不代表参数会通过链上合约执行。

同步 `transactionDraft(for:gasPrice:gasLimit:nonce:)` 不使用钱包或网络。异步 `invoke` 明确签名并广播一次，可传入 `TransactionSigner` 及独立付款人；nil payer 使用首个 signer。签名层统一去重并在首次签名前固定 payer/ExtraSigners，保留节点的 Ontology/Layer2 签名域。授权参数与交易见证是两个独立维度，当前身份链上策略仍由合约检查。

```swift
let operation = ONTIDOperation.addAttributes(
    identity: Data(identity.utf8),
    attributes: [ONTIDAttribute(key: Data("1".utf8), valueType: Data("3".utf8), value: Data("2".utf8))],
    authorization: .index(1))
let draft = try sdk.ontID.transactionDraft(for: operation, gasPrice: 500, gasLimit: 20000)
// 需要发送时显式调用；signer 只需符合 TransactionSigner。
let hash = try await sdk.ontID.invoke(
    operation, gasPrice: 500, gasLimit: 20000, signers: [signer], payer: payer)
```

`ontid-operations.json` 和 `Tools/GoFixtures/ontidoperations` 记录 132 组确定性构造数据：十一种布局 × 三类输入 × 四种付款人/签名域配置。原数据复用 TestOntId 的属性三元组与 ont_sdk_test.go 公开测试密钥；随机身份替换为 CreateID 固定输入。新增空/二进制参数、重复属性、UInt32 端点、付款人去重与 Layer2 域。Go exporter 调用实际公开构造器和 SetSignerAddresses，不执行会产生随机签名的 Go 发送包装器；包装器的地址顺序由 SignAllToTransaction 源码核对。

`bash Tools/verify-ontid-operations.sh` 同时复核冻结的 243 组查询及 132 组写入数据，运行六项 Swift 测试，再由 Go 验证新鲜结果。132 笔 Swift 签名交易共含 198 个见证签名，Go 检查完整无签名字节、交易哈希、见证数量/公钥/顺序及对应签名域下的密码学签名；Ontology 域额外调用核心 VerifyTransaction。Layer2 域使用核心签名验证及固定前像检查，不冒充链上 Layer2 节点验收。

当前 Xcode 27.1 / Swift 6.4 的本机增量门禁、iOS generic Simulator 构建及独立 AST 清单重建通过；篡改一个真实签名字节时 Go 按预期拒绝。六项测试还检查无私钥导出接口的 actor signer、重复账户只签名一次、空签名集/签名失败/取消不广播、编码限额、超时保留 hash 且不重试。CI 已改用合并后的增量门禁，远端未运行。本次仍未重新执行阶段 0–5 完整门禁、阶段 6 iOS 宿主运行、iOS 16、Swift 6.1 或真机验证。

## 控制者与恢复组增量

新增 `ONTIDGroup`、递归的 `ONTIDGroupMember` 及 `ONTIDParticipant`。前者表达嵌套组成员和 UInt64 阈值，后者表达合约内的身份/UInt32 密钥索引；它们与 `TransactionSigner` 账户见证分别建模。Group 成员数、阈值、participant 数和索引使用 `VarBytes(NeoInteger)`，身份及子组使用普通 VarBytes 长度，不混用普通 VarUint。

`ONTIDOperation` 新增注册/撤销控制者身份、移除控制者、设置/更新/移除恢复组、由控制者/恢复者增删密钥，以及由控制者增删属性，共十二种 native 布局。继续使用 `transactionDraft` 与显式 `invoke`，无需导出任何 signer 私钥。多账户签名保持付款人和成员账户的稳定顺序；重复账户不会重复见证，也不会变成多签地址。

```swift
let group = ONTIDGroup(
    members: [.identity(Data(controllerID.utf8)), .group(nestedGroup)], threshold: 1)
let participants = [ONTIDParticipant(identity: Data(controllerID.utf8), keyIndex: 1)]
let operation = ONTIDOperation.registerWithController(
    identity: Data(identity.utf8), controller: group, participants: participants)
let hash = try await sdk.ontID.invoke(
    operation, gasPrice: 500, gasLimit: 20000, signers: controllerAccounts, payer: payer)
```

`ontid-groups.json` 复用锁定的 Ontology core `smartcontract/service/native/ontid/group_test.go:TestDeserializeGroup` 中原始身份、嵌套组及原始 Hex；Go exporter 断言原 Hex 一致。属性三元组与账户密钥沿用前述原 SDK 数据。新增 12 组 Group 向量、4 组 participant 向量和 144 组交易（十二种方法 × 三类输入 × 四种账户/签名域配置）。编码边界包括成员数 127/128/253、UInt64 最大阈值、UInt32 最大索引、深度 7/8/9、空组、二进制及重复 participant。

资源限制复用 `ContractParameterLimits` 的字节、深度和元素数；越界与非法组身份抛错，不 panic、不广播。保留 Go SerializeGroup 的身份验证规则：数字 Base58 转换忽略前导 `1`，并不强制版本字节 0x41；相应向量单独记录。钱包的严格 `IdentityID` 行为不改变。Participant 按 Go 直接编码原始身份字节。编码器不执行链上成员存在性、授权或阈值检查；Go 允许序列化的达到或超过 core 解码器 depth == 8 拒绝层级的组，也可按配置序列化，这不意味着链上会接受。

### 修复 Go 遗漏的控制者密钥索引

SDK 的 `NewRemoveKeyByControllerTransaction` 将 `publicKeyIndex` 定义为未导出字段，core 反射构造器明确跳过不可 Interface 的字段，因此原交易缺少索引。core `ontid/controller.go:removeKeyByController` 在身份之后调用 DecodeVarUint 读取该索引。Swift 使用明确的 `UInt32 index`，将其放在身份与序列化 participants 之间。

相关 12 组 fixture 同时保留 `originalGoUnsignedHex` 和修正后的预期交易；修正预期由 Go 公开 native 构造器使用有序、导出、UInt32 索引字段生成。测试确认旧字节与新字节不同，并只对修正后的前像签名。这里不复制 Go 缺失参数的错误，也不把修正路径冒充为原包装器输出。

### 本机验证

更新后的 `bash Tools/verify-ontid-operations.sh` 运行全部九项 ONT ID 测试，复核 243 组查询、132 组基础交易、144 组组交易及 16 组独立编码向量。Go 本轮验证 276 笔 Swift 新交易共 522 个见证签名，其中新增组交易 144 笔、324 个签名。多账户、独立付款人、重复账户和 Layer2 域全部通过。篡改组交易中的一个签名字节时 Go 正确拒绝。

当前 Xcode 27.1 / Swift 6.4 的 iOS generic Simulator 构建、全部自有 Swift 格式检查和独立 AST 清单重建通过。所有既有接口映射、770 个原声明身份及 46 个原测试条目保留。没有实际运行链上控制者/恢复权限检查、阶段 6 iOS 宿主、真机、iOS 16、Swift 6.1、远端 CI 或完整阶段 0–5 门禁；阶段 6 保持未验收。
