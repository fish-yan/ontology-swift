# 最终一致性审计（已验收，含明确暂缓项）

2026-10-27，按用户最新指示完成最终验收：保留最低支持 **iOS16**，以当前 **Xcode27.1 / Swift6.4** 和已有真机结果为验收依据；**实际 iOS16 运行测试本次暂缓、未执行**，不再阻塞本次验收。该决定没有将未执行的测试改记为通过。

最终机器可读记录：[final-acceptance.json](validation/final-acceptance.json)。实现验证对应源码提交 `a01b230`，前一轮完整审计提交 `2e3868f`；本次仅更新验收记录，SDK 实现、依赖及三个 Package 的 Swift tools6.1 / Swift6 模式 / iOS16 声明不变。

| 要求 | 证据与本次核对 | 验收结论 |
| --- | --- | --- |
| 三个 Package、短名称与单向依赖 | ont-sdk、ont-crypto-extra、ont-layer2；manifest、锁文件及解包后构建检查 | 通过 |
| Swift / 最低系统 | 三个 manifest 均保留 tools6.1、Swift6、iOS16；当前 Xcode 构建通过 | 按用户指定的当前工具链验收；实际 Swift6.1 编译未实测 |
| 全部公开接口与字段 | 固定 Go `7be3a87`；770项声明、255项SDK字段、26项外部字段；人工语义审查、差异及实际测试引用，pending为空 | 对照审核闭合；不能仅由名字或数量推断等价 |
| Go 数据、协议与功能互通 | 46项原测试场景的来源映射、共享 fixtures、Go 双向反验；地址/加密/HD/钱包/交易/合约/身份/网络/凭证/证明的完整0–9门禁 | 通过；已知有意差异见 [COMPATIBILITY.md](COMPATIBILITY.md) |
| 当前模拟器实际测试 | 重新读取原始 xcresult：180项通过，零失败/跳过/预期失败/运行警告；465项输入哈希不变 | iOS27.1 模拟器通过；不代表 iOS16 实测 |
| 真机 Keychain、签名及网络 | iOS27.0.1 真实设备、不同进程恢复快照；P256/secp256k1/Ed25519；私有 LAN getversion；Go 验签并解密钱包；已清理测试条目及App | 通过，见 [physical-device-native-smoke.json](validation/physical-device-native-smoke.json) |
| 源码、示例、材料和分发 | 533文件归档两次逐字节一致，16份来源材料；三个解包后示例构建通过；本次重新核对归档校验值 | 本地交付验证通过；该归档为已记录源码快照，不含后续新增的本次验收报告 |
| 实际 iOS16 运行测试 | 本机无兼容环境；用户明确指示先跳过，保留最低系统版本 | **暂缓、未执行；作为验证缺口记录，本次验收不阻塞** |

本次重新核对了465项源码输入、16份前次审计证据哈希、23份真机证据哈希、533文件源码归档及三份manifest，并再次读取原始测试结果。没有修改SDK实现，也没有把重读结果表述为重新运行完整测试。实际 iOS16 运行验证应在兼容环境具备后补充，但用户已明确不将其作为本次最终验收的前置条件。

验收边界仍保留：实际 Swift6.1 编译器未实测；可选算法保留主机 Go 互通和 iOS 构建证据，不能扩展为全部在真机执行；没有执行原 Go 包带 wallet.dat/init/链上副作用的完整套件，没有生产资产广播、真实部署/撤销或远端CI结果，也没有创建发布标签或公开发布。上述范围和接口适配/非法输入修正已有记录，不因本次验收被改写。

## 历史审计过程

以下按发生顺序保留原始阶段记录，包括当时的失败、待授权、active/blocked和未验收描述。它们属于历史状态；**当前验收结论以本文开头及 final-acceptance.json 为准**。其中对实际 iOS16 运行的原前置要求，已由用户本次明确决定暂缓；历史测试结果本身未更改。

`Tools/verify-source-audit.sh` 是只读追溯门禁：重建原 AST、比较源哈希和 46 个身份、检查 fixture/测试引用以及六段原始脚本。它不会替代原节点测试、语义审计、发布验收或标记整体目标完成。

