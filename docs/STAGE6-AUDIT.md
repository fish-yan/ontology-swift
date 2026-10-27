# 阶段 6 本机验收

状态：当前 Xcode 本机验收通过。此记录证明本机离线/模拟器范围，不等同于整个 SDK 或发布验收完成。

| 要求 | 当前证据 | 结果与边界 |
| --- | --- | --- |
| 基准及范围不缩减 | 完整门禁核对 Go SDK 7be3a87、全部 770 条声明及 46 个原测试；Go checkout clean | 阶段 6 为 136/136，累计 603/770；阶段 7–9 原范围保留 |
| ONT ID 生命周期、密钥、控制者/恢复、属性、认证、服务/上下文 | 85 个原合约方法、37 种 native 写入布局、9 类查询及 2 类权限预执行；Go 真实构造器、冻结实际 Go 请求、新鲜 Swift 反验 | 字节、哈希和见证对照通过；没有运行真实链上权限/状态执行 |
| 嵌套 Group 与签名者 | 原 core TestDeserializeGroup Hex、12 组组编码、4 组 participant 编码、144 组交易 | 原始/嵌套/宽度边界、二进制身份、账户去重、独立付款人及 Layer2 签名域通过 |
| DDO 旧模型及状态 | 66 组实际 Go JSON 对照、nil/空数组、UInt8/Base64、私有索引、未知扩展 | 保留原始 JSON 和 Go 已知字段投影；不当作现代 W3C 文档或 getDDO 二进制解码器 |
| GlobalParams | 60 组交易、36 组实际 Go 查询、冻结真实多键 map 输出排列 | 有序原始字节键，重复键/首匹配规则通过；拒绝 Go 的部分畸形成功结果 |
| Auth、当前 Governance 及完整原生聚合 | 84 组实际 Go 构造器前像，6 个地址/版本、9 个 opcode；SDK/NativeContract 六服务真实工厂 | 全部当前公开能力覆盖；不扩大治理接口或执行虚拟机 |
| 密码学与钱包回归 | 完整阶段 0–5 门禁、全部主包/扩展测试、Go 双向验证；共享 Base64 19 组、实际 ProtectedKey JSON 12 组 | 收紧多余/内部填充，保留 CR/LF 与 Go 允许的非零丢弃位；旧密码学/钱包回归通过 |
| Swift 6 并发与 iOS 构建 | 当前 Xcode 27.1 / Swift 6.4，主包/扩展 generic iOS Simulator 构建；自有 Swift 格式检查 | Swift 6 语言模式，无自有编译/并发警告；第三方 BigInt manifest 与 Xcode AppIntents 提示另计 |
| 真正 iOS 宿主执行 | 04E8D21D-58EC-46F3-BA72-8E21F9369927，iPhone Duo / iOS 27.1；xcresult 与应用真实签名权限/ATS 核对 | 78 项实际通过，0 fail/skip/expectedFailure/runtimeWarning；含阶段 6 新增 23 项，原 55 项保留 |
| 发布边界 | Swift 6.1 配套环境、iOS 16 实际运行、真机、真实节点/资产/共识、远端 CI | 未验证，继续列为最终发布条件；不以当前模拟器替代 |

统一命令：`bash Tools/verify-stage6.sh SIMULATOR_UDID`。本轮日志 `.tools/stage6-acceptance.log` 退出 0，宿主结果为 `.tools/keychain-host.TLRehu/Result.xcresult`；持久证据和源码 SHA256 见 [stage6-local-acceptance.json](validation/stage6-local-acceptance.json)。原模拟器为 Shutdown，脚本完成后已核对恢复 Shutdown；临时 HTTP 服务只使用本轮进程并由 trap 结束。

普通 SwiftPM 主包报告 146 项，其中实际 144 项通过、2 项按环境跳过（无宿主 Keychain、未注入回环 URL）；扩展包 17 项实际通过。宿主的 78 项零跳过单独核验，macOS 真实回环测试另行运行。额外增量与钱包子集回归不重复计为新的唯一测试总数。

本轮 Go 核对阶段 6 新生成的 1,341 个见证签名；原所有阶段的双向密码学/钱包/交易检查也包含在完整门禁。正常 Go 验证不重新生成签名，冻结的 Go 权限预执行样本只解析及验签。错设备 UDID 的验收检查被拒绝且没有写出伪验收记录。

已修复并单独冻结原错误字节的 Go 差异包括 RemoveKeyByController 缺失索引、三个 SetAuthKey 方法名错误；另拒绝故障/缺失结果、歧义 JSON 和部分畸形全局参数输入。具体来源及差异在 [STAGE6.md](STAGE6.md) 和 [COMPATIBILITY.md](COMPATIBILITY.md)。所有原生导出常量使用不可变值；Go 全局变量的共享可变状态不照搬到 Swift，显式版本/地址构造仍由类型化或通用 native API 提供。
