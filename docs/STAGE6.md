# 阶段 6：ONT ID 与原生扩展

状态：当前 Xcode 本机验收通过。136/136 项阶段声明闭合，累计 603/770；完整阶段 0–6 门禁和 78 项真实 iOS 宿主测试通过。发布环境仍待验证，详见 [STAGE6-AUDIT.md](STAGE6-AUDIT.md)。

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

首次查询增量新增九个查询和两个协议常量的映射，累计 478/770；随后基础写入增量新增 23 项，基础写入时累计 501/770；控制者/恢复组增量再增加 25 项，组增量时累计 526/770；认证/服务/权限预执行增量再增加 31 项，认证增量时累计 557/770；DDO/GlobalParams 增量再增加 19 项，当前累计 576/770，阶段 6 为 109/136。Go AST 清单的全部 770 项身份与 46 个原测试条目保留；本增量没有执行原 TestOntId 的节点写入流程。

Auth、Governance、原生聚合/协议常量和 opcode 覆盖审计已在本机完整阶段门禁中闭合；阶段 7–9 与最终发布验证继续按计划实施。`OntId` 聚合声明保持 pending，直到其全部职责完成；阶段 7–9 不提前开始。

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

## 认证、服务、上下文与权限预执行增量

新增 `ONTIDAuthorization` 区分索引、控制者 participants、恢复组 participants。`ONTIDOperation.addAuthenticationKey` 的新密钥与控制者是嵌套结构体；`setAuthenticationKey` 和 `removeAuthenticationKey` 使用目标索引，随后编码授权参数。三种操作各有三种授权布局，另加服务增删改、上下文增删，共十四种 native 布局。

`ONTIDService` 保留原始 ID、type、endpoint 字节；上下文是有序 `[Data]`，不自动去重或当 URL 规范化。`ontid-services.json` 复用锁定 core `CaseAuthentication` 的 1/1 索引、`CaseService` 的 someService/sss/http;;s;s;s;;s 和 `CaseContext` 含重复项的原 URL 列表；身份改用固定 CreateID 输入，账户继续用公开测试密钥。新增空/二进制数据、UInt32/UInt64 两端、重复参与者、独立付款人和 Layer2 域。168 组交易由实际 Go 公共构造器导出，以下方法名修复除外。

### 修复 SetAuthKey 的方法名

三个 Go NewSetAuthKey...Transaction 方法使用 addNewAuthKey... 方法名，但核心合约 init.go 分别注册 setAuthKey、setAuthKeyByController、setAuthKeyByRecovery，authentication.go 使用对应索引参数解码。Swift 明确使用 setAuthKey...；36 组 fixture 同时保留原始错误前像和由 Go 公开 native 构造器生成的修正前像。原包装器输出不作为正确协议期待。

### 权限预执行

`ONTIDVerification.signature(identity:keyIndex:)` 保留 UInt64 索引，并要求恰好一个 signer；`.controller(identity:participants:)` 允许多个账户或显式空签名数组，与 Go 一致。`verificationDraft` 只构造零 Gas 草稿；异步 `verify` 签名后提交 preExecute=true，不广播。与 Go ResultItem.ToBool 一致，仅标量 `01` 为 true，任意其他标量（包括非 Hex 文本）为 false；数组返回类型错误。Swift 拒绝 VM fault 和缺失 Result，保留之前查询路径的修正规则。

126 组权限预执行向量覆盖三类输入 × 单账户/多账户/无签名控制者 × 两个签名域 × 七种响应。Go 接受 72 组，其中 18 组忽略 VM fault；缺失结果触发 18 次 panic。Swift 接受 54 组并明确拒绝 fault/缺失结果，不复制 panic。

显式 `ontidservices -output` 本次对本地 httptest 采样了三个实际 Go SDK 请求：VerifySignature、带账户 VerifyController、无账户 VerifyController。fixture 冻结它们的原始 nonce、字节和签名。正常 `-verify` 只重建其前像并验证已有签名，不再调用 Go 签名包装器；Swift 验证这三份真实 Go 请求，其中两份签名请求含三个见证。其他确定性权限前像通过 Go 公开 native 构造器生成，响应期待由实际 Go PreExecResult/ToBool 得到，来源与采样数据分开标明。

新增 `NodeClient.preExecute(SignedTransaction)` 及 SDK 代理。签名域先检查，通过后直接提交已验证字节；不通过默认 CryptoContext 再次解析密钥。扩展包专项测试实际签署 P224、SM2 交易，并由不配置扩展 provider 的节点客户端只读提交；已有签名的 provider 保证不丢失。跨域请求在网络调用前拒绝。

### 本轮验证边界

