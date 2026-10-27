# 阶段 9 技术验收审计

当前工具链的阶段 0–9 完整技术门禁已通过，最终一致性/发布审计仍未完成。全部 770 项公开声明已有映射；Layer2 的 21 项声明和 18 个公开头/块/响应字段职责见 `stage9-api-responsibilities.json`。这些覆盖记录不能代替行为验证、最终一致性审计或发布验收。

| 要求 | 实现与当前证据 | 边界 |
| --- | --- | --- |
| 固定 IAVL v0.14.0 | 339 组 Go 向量（含原 SDK 固定证明及三个派生反例）、3 项实际测试；校验原 Go 上游三个证明文件和 Apache 许可摘要 | 只移植范围证明与包含验证，不包含树/数据库；根必须由调用方提供 |
| Layer2 头/块 | 186 头、183 块，包含普通和有效 EIP155 交易；结构、状态根字段、重复与 Merkle root、资源边界 | 解码不认证共识或普通 witness；不提供原 Go API 未定义的区块 hash 承诺 |
| 存储键与响应 | 21 key、12 响应；类型化地址、无损 JSON 和未知字段、Go 零值兼容 | 修复非法 hex/长度静默处理、歧义字段、尾随字节；保留原 Go 决定 |
| 查询和 SDK | RPC/REST/WS 共 9 类 Go 原调用请求经 Swift 注入 peer 重放及反验 | Layer2SDK 通过 sdk 属性保留普通服务；签名域 1，不自动广播/重试 |
| Foundation 真连接 | 新增 3 项实际 Swift RPC/REST/WebSocket 回环；Go 服务日志记录 9 次已接受请求 | 可信根独立读取冻结 fixture，响应/区块头不替代信任锚；不是区块链节点 |
| iOS 宿主 | 独立增量实际执行 180 项：前置 168 + Layer2 12；读取 xcresult/宿主权限 | 当前 iOS 27.1 模拟器，不替代 iOS 16、真机或远程 CI |
| 兼容与交付 | 精确版本、Swift tools 6.1 / Swift 6 模式、iOS 16，三个 Package，来源/差异/覆盖文档 | Swift 6.1 配套环境实际构建及最终分发材料仍待验收 |

## 已执行增量

`Tools/verify-layer2-loopback.sh` 通过，日志 `.tools/stage9-loopback-gate.log`，目录 `.tools/layer2-loopback.bNkwgg`。Foundation 使用真实 URLSession HTTP/WebSocket 连接本机 Go peer，不使用注入连接；Go 日志由独立检查器确认每种传输三次合法请求。服务只监听 127.0.0.1，peer 使用冻结模型/证明 fixture，不读钱包、不签新交易或接触生产资产。

`ONT_STAGE9_HOSTED=1 bash Tools/verify-keychain-host.sh 04E8D21D-58EC-46F3-BA72-8E21F9369927` 退出 0。实际 `.tools/keychain-host.u4QOKI/Result.xcresult` 核对 180 项通过、零失败/跳过/预期失败/运行时警告及指定 UDID、宿主 Keychain entitlements。日志 `.tools/stage9-hosted-increment.log`；正常断线/畸形响应测试的 Network 控制台消息不当作 Swift 编译警告或已登记的测试运行时警告。

宿主在独立生成的项目目录合并 root 与 Layer2 fixture，拒绝文件名冲突，不修改任何已提交 fixture。通过第二个本地 Package product 连接 OntLayer2，主包仍不反向依赖扩展。

## 完整命令

`bash Tools/verify-stage9.sh SIMULATOR_UDID` 先执行完整阶段 0–8（保留各历史宿主的精确案例集），随后运行 Layer2 proof/models/loopback 三个门禁和完整 iOS 构建，最后运行全部 180 项宿主测试。开始与结束源码、工具、包锁、覆盖和职责快照必须相同。验收器重读 xcresult 和原 peer 请求日志，不只信任已有通过摘要。CI 已指向这一完整命令，远端尚未执行。

