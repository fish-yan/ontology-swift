# 阶段 8 验收审计

63 项声明与 62 个公开模型字段已逐项映射，职责见 `stage8-api-responsibilities.json`，七组 fixture 的来源分类见 `credential-fixture-provenance.json`。接口映射与阶段执行验收分别记录。当前 Xcode 本机完整验收已通过，允许进入阶段 9，整体迁移及发布仍未完成。

| 要求 | 实现与证据 | 边界 |
| --- | --- | --- |
| JSON/JWT 编码、Base64 和无损数字 | 105 组 JSON、67 组 JWT 模型、21 个 compact token；Go 实际编码/解析互验 | 使用 Ontology 旧标准 Base64 及 schema 投影；不替换为通用 JWA 语义 |
| 时间与转换 | 101 个 Go 时间解析结果、771 个固定时钟策略、95 组转换和 83 个 UTC 输出 | 修正对象 ID 丢失、sub 恢复与默认 VP 类型；旧签名保留为数据，不承诺转换后认证有效 |
| 目录、白名单和密钥索引 | 原 Go 本地查询、节点原始 key 编码、索引间隙和严格验证方法绑定 | 节点身份目录并非共识证明；不接受重复/歧义绑定 |
| JSON/JWT VC/VP 签发与验证 | 七类标准 key、56 个 key/scheme 组合、286 个冻结 Go 签名；280 个新鲜 Swift 创建结果交 Go 验证 | 验签回执说明实际认证的已知字段；嵌套凭证需单独验证，外层成功不代替内层 |
| 状态与生命周期 | 48 组草稿、24 笔签名交易、34 组状态决策，P224/SM2 各一笔代付交易 | 固定配置合约、成功 VM、精确状态 1；不复现索引/溢出/失败状态错误 |
| Swift 风格与并发 | 不可变 Sendable 模型、async 签名/目录/网络、可注入时钟和 ID、opaque signer、显式广播 | 同步纯构造不做 I/O；签名前固定 payer/ExtraSigners，超时保留 hash、不自动重试 |
| 原 Go 测试数据 | 直接提取注释中的四个静态 JSON/JWT 样例，复用 RelationshipCredential 数据，并分类固定输入导出/新增边界 | 46 个原测试索引保留；不调用 Init() 或读取原钱包，不声称运行原链上测试 |

独立宿主增量 `ONT_STAGE8_HOSTED=1 bash Tools/verify-keychain-host.sh 04E8D21D-58EC-46F3-BA72-8E21F9369927` 已通过：168 项实际测试、零失败/跳过/预期失败/运行时警告，包含原有 140 项和 28 项凭证测试。实际结果为 `.tools/keychain-host.W4k5xL/Result.xcresult`，日志 `.tools/stage8-hosted-increment.log`。这次独立执行不替代完整 0–8 门禁。

`Tools/verify-stage8.sh` 将先从新源码快照运行完整阶段 0–7，再运行六个凭证门禁，最后运行全部 168 项宿主测试。`check-stage8.py` 核对声明、字段、原测试场景映射、Go 基准、fixture 来源、每次新鲜 Swift 输出、无自有编译警告、指定 UDID，并重新读取 xcresult 和宿主权限；源文件与门禁发生变化必须完整重跑。

Swift 6.1 配套环境、实际 iOS 16、真机、真实节点/部署凭证合约/资产/共识、远程 CI 仍是独立的发布验证项。当前只使用 Xcode 27.1 / Swift 6.4 和 iOS 27.1 模拟器；SDK 最低 iOS 16 保持。完整门禁现已通过，后续进入阶段 9；整体目标保持未完成。

## 完整门禁实际结果（2026-10-27）

`bash Tools/verify-stage8.sh 04E8D21D-58EC-46F3-BA72-8E21F9369927` 退出 0；完整日志 `.tools/stage8-acceptance.log`，运行目录 `.tools/stage8-gate.ghJUHt`。本轮从同一源码快照运行阶段 0–7 全部门禁，实际执行 78 项及 140 项前置宿主测试、62 项 WebSocket 主机测试，并完成各阶段 Go 双向互通与 iOS 目标构建。

六个凭证门禁的实际测试分别为编码 8、时间 2、转换 4、密钥 5、签发验签 8、生命周期 5；包含主包和扩展包，均无失败/跳过，新生成的 Swift 输出已由 Go 核对。最后执行 168 项宿主测试，包含全部 28 项凭证测试，零失败、零跳过、零预期失败、零运行时警告。最终 xcresult 为 `.tools/keychain-host.UbFlSu/Result.xcresult`，由检查器重新读取并核对指定 UDID、宿主权限与本机网络配置。

开始和结束源码/工具/清单快照一致，Go 基准干净且固定；770 项声明及 46 个原测试索引保留，累计映射 749/770，剩余 21 项均属于阶段 9。自有代码无编译/并发警告；第三方 BigInt 清单与 AppIntents 工具提示按既有边界单列。精确结果、工具链、哈希、前置阶段、宿主结果和未验证项保存于 `validation/stage8-local-acceptance.json`。CI 已接入完整 0–8 命令，未声称远端执行。

错误 UDID 实际拒绝记录在 `.tools/stage8-invalid-udid.1cmqq57b/rejection.log`；拒绝发生在创建快照和写入通过文件之前。模拟器及本地服务清理另按实际检查记录。历史增量 JSON 中的 pending 是对应提交时的状态，本完整验收记录是本阶段当前执行结论。

清理检查：指定模拟器已恢复 Shutdown；进程表中无本轮 HTTP/WebSocket 测试 peer。未修改用户服务配置或生产资产。