合并门禁运行 16 项主包测试（12 项 ONT ID 加 4 项节点回归）和 1 项扩展专项测试，均通过且无跳过。Go 复核 243 组原查询、132 组基础交易、144 组组交易、168 组认证/服务交易、126 组权限预执行及 16 组独立编码向量。共核对 570 个新的交易/预执行请求，其中 528 个含签名、42 个为无签名控制者预执行；验证 Swift 生成的 1,026 个见证签名。被篡改的认证签名按预期被 Go 拒绝。

草稿、解析文档及已签名预执行三条路径均补充了发出后取消、丢弃迟到响应且不重试的回归。当前 Xcode 27.1 / Swift 6.4 上主包和扩展包的 generic iOS Simulator 构建通过，自有 Swift 格式检查通过；第三方 BigInt manifest 的旧 watchOS 声明告警不计作自有代码告警。全部原声明、已实现映射和 46 个原测试条目保留。OntId 类型及全部 85 个合约方法已映射，原阶段 5 延后的 NativeContract.OntId 聚合能力据此更新为 implemented；DDO 独立模型和管理合约仍未完成，因此整个阶段 6 继续 pending。

本轮不声称完成链上身份权限执行、阶段 6 iOS 宿主运行、真机、iOS 16、Swift 6.1、远端 CI 或完整阶段 0–5 验收。验证日志和源文件哈希见 validation/stage6-ontid-services.json。

## DDO 旧版交换模型与 GlobalParams 增量

`ONTIDLegacyDocument` / `ONTIDOwner` 对应 Go DDO/DDOOwner；`ONTIDAttribute` 增加 JSONModel 编解码。它们使用 Go 原字段名 OntId、Owners、Attributes、Recovery 和 PubKeyId 等，不能当作现代 getDocumentJson 的 W3C 结构，也不能直接解析 getDDO 的二进制返回。原始 JSON 与未知字段通过 jsonValue/encoded 保留，protocolJSONValue 明确提供 Go Marshal 已知字段投影。nil/空数组、数组中的 nil 指针、属性 nil/空字节分别保留；属性 JSON 支持 Go 的 Base64 字符串及 UInt8 数组（null 数组元素为零）。

Owner 的未导出 pubKeyIndex 不参与 Go JSON 解码，也没有公开赋值入口；GetIndex 对这些实例始终返回 0。Swift 的兼容 index 保留该行为，不从 PubKeyId 的 #keys-N 文本臆造链上索引。`ONTIDKeyState` 提供 revoked/inUse 常量并保留未知 rawValue，异步 keyStatus 是现有 keyState 的类型化便捷入口。

66 组实际 Go encoding/json 向量覆盖默认值、nil/空、数组/类型错误、数字字节边界、CR/LF、非法/多余 Base64 填充、URL-safe 字符、NUL、内部填充、未导出索引、Unicode 字段折叠和未知扩展。Go 接受 34 组，Swift 接受 29 组；其余五组是重复或歧义字段，Swift 明确拒绝。Foundation 单独解码会接受多余的 =，本模型额外校验标准 Base64 字符表和填充位置；保持 Go 对非零丢弃填充位的允许规则。此处的收紧不扩大宣称为全库 Base64 审计完成。

`GlobalParametersContract` 通过 SDK/globalParameters 与 NativeContract/globalParameters 聚合；支持查询、设置、移交管理员、接受管理员、设置 operator 和创建快照。构造同步、调用显式签名/广播；查询为只读预执行。`GlobalParameterEntry` 单独表达原始 key/value 字节，不与既有 OntCore.GlobalParameter JSON 模型同名。显式有序数组避免 Go map 随机遍历；重复键使用 core Params.SetParam 的最后值覆盖、首位置保留规则。Data 键区分 UTF-8 字节不同但 Swift String 规范等价的键。

```swift
let entries = [GlobalParameterEntry(key: "gasPrice", value: "500")]
let draft = try sdk.globalParameters.transactionDraft(
    for: .setParameters(entries), gasPrice: 500, gasLimit: 20000)
let values = try await sdk.globalParameters.parameters(for: [Data("gasPrice".utf8)])
let hash = try await sdk.globalParameters.invoke(
    .setParameters(entries), gasPrice: 500, gasLimit: 20000, signers: [signer], payer: payer)
```

查询结果按 core Params 的二进制格式解析：条目数为 VarBytes(NeoInteger)，每个 key/value 为 VarBytes；只返回请求的键，重复响应键取首次出现值，与 GetParam 一致。独立 DecodingLimits 限制输入、字节串及条目数；拒绝尾随字节、截断、非规范长度、负数/过大计数、缺失结果和 VM fault。

60 组交易和 36 组查询向量来自实际 Go 构造器及本地 httptest。gasPrice 键复用原 TestGlobalParam_GetGlobalParams；固定值 500 是导出测试输入，不冒充链上返回值。另复用 core TestParams_Serialize_Deserialize 的 key0..9/value0..9。设置原测试 TestGlobalParam_SetGlobalParams 因原代码提前 return，并未作为运行通过证据。单键/空设置直接调用 Go map 包装器；多键/重复键通过公开 native 构造器与真实 Params.SetParam 生成确定性前像。一次实际三键 map 包装器输出连同观察到的排列单独冻结；正常验证按该排列重建，Swift 逐字节匹配，不重采样 map 顺序。

