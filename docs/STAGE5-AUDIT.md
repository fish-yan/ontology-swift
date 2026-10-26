# 阶段 5 本机验收审计

2026-10-27，当前 Xcode 27.1 / Swift 6.4 的完整 `bash Tools/verify-stage5.sh 04E8D21D-58EC-46F3-BA72-8E21F9369927` 退出码 0。本机阶段 5 接受，允许进入阶段 6。整个 SDK 和最终发布尚未完成。

| 计划要求 | 当前证据 |
| --- | --- |
| RPC/REST 查询、预执行、广播、出块等待 | 53 个 Go HTTP 操作/30 响应场景，151 条 typed client 记录，结构化取消与单调时钟测试，macOS/iOS 真实 URLSession 回环 |
| JSON/金额不经浮点；公开封包、协议值 | 51 个公开值、69 个 Go 结构体 JSON 记录，完整保留 default Go float 精度差异与无损 UseNumber 比较；全部路径段/参数转义实际测试 |
| 构造不隐式广播；签名后修改/ExtraSigners/付款人 | SDK/合约构造零请求；不可变 draft 与 SignedTransaction；阶段 4 验收继续通过，阶段 5 明确签名域、单次派发及超时已知 hash |
| ONT/ONG V1/V2 | 58 个实际 Go 构造与 Swift 签名交易，286 条查询响应；含批量、委托、授权、ONG 提取/unbound、UInt64 与 BigInt |
| NeoVM/WASM 部署调用 | 18 个调用、6 个部署，原 Go OEP4.wasm、元数据字节及实际预执行捕获；Go 签名/payload 验证 |
| OEP4 | 39 个交易、55 个查询、15 个事件场景；单签/多签、批量、JSON/字节与安全错误处理；错误 approve 方法名有原 Go 字节和修正预期 |
| Swift 6 并发与默认不重试 | Sendable 值、actor 隔离 ID/钱包；取消前/中、并发 ID、在途等待、重定向不跟随、503/timeout 请求次数测试 |
| Package/最低声明及当前 iOS 运行 | 三个 Package 边界保留，主包/扩展 generic iOS Simulator 构建；55 个真实 App 宿主测试通过，SDK/host App 保留 iOS 16 声明 |
| 来源、测试与接口映射 | 全部 770 API 身份/46 个原 Go 测试保留，阶段 5 188/188、累计 467/770 映射；混合文件职责和后续能力单独列明 |

## 实际运行与结果

统一门禁先完整运行阶段 0–4（基准/依赖锁定、原 fixture 比较、Swift 输出交回 Go、全部 crypto/wallet/交易/解析及两个 iOS 构建），同时在真实 App 宿主额外加入阶段 5 的十个测试源/参数 helper，共 27 个测试。与既有 20 个交易测试、8 个 Keychain/钱包测试合计 55 项，xcresult 核对真实 UDID、测试名、零跳过/失败/expected failures/runtime warnings，以及 Mach-O entitlement。

主机完整套件报告 123 项，其中 121 实际通过、普通宿主 Keychain 和未配置服务的 loopback 分别跳过 1 项；扩展 16 项实际通过。随后独立 macOS loopback 补跑，iOS loopback 也由宿主实际运行，不能将主机默认跳过算作测试证据。

iOS URLSession 测试由独立 127.0.0.1 临时服务提供成功、307、503、超时和已知/未知 Content-Length 上限；服务检查请求次数。测试 URL 通过测试 scheme 注入；仅测试宿主 Info.plist 启用 NSAllowsLocalNetworking，不启用任意 HTTP，也不修改 SDK/宿主应用的生产安全策略。每次服务独立计数，退出只停止本次 PID；模拟器原为 Shutdown，探针和完整门禁均已恢复 Shutdown。

日志：`.tools/stage5-hosted-probe.log`、`.tools/stage5-acceptance.log`。已校验证据在 `validation/stage5-local-acceptance.json`，包含 source SHA256、工具链、实际 xcresult 路径、完整宿主结果和明确未验证项。CI 改为统一阶段 0–5 门禁，避免重复高开销 KDF；远端 CI 本轮未运行。

自有 Swift 代码无编译/并发警告。完整日志保留 BigInt 清单 watchOS 既有弃用诊断，以及 Xcode AppIntents 工具因测试宿主无此依赖而跳过 metadata extraction 的提示；不把这些工具输出说成零日志警告。

## 范围与差异

`stage5-api-responsibilities.json` 记录共享文件原阶段、当前归属和原因：43 个 WS 相关声明、7 个 Layer2 声明按原计划后续阶段保留；4 个已实现资产/原生网络声明归阶段 5。保留六项 ONT ID/管理、Credential、Layer2 聚合能力待办，不用 nominal SDK 类型映射掩盖后续功能。

`stage5-go-scenarios.json` 是混合测试文件的行为索引，区分可控服务/协议等价与原私有 wallet.dat/testnet 执行。原网络测试没有自动运行；query 的受控结果不冒充原链上余额/状态。原始输入与派生/新增边界在 fixtures 各自注明，部分参与者用公开测试密钥替代。原 Go 测试入口不删除，也不统一伪改为已完成。

兼容差异集中在 COMPATIBILITY.md：height/amount 截断和下溢拒绝、missing Result/panic 转错误、错误 hash/签名域检查、OEP4 多签 transferFrom 方法名修正、事件过滤、重复别名拒绝、无损 JSON 与单调超时。原错误行为仍留 fixture，不用修正数据冒充原 Go helper 的成功。

## 发布和后续阶段

当前证据仅为当前 Xcode 的 macOS/iOS 27.1 Simulator。本机没有实际 Swift 6.1 配套 SDK/iOS 16 runtime、真机、原生产/测试网节点接纳或共识、真实资产部署/转账/撤销、远端 CI 结果。这些仍是最终发布检查；generic iOS 16 deployment target 构建不能替代 iOS 16 实际运行。

接下来按原阶段顺序实施阶段 6 的 ONT ID、Auth、GlobalParams、Governance，再进行 WebSocket、凭证和 Layer2/IAVL。阶段 5 验收不表示这些后续能力已经提供。
