# 阶段 1：基础格式本机验收

状态：2026-10-26 使用当前 Xcode 完成本阶段基础格式与值类型验收；下一阶段为正式密钥和签名 API。整个 SDK 迁移尚未完成。

## 需求与证据

| 范围 | 实现 | 验证 |
| --- | --- | --- |
| 地址与 Base58Check | Address、Base58Check、Hex、NativeAsset | Go 地址/非法地址向量，版本/checksum/大小限制；Go 原生资产常量对照 |
| 哈希与显示字节序 | Hash256、Hashing | Go SHA256、双 SHA256、Keccak 固定向量；非对称字节序 |
| 大小端与二进制格式 | BinaryReader、BinaryWriter、DecodingLimits | Go VarUInt 边界/非法向量；截断、UInt64.max、超长、布尔与 UTF-8；失败不消费偏移 |
| NeoVM 整数 | NeoInteger | 9 对原 TestBigInt 固定数据及额外负数、符号扩展、零、长度上限 |
| 区块头格式 | RawBlockHeader | 原 TestHeader_Serialize 及额外 1/253/65536 字节 payload；unsigned/hash/完整字节匹配，全部截断位置失败 |
| 区块格式及 Merkle 根 | RawBlock、RawTransaction、MerkleTree | Go 四类交易、5 个混合区块、重复交易/错误根、每个截断位置；奇数树与空树 |
| 无损 JSON 与预执行 | JSONValue、JSONNumber、PreExecutionResult、VMResult | Go ResultItem 转换、精度差异明确修复；语法、数值、资源及重复键限制 |
| 查询与事件数据 | JSONModel 及事件/证明/内存池模型 | 46 组 Go 接受/拒绝向量，null/缺省、SimpleFold、未知字段、列表精度修正 |
| 转账值与基础响应 | TransferRecord、ResponseValue、GlobalParameter、BlockTransactionHashStrings | 80+126+5+8+6 组 Go 对照；UInt64/BigInt、委托、构造编码语义往返 |
| API 清单与构建 | Go AST 清单、core-coverage.json、CI | 48 个基础声明的实现与测试映射；770 个原始声明全部保留；iOS 目标编译 |

## 可复现门禁

```sh
bash Tools/verify-stage1.sh
```

此脚本执行完整 baseline/正式依赖门禁，重导出全部固定 Go core 数据并比较，运行所有 Swift 测试和 Go 反向验签，核对 Go AST 与覆盖表、自有代码格式，最后构建主包 generic iOS Simulator 目标。当前结果为主包 30 项测试、扩展包 1 项测试、12 组反向验签和 iOS 构建通过。BigInt 第三方清单存在新 Xcode 下的 watchOS 目标弃用提示，自有代码无编译/并发警告。

## 没有算作完成的后续语义

- RawBlockHeader 不认证 bookkeeper、公钥、共识签名或可信 root；阶段 2 提供密钥/签名实现。
- RawTransaction 只读取边界、基本字段并计算相应 hash；签名脚本、公钥合法性、EIP155 RLP/发送者/chain ID 的完整验证属于阶段 4。GetBlock/GetTransaction 等 SDK 方法仍为 pending，不能用 Raw 解析成功替代其完整验收。
- 证明响应只是数据结构；密码学证明验证、可信 state root 要求仍在后续阶段。
- 转账值构造不会签名、广播或验证业务金额可用性。
- 钱包、Keychain、网络与合约业务 API 尚未实现。

本机工具为 Xcode 27.1 / Swift 6.4，按用户要求使用当前 Xcode。清单保持 Swift tools 6.1、Swift 6 语言模式和最低 iOS 16；没有据当前构建推断 Swift 6.1 运行、iOS 16 模拟器运行、真机或远端 CI 已通过。它们继续保留为最终发布条件。