Go 查询接受 22 组，Swift 接受 10 组。Go 忽略 VM fault/尾随数据，且 Params.Deserialization 在部分字段截断时调用 NewDetailErr(nil, ...) 返回 nil，甚至对极大计数的缺失条目返回成功；Swift 对这些十二组输入明确报错。另两组 Go 缺失 Result 的 panic 已记录，不在 Swift 复制。

新门禁 `bash Tools/verify-stage6-increments.sh` 复用 ONT ID 全部增量、DDO/GlobalParams Go 重建与反验。当前 22 项主包测试及 1 项 P224/SM2 扩展测试通过；其中旧门禁包含 19 项，GlobalParams 另 3 项。Go 本轮验证 Swift 新生成的 1,161 个见证签名（GlobalParams 新增 135 个），并核对全部既有向量。篡改 GlobalParams 签名和伪造 Owner index 均被 Go 检查拒绝。

当前 Xcode 27.1 / Swift 6.4 的主包、扩展包 generic iOS Simulator 构建、自有 Swift 格式检查和独立 AST 重建通过。NativeContract.GlobalParams 延后能力据此改为 implemented，DDOAttribute 既有映射只追加模型测试引用；此前 557 项接口及所有原测试数据保留。阶段 6 仍未验收；未运行实际链节点、阶段 6 iOS 宿主、真机、iOS 16、Swift 6.1、远端 CI 或完整阶段 0–5 门禁。

### 后续兼容审计

本轮已证实 Foundation 对 Base64 多余填充的宽松行为。静态检查显示 ProtectedKey 的独立 base64 helper 仍直接使用 Foundation 解码；其钱包/密钥交换路径需要单独的 Go 对照及密码学回归后收紧。该项保留待办，不以 DDO 模型测试替代受保护密钥验证，也不宣称最终兼容审计闭合。

## Auth/Governance、共享 Base64 与正式本机验收

新增 `AuthorizationContract`、`AuthorizationOperation`、`GovernanceContract`、`GovernanceFee`，并完整接入 NativeContract / OntologySDK。Auth 六种方法使用平铺参数，period/level/keyIndex 为 Int64；原始函数名与身份/role 使用 Data 保留 Go 字符串字节。VerifyToken 与 Go 一致是显式签名交易调用，不冒充只读/本地权限检查。Governance 只实现当前 Go 的 SetFeePercentage；低级构造使用四字段有序结构体，高级入口从 signer 公钥派生 owner 地址，不要求导出私钥。

84 组实际 Go 构造数据复用 core auth/param_test.go 的 foo1/foo2、role、persons 字节和 period=86400/level=3，随机身份换为固定字节。Governance 的 peer 使用固定公开密钥，费率为明确新增测试输入。覆盖空/二进制字符串、Int64/UInt32 边界、重复/独立付款人及 Layer2 域。Go 验证新增 180 个 Swift 见证签名；6 个地址、6 个版本、9 个 legacy opcode 直接从 Go 导出并逐项比较。`legacyPayloadOpcodes` 只是兼容查询表，有限模式 payload 解析继续严格识别脚本，不因表成员关系执行任意 VM。

Base64 待办已解决：`OntCore.Base64` 统一标准 padded Base64 的字符表、长度与填充位置，保留 Go CR/LF 容忍和非严格丢弃位；DDO 与 ProtectedKey 共用。19 组 Go 标准库及 12 组实际 keypair.ProtectedKey JSON 向量对照通过，后者从冻结 P256-GCM 数据变异得到，不重新加密或生成 Go 签名。ProtectedKey 的 key/salt 多余填充、内部尾随数据和制表符明确拒绝，合法 CR/LF 和非零丢弃位保持原密文字节。

`verify-stage6.sh` 在原阶段 0–5 完整门禁之后复核所有阶段 6 向量、原生声明和实际宿主结果。主包完整回归实际 144 项通过（普通 SwiftPM 另 2 项按环境跳过），扩展 17 项通过；宿主 78 项真实通过且零跳过，包含新增 23 项与原 55 项。SDK/crypto/wallet/transaction 旧回归均通过，两个包 iOS generic 构建通过，自有代码无编译/并发告警。宿主依旧使用独立临时 Keychain service，仅允许 ATS 本地网络；模拟器已恢复原 Shutdown 状态。

阶段 6 全部 136 项映射闭合，总计 603/770。完整审计及最低工具链、iOS 16、真机、真实节点和远端 CI 未验证边界见 STAGE6-AUDIT.md。此前各增量段落记录的是当时验证范围，不替代此最终本机验收记录；整个迁移目标仍包含完整阶段 7–9 和发布要求。