字段审计首批覆盖 `CrossStatesLeafHashes` 两个字段、RPC/REST/WS 请求响应及 WSAction 共 28 个字段、订阅状态五个字段和底层 WebSocket 四个回调字段。跨状态查询的高度与字符串哈希数组均已保留。Go channel 对应 actor 中的请求等待；回调对应 async/stream，低层原始消息仍可通过 `receive()` 获取。JSON 结果保留语义与未知字段，不承诺 Go RawMessage 的原始空白/排序；订阅状态与请求分别保留上游不同的字段拼写。这些属于显式适配，不能按同名属性推断一致。

`go-field-adapters.json` 仅把已人工阅读实现和测试断言的字段标为 reviewed；当前 255 项均已核对，pending 为空。追溯门禁核对字段身份、来源、测试引用与支持源码哈希。26 个外部字段独立核对，不计入原 SDK 的 255 项。AST 额外列出 `Account account.Account` 与 `Layer2StoreProof iavl.RangeProof`，避免只扫描 struct 而漏掉外部定义的字段。哈希或引用通过本身不能证明完整功能等价。

本批重新执行的结果见 [final-network-fields.json](validation/final-network-fields.json)：62 个 WebSocket 测试与四个 HTTP/节点模型测试实际通过，无跳过；所有已审核字段引用的测试均在这 66 项中。Go 反验覆盖 69 个 HTTP envelope、151 个节点结果、19 个 WS 响应、10 个订阅状态、28 类 wire operation 和 25 个 push 结果。字段遗漏、支持源码哈希过期、reviewed/pending 重叠三项负向检查均被拒绝。使用当前 Xcode 的 macOS 测试及本地 Go peer，不代替 iOS16 运行、真机或公网节点验证。

账户/钱包/身份本批覆盖全部 46 个原公开字段，包括合并为 Swift `Identity` 的 Go `Identity`/`IdentityData` 和旧版 DDO。Go 可变密钥/指针/结构体字段对应经验证的值与显式操作；`Wallet.snapshot()` 返回已提交文档，名字和 string extra 通过 actor 更新。版本字符串保留但没有活动钱包内任意版本 setter；KDF 变更需要显式重新加密和重建文档，不通过改指针使已加密数据失配。身份 extra 使用无损 JSONValue，钱包 extra 保持 String。密钥 hash 与未知 parameters 作为交换元数据保留；CTR 的有效派生盐与原始可选 wire salt 分开表达。旧 DDO JSON、现代 document JSON 和二进制 getDDO 不混为同一解码器。

本批执行证据见 [final-wallet-fields.json](validation/final-wallet-fields.json)：主包 30 项、扩展包四项测试实际通过，无跳过；覆盖本批全部字段引用的测试。Go 对新 Swift 输出反验了 19 个账户、19 组身份/控制者、19 组完整钱包、20 个加密密钥、66 个旧 DDO 向量，以及 82 个账户签名和生成账户/控制者方案。钱包版本字段遗漏、外部 Salt 字段遗漏、钱包提交源码哈希过期均被门禁拒绝。本批钱包存储使用可注入测试存储，没有冒充实际 Keychain、iOS16 或真机验证；Swift 实现未修改。网络批次记录仍是当时 39 项清单的历史快照，最新清单与支持源码哈希以本批记录为准。

基础/转账/合约/SDK 本批审核 88 项字段：八类转账记录的嵌入结构展平、V1 UInt64 与 V2 optional BigInt、预执行和事件/内存池/证明响应、原生聚合与治理费率、OEP4 和 SDK 聚合。区块交易哈希与内存池数量的 `encoded()` 保留 RPC 输入，未承诺等于 Go 返回结构的默认 JSON；类型化值逐字段与 Go 结构比较。治理 PeerPubkey 按 Go string 的原始字节传给 ABI；文本十六进制公钥不被错误地先 hex decode。OEP4 原始事件名字保留 bytes，UTF8 字符串转换显式抛错。SDK 凭证服务明确指定可信合约，签名域用枚举表达，构造和重配置不触发网络操作。

执行证据见 [final-core-contract-fields.json](validation/final-core-contract-fields.json)：47 项相关测试实际通过，无跳过，覆盖本批所有字段的测试引用；Go 重新导出的核心向量与冻结数据逐字节相同。Go 反验新 Swift 输出覆盖 GlobalParams 60 交易/36 查询、Auth/Governance 84 交易、ONT/ONG 58 交易/286 查询、OEP4 39 交易/55 查询/15 事件、VM 18 调用/6 部署和 151 个节点结果。原生脚本冻结语料为 87/17，Swift 有效解析输出反验为 80 脚本/7 事件，其余包含明确拒绝/差异案例，未混淆两者计数。嵌入 V2 字段遗漏、治理 peer 字段遗漏、转账适配源码过期三项负向检查均被拒绝。没有真实部署、广播或公网节点操作；未修改 Swift 实现或覆盖冻结随机签名。