本门禁仅建立当前工具链的阶段 0–9 技术证据，不能完成用户的整个迁移目标。仍需最终逐要求/公开字段/原 Go 测试场景一致性审计、可编译的完整使用示例与分发清单，以及 Swift 6.1、实际 iOS 16、真机和其他明确发布环境验证。真实节点、凭证部署、生产资产与 state-root 共识不由本机回环推出。


原始数据审查更正：此前遗漏 `ont_sdk_test.go::TestOntologySdk_VerifyLayer2StoreProof`，已用 AST 提取原样四个输入并实际调用 Go verifier 与 Swift 验证。首轮完整门禁 `.tools/stage9-gate.jTkLxV` 因源码/fixture 需修正而主动停止，未生成通过记录；停止原因保留于其 `stopped-for-provenance.json`。修正后的独立 proof/models 门禁均通过，完整验收使用后续新快照，不复用该未完成轮次。


## 修正后完整运行结果（2026-10-27）

`bash Tools/verify-stage9.sh 04E8D21D-58EC-46F3-BA72-8E21F9369927` 退出 0，日志 `.tools/stage9-acceptance.log`，独立目录 `.tools/stage9-gate.ImuVIF`。同一新快照完整执行阶段 0–8（包括 Go 全量反验、主包与扩展及 iOS 目标构建、78/140/168 项历史宿主案例），再运行 Layer2 proof/models/loopback、完整 Layer2 iOS 构建与最终 180 项宿主测试。

- Proof 3 项实际测试，339 组新鲜数据反验：143 组 Go 有效，141 组 Swift 有效，原样 Go 测试数据在 record 335；仅拒绝尾随字节/冗余 sibling 两项修正差异。
- Models 6 项实际测试，411 组模型、字段、wire 和请求结果经 Go 反验；大块 hex、恶意计数、非规范 varint、取消、chain ID 和签名域边界通过。
- Foundation 3 项实际真连接测试；native peer 日志与宿主 peer 日志各确认 9 次合法请求，RPC/REST/WS 各三次。可信根读取独立冻结输入。
- 最终 App 宿主 `.tools/keychain-host.oF913W/Result.xcresult` 二次读取确认 180 项、零失败/跳过/预期失败/运行时警告；指定 UDID、Keychain entitlements、本机 ATS 设置正确。
- 源码、工具、清单与职责 SHA256 开始/结束一致；Go 基准干净且固定，770/770 映射、21 项 Layer2 声明及 18 个公共字段闭合，46 项原测试索引保留。自有 Swift 无编译/并发警告，第三方 BigInt 清单与 AppIntents 工具提示分别保留。
- 模拟器最终恢复 Shutdown，未遗留本轮 HTTP/WebSocket/Layer2 peer。错误 UDID 反例被拒绝且没有创建快照，记录 `.tools/stage9-invalid-udid.88q3syb6/rejection.log`。

实际工具链、全部阶段证据、180 项案例、peer 请求和源码摘要保存于 `validation/stage9-local-acceptance.json`。此前增量 JSON 的 pending 是历史边界，不覆盖本次新结果。本结果建立阶段 0–9 当前工具链技术证据，但不替代下述最终交付/发布要求。

## 最终仍需完成

逐要求、公开字段和原 Go 测试场景的最终一致性核对，完整可编译示例和分发材料，Swift 6.1 配套环境、实际 iOS 16、真机 Keychain/签名/网络冒烟及其他明确发布验证尚未完成。只读环境检查发现仅有 iOS 27.0/27.1 模拟器，同时有已连接且开启开发者模式的 iOS 18.6.2 真机，可继续准备隔离测试；未据此声称真机已经通过。当前没有 Git remote，远端 CI 只配置未运行。整体迁移目标保持 active。

后续审计准备增量：三组消费者示例的 macOS/iOS16 simulator deployment 六次编译已通过，原 TrabsferFrom 六段脚本已补充，46 项原场景表和 255 项字段清单已建立。字段语义仍待逐项审核；这些新增源码不由本历史提交的通过记录自动覆盖，最终快照需重跑全量门禁，当前进度见 FINAL-AUDIT.md。
