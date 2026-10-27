# 最终一致性审计（进行中）

目标仍是全部 Go SDK 能力迁移并核对一致性。770/770 声明映射和提交 86d860e 的阶段 0–9 技术门禁已经存在，但不能单独完成最终验收。

| 要求 | 当前证据 | 状态与缺口 |
| --- | --- | --- |
| 三个 Package、短名称与单向扩展依赖 | manifests、锁文件、check-package-locks.py | 已核对；示例仅添加非发布 targets |
| Swift tools 6.1 / Swift 6 / iOS 16 声明 | 三份 manifest 检查；当前 Swift 6.4 编译 | 实际 Swift 6.1 配套环境与 iOS 16 运行仍未通过验证 |
| 全部公开声明 | 固定 Go 7be3a87 AST 清单 770 项及覆盖引用 | 映射存在，最终行为/字段复核不能仅按名字推断 |
| 公开与嵌入字段 | go-source-audit.json：255 项；go-field-adapters.json：逐字段 Swift 成员、行为、适配差异、测试与源码哈希 | 已审核 85 项（网络 39、账户/钱包/身份/旧 DDO 46），剩余 170 项；另已审核外部 ProtectedKey/ScryptParam 11 项，IAVL 等外部类型仍需核对 |
| 原 Go 测试数据/场景 | 46 项 AST 与 go-test-scenarios.json，对应 fixtures/真实测试名 | 已记录分类和边界；原测试包 init 打开 wallet.dat，未执行原完整套件；未冒充原链上结果或百万随机循环通过 |
| 固定原始数据复用 | Go 原证明四个 hex、HD 固定短语/私钥、凭证静态样例、原 native 与六个 Java 脚本 | 已进入共享 fixtures，新增脚本专项反验通过；继续按场景表核对，不以同名 API 代替数据 |
| 可编译 Swift 示例 | 三个 target、macOS 与 iOS16 simulator deployment 共六次编译 | 当前编译通过；未自动执行网络/钱包/广播 |
| 密钥/钱包/交易/网络/凭证/证明 | 各阶段 Go 双向向量及 86d860e 的全量技术记录 | 保留此前通过范围；新增源码后最终全量门禁仍要重跑 |
| 分发与来源许可 | LICENSE/NOTICE、依赖清单与局部第三方许可 | 最终可分发文件与二进制材料清单仍待审核 |
| 发布环境 | 当前 Xcode；仅 iOS27.0/27.1 simulator，已发现一台可用 iOS18.6.2 真机 | 真机实际 Keychain/签名/网络冒烟尚未运行，实际 iOS16 与 Swift6.1 环境仍未验证；无 Git remote，远端 CI 未运行 |

`Tools/verify-source-audit.sh` 是只读追溯门禁：重建原 AST、比较源哈希和 46 个身份、检查 fixture/测试引用以及六段原始脚本。它不会替代原节点测试、语义审计、发布验收或标记整体目标完成。

字段审计首批覆盖 `CrossStatesLeafHashes` 两个字段、RPC/REST/WS 请求响应及 WSAction 共 28 个字段、订阅状态五个字段和底层 WebSocket 四个回调字段。跨状态查询的高度与字符串哈希数组均已保留。Go channel 对应 actor 中的请求等待；回调对应 async/stream，低层原始消息仍可通过 `receive()` 获取。JSON 结果保留语义与未知字段，不承诺 Go RawMessage 的原始空白/排序；订阅状态与请求分别保留上游不同的字段拼写。这些属于显式适配，不能按同名属性推断一致。

`go-field-adapters.json` 仅把已人工阅读实现和测试断言的字段标为 reviewed；其余字段明确列在 pending。追溯门禁核对 85+170 的完整、不重叠分区、字段来源、测试引用与支持源码哈希。11 个外部密钥/KDF 字段独立核对，不计入原 SDK 的 255 项。哈希或引用通过本身不能证明语义或当前测试已执行。

本批重新执行的结果见 [final-network-fields.json](validation/final-network-fields.json)：62 个 WebSocket 测试与四个 HTTP/节点模型测试实际通过，无跳过；所有已审核字段引用的测试均在这 66 项中。Go 反验覆盖 69 个 HTTP envelope、151 个节点结果、19 个 WS 响应、10 个订阅状态、28 类 wire operation 和 25 个 push 结果。字段遗漏、支持源码哈希过期、reviewed/pending 重叠三项负向检查均被拒绝。使用当前 Xcode 的 macOS 测试及本地 Go peer，不代替 iOS16 运行、真机或公网节点验证。

账户/钱包/身份本批覆盖全部 46 个原公开字段，包括合并为 Swift `Identity` 的 Go `Identity`/`IdentityData` 和旧版 DDO。Go 可变密钥/指针/结构体字段对应经验证的值与显式操作；`Wallet.snapshot()` 返回已提交文档，名字和 string extra 通过 actor 更新。版本字符串保留但没有活动钱包内任意版本 setter；KDF 变更需要显式重新加密和重建文档，不通过改指针使已加密数据失配。身份 extra 使用无损 JSONValue，钱包 extra 保持 String。密钥 hash 与未知 parameters 作为交换元数据保留；CTR 的有效派生盐与原始可选 wire salt 分开表达。旧 DDO JSON、现代 document JSON 和二进制 getDDO 不混为同一解码器。

本批执行证据见 [final-wallet-fields.json](validation/final-wallet-fields.json)：主包 30 项、扩展包四项测试实际通过，无跳过；覆盖本批全部字段引用的测试。Go 对新 Swift 输出反验了 19 个账户、19 组身份/控制者、19 组完整钱包、20 个加密密钥、66 个旧 DDO 向量，以及 82 个账户签名和生成账户/控制者方案。钱包版本字段遗漏、外部 Salt 字段遗漏、钱包提交源码哈希过期均被门禁拒绝。本批钱包存储使用可注入测试存储，没有冒充实际 Keychain、iOS16 或真机验证；Swift 实现未修改。网络批次记录仍是当时 39 项清单的历史快照，最新清单与支持源码哈希以本批记录为准。

下一步审核剩余 170 个字段，处理发现的实现或证据缺口，核对分发与发布要求，再以最终快照运行完整门禁。当前目标保持 active。
