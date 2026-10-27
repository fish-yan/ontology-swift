# 阶段 7 验收审计

状态：当前 Xcode 本机完整验收通过，允许进入阶段 8。最终发布环境和整体迁移目标仍未完成。

## 要求与证据

| 要求 | 实现与验证 | 边界 |
| --- | --- | --- |
| Go 请求/响应数据兼容 | 42 个常量、19 组响应、10 个过滤器状态、28 类真实请求（含 Go 实际定时器触发的心跳）；Swift 新输出由 Go 反验 | 异步关联 ID 改为唯一值；不复现 Go 同 ID 清理竞态 |
| 推送与无损数据 | 25 组 Go 派生数据/边界，11 组 Go 有效、12 组 Swift 有效（含修复 JSON 区块分发）；原始 JSON 与解码字段分别检查 | JSON 区块是已记录的 Go 缺失 handler 修复；收到区块不认证共识 |
| 请求并发与清理 | 64 个请求反序响应、单 writer、队列/消息上限、取消、超时、关闭、写入阻塞及错配 Action | 断线完成所有等待者，不重新排队交易或其他请求 |
| 订阅与恢复 | FIFO 更新已确认快照、失败不改顺序、排队及提交中取消、恢复中关闭；真实服务检查每连接一次恢复 | 不将不确定服务端状态作为成功；恢复上一份确认快照 |
| 心跳与重连 | 60/300 秒默认值、可注入单调时钟、活跃消息推迟心跳、单探针、退避上限/耗尽、取消连接意图、策略停止 | 初次连接失败抛错并可后台重试；显式取消/关闭停止对应连接意图 |
| 事件与生命周期 | 独立 AsyncThrowingStream、过滤、缓冲区溢出只终止该观察者、取消、连接状态和错误 | 一流一消费者；应用持有处理任务，不提供可变回调 getter |
| 底层连接 API | 公开 connector/connection、isConnected、send/receive/close；真实服务、UTF-8 拒绝及远端关闭测试 | close 是本地取消和清理，不冒充远端关闭确认或 Go socket syscall 错误 |
| SDK 聚合 | `OntologySDK(webSocketEndpoint:)`、`webSocketClient`、不可变 `using`、crypto context 注入 | 构造不连接/广播；多个 backend 通过多个 SDK/session 引用保留 |
| 公共声明与字段 | 83 项声明及五组 exported fields 的迁移职责记录于 stage7-api-responsibilities.json | 映射完成与执行验收分开；不把类型名字映射视为全部行为已验证 |

覆盖/职责 JSON 是正式执行前生成的接口审计快照；其门禁待运行说明不是最终验收状态。最终执行状态由本审计及 `validation/stage7-local-acceptance.json` 记录，完整门禁在通过前不会写出该验收文件。

## 完整门禁

```sh
bash Tools/verify-stage7.sh 04E8D21D-58EC-46F3-BA72-8E21F9369927
```

门禁依次运行完整阶段 0–6（包括各算法/钱包/交易/合约的 Go 双向验证、主包/扩展包及 iOS 构建、78 项原有 App 宿主测试），再运行 WebSocket 主机测试与 Go 反验，最后运行包含原有测试的 140 项 App 宿主测试。原始 Go SDK 提交固定为 `7be3a87f67896f1f18a0c404107896d244d00f4a`，原 770 项声明及 46 个 Go 测试索引保留。

验收器检查开始时和结束时源码/门禁/映射快照一致；核对新产生的 Swift witnesses；重新读取 xcresult、指定 UDID、宿主 Keychain entitlements 与仅本机网络 ATS 设置；要求 140 项实际通过，零失败、零跳过、零预期失败及零运行警告。CI 已切换至该完整命令，远端未执行。

第一轮执行中，阶段 0–6 与 WebSocket 主机测试已通过，App 宿主生成器因错误的源文件数量下限拒绝启动。已改为检查八个必要文件的明确清单，未减少 62 项 WebSocket 或 140 项宿主要求；该失败轮次未生成阶段 7 验收记录。修复后必须从新源码快照完整重跑。

## 本轮实际结果（2026-10-27）

- 完整命令退出 0；日志 `.tools/stage7-acceptance.log`，独立运行目录 `.tools/stage7-gate.SejXIC/`。阶段 0–6 全部门禁、密码学/钱包/交易/合约双向 Go 互通、主包/扩展包回归及 iOS generic 构建均通过。
- WebSocket 主机 62 项实际通过，零跳过；其中 7 项 Foundation 真连接测试。Go 反验 Swift 新生成的 19 组响应、10 个过滤状态、28 类请求、25 组推送结果；冻结签名没有重生成。
- App 宿主在 iPhone Duo / iOS 27.1、UDID `04E8D21D-58EC-46F3-BA72-8E21F9369927` 实际运行 140 项（原有 78 项 + 本阶段 62 项），零失败、零跳过、零预期失败、零运行警告。xcresult 为 `.tools/keychain-host.eOqply/Result.xcresult`，实际结果和宿主权限已由验收器二次读取。
- 源码/工具/映射开始与结束快照一致，83/83 阶段声明闭合，累计 686/770；原声明身份和 46 个 Go 测试索引保留。自有 Swift 编译/并发无警告；第三方 BigInt 清单与 Xcode AppIntents 工具提示按已有边界单独记录。
- 模拟器从 Shutdown 启动并恢复 Shutdown，本机 WebSocket peer 均退出。错误 UDID 的验收尝试实际被拒绝，未生成通过文件，日志 `.tools/stage7-negative-udid.log`。
- 原始真实结果、工具链、源码 SHA256、前置阶段及未验证项保存于 `validation/stage7-local-acceptance.json`。覆盖统计不能代替这些运行证据。

## 发布边界

当前本机环境为 Xcode 27.1 / Swift 6.4；iOS App 宿主运行目标是 iOS 27.1 模拟器。SDK 保留 Swift tools 6.1、Swift 6 模式及 iOS 16 最低部署版本。Swift 6.1 配套环境、iOS 16 实际运行、真机、真实节点/资产/共识和远端 CI 均是单独的未完成验证。

阶段 8 凭证、阶段 9 Layer2/最终发布保留原定全部范围。阶段 7 的完整门禁和实际结果已全部通过，现在允许进入阶段 8；整体迁移目标尚未完成。
