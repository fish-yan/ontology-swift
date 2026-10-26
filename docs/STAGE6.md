# 阶段 6：ONT ID 与原生扩展

状态：进行中。当前只完成 ONT ID 的九类只读查询，不能据此验收整个阶段。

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

新增九个查询和两个协议常量的映射，累计 478/770。Go AST 清单的全部 770 项身份与 46 个原测试条目保留；本增量没有执行原 TestOntId 的节点写入流程。

身份注册/撤销、DDO 模型、属性写入、控制者、嵌套恢复组、认证、服务/上下文写入、Auth、GlobalParams、Governance 和阶段 6 完整验收仍待完成。`OntId` 聚合声明保持 pending，直到其全部职责完成；阶段 7–9 不提前开始。