最后一批核对凭证 62 项、Layer2 20 项，并展开 IAVL 的 11 个字段；同时补足原 AST 结构体清单遗漏的外部 Account 四项。凭证区分保留原 JSON 的 `encoded()` 与固定 Go 投影/签名编码的 `protocolEncoded()`，保留 Go value/pointer、nil/空签名、interface 零值、omitempty、字段顺序与旧 padded Base64 区别；解析不等于验签或信任判断。Layer2 保留所有头/区块/响应字段及外部证明路径/节点/叶子；解析所得 StateRoot 不作为信任来源，验证要求调用方明确提供可信根，拒绝 Go 会忽略的尾随字节和双侧 sibling。Account 私钥改为显式导出，公钥/地址由同一密钥导出，避免可变字段产生不一致状态。

执行证据见 [final-field-review.json](validation/final-field-review.json)：本批 31 次实际测试通过，包括凭证 codec 八项、签名主包/扩展共八项、Layer2 证明三项、模型六项、Foundation 回环三项及 Account 三项，无跳过。Go 反验 105 个凭证模型、67 个 JWT 模型/21 个 compact token、280 个新 Swift 创建结果与 286 个冻结 Go 签名判定；Layer2 验证 339 个证明决定、411 个模型/键/请求结果和九个实际 RPC/REST/WS 请求。Account 19 组交换、11 种生成方案与 82 个签名也重新反验。AST 合成输入包含会 panic 的 init/test，工具只解析未执行，并验证导出/嵌入字段、外部 import 别名及确定性输出。四项遗漏负向检查覆盖凭证 Domain、外部 Account 私钥/命名类型和 IAVL ValueHash。Swift 实现未修改；此记录只闭合字段来源/测试审查，仍不代替全量功能及发布验收。

源码分发审计见 [DISTRIBUTION.md](DISTRIBUTION.md) 和 [distribution-local-acceptance.json](validation/distribution-local-acceptance.json)：519 个索引路径以工作树内容归档，两次压缩字节相同，解包前后核对 SHA256/权限，三个 Package 的示例在独立 scratch 中重新编译。16 份原始材料包含 CryptoSwift 必需 acknowledgment、依赖/vendor 全文、Go 对照来源、根 LGPL 引用的 GPLv3 全文；OpenSSL 包版本 3.6.5000 与头版本 3.6.5 分开记录，官方 ZIP 校验值及 iOS device/simulator 的声明元数据一致。六项负向控制拒绝许可遗漏、源码篡改、路径越界、符号链接、许可改写和署名删除。README 移除了 Layer2 占位的旧说明，CI 已配置分发门禁但尚未远端执行。

首次归档试跑的三个构建已成功，但日志格式断言过窄使门禁失败；已修正并在最终 CI/脚本快照重新运行成功，不把失败运行算作验收。当前仅保留 BigInt 自带 manifest 的 watchOS 旧声明诊断，自有编译源码无警告。归档基于记录的源码快照，不包含随后生成的本批审计报告；未冒充 release tag、真实 iOS16、真机、隐私或下游应用许可验收。

最新完整回归见 [final-current-source-acceptance.json](validation/final-current-source-acceptance.json)：对 e857a4c 及其 457 个已记录源码输入执行完整 0–9 门禁，重读真实 xcresult、宿主 access group/签名与 peer 请求记录再次核对，180 项 iOS27.1 宿主测试零失败、零跳过、无 runtime warnings，模拟器恢复 Shutdown。代码/协议的当前工具链验收已通过；实际 Swift6.1 配套环境、iOS16 运行和真机不是该结果可推导的结论。

真机原型只在忽略目录中构建，使用公开固定密钥和独立随机 Bundle ID/service。现有证书/profile 签名及旧设备安装成功，但系统明确拒绝在辅助访问模式启动，未运行任何 Keychain 测试。用户新连 iOS27.0.1 有线设备有现有特定 App 的开发 profile，但无可用通配项；为独立测试 Bundle ID 执行 `-allowProvisioningUpdates` 被自动审批拒绝，账户更新尚未执行。保持待授权状态，不以覆盖现有钱包或绕过 profile 绑定替代测试。

下一步完成实际 iOS16 运行验收；完整真机原生冒烟已通过。编译验收遵循用户使用当前 Xcode 自带工具链的决定，不要求另装旧 Xcode；Swift6.1 未实测作为兼容性边界记录。当前目标保持 active，当前工具链技术验收通过不会自动完成整个迁移。

隔离真机工具已整理至 `Tools/DeviceSmoke`，独立 Go 反验器位于 `Tools/GoFixtures/devicesmoke`。本批准备证据见 [device-smoke-tool-preparation.json](validation/device-smoke-tool-preparation.json)：最终源码无签名 iOS 设备目标构建成功，自有 Swift 编译警告为零，另有 Xcode 的 AppIntents 元数据提取跳过提示；合成报告正向及八项拒绝场景通过，本机 loopback peer 拒绝广播、接受一次 getversion。此前 457 项输入哈希保持不变，没有重跑完整门禁，也没有将合成报告或无签名构建记为真机验收。账户更新仍未执行，等待用户明确授权。

后续用户明确授权“允许仅更新测试签名资源”，已完成独立随机测试 App 的自动签名构建及安装：使用更新前已存在的开发证书，Xcode 选择包含当前已注册设备的开发通配 profile，实际签名 App ID 和 Keychain 访问组均限定该测试 App；没有使用新设备注册参数或覆盖现有钱包。详见 [device-smoke-runtime-preflight.json](validation/device-smoke-runtime-preflight.json)。模拟器两次进程运行及未修改的 Swift 原始报告通过 Go 三种签名和钱包反验，测试 App 已卸载、模拟器恢复 Shutdown。首次 Go 反验误用 `akpu` 常量而失败，已改为系统实际返回的 `aku` 并新增 passcode-only 拒绝回归；原失败记录保留，SDK 存储实现未改动。真机 create 通过，verify 因系统拒绝 Wi-Fi 网络访问而失败，等待用户调整测试 App 网络权限后以新 runID 重跑；此记录不算整轮真机通过。

最低运行环境边界另见 [minimum-runtime-environment.json](validation/minimum-runtime-environment.json)。已核对 [Apple 官方支持表](https://developer.apple.com/xcode/system-requirements/) 的 Xcode27.1 行：部署目标包含 iOS16，但设备及模拟器支持从 iOS17 开始；本机实际只有 iOS27.0/27.1 runtime。保持用户指定的当前 Xcode 编译验收与 SDK iOS16 最低声明，实际 iOS16 运行仍需兼容测试环境，不能由 deployment target 或较新 runtime 通过来推断。

用户确认允许测试 App 本地网络访问后，使用新的 runID 完整重跑已通过，见 [physical-device-native-smoke.json](validation/physical-device-native-smoke.json)。独立重读 CoreDevice `reality=physical`、iOS27.0.1、两次不同 PID、启动环境和确切 App data container 复制记录，与原始报告及私有 LAN peer 绑定核对；Go 验证 P256/secp256k1/Ed25519 实际 Swift 签名、解密完整钱包并核对固定密钥与地址。测试 Keychain 已删除、确切自有进程已终止、独立测试 App 已卸载。之前的网络拒绝记录保留，不作为通过证据；真机原生冒烟通过也不替代 iOS16 运行或可选算法全部在真机执行。

当前源码 `a01b230` 的最终核对见 [final-device-source-acceptance.json](validation/final-device-source-acceptance.json)：完整阶段0–9及独立 xcresult 重读成功，465项源码输入不变，180项实际宿主测试零失败/跳过/预期失败/运行警告；255项SDK字段和26项外部字段审核闭合。533文件源码归档两次逐字节一致、16项依赖材料与三个迁移目录示例构建通过；真机原生整轮已通过，两台设备的本任务测试 App 均已清理。用户确认没有兼容 iOS16 模拟器的Mac/CI环境，实际 iOS16 运行验收因此仍未达到；这个条件在此前两轮及本轮连续存在。当前编译/功能技术证据与真机原生冒烟已闭合，完整发布验收及整个目标仍不能标记完成。
