# 阶段 7：WebSocket

状态：请求、底层传输、在线订阅、手动重连的快照恢复、类型化事件及生命周期流已实现。心跳、自动重连调度和完整阶段门禁仍待完成，阶段 7 尚未验收。

## 当前实现

- `WebSocketSession` actor 统一保存连接代次、唯一请求 ID、待处理 continuation、串行写队列与超时任务。一个连接只有一个 reader 和一个 writer，响应可乱序返回。
- 请求截止时间从排队前开始计算，包含排队和写入时间。取消已发送请求清理等待者；中断正在写入的请求时关闭连接，完成其他等待者；不自动重发请求或交易。
- 写入尚未返回时，即使响应提前到达，仍保留写入截止任务，避免永久阻塞后续请求。
- 限制待处理请求数量、排队字节、请求字节与响应字节。关闭幂等、终止所有等待者；显式关闭后不能重连。当前远端断线后仅支持调用方手动 `connect()`，自动重连尚未实现。`connect()` 在有已确认订阅快照时等待一次恢复确认才返回。
- `URLSessionWebSocketConnector` 使用临时 URLSession、系统 TLS 验证、握手超时和消息大小限制；禁用缓存、凭据和 cookie，不跟随 HTTP 跳转。只接受 ws/wss、无内嵌凭据与 fragment 的 URL。
- `WebSocketSession: NodeQueryClient` 适配查询、预执行、显式广播；三个 Go 本就不支持的跨链查询在 I/O 前报错。`NodeClient` 继续提供类型化解码及广播失败保留本地哈希的行为。
- `OntologySDK(node: NodeClient(backend: session))` 共享同一 actor；`webSocketClient` 取得该实例。构造不建立连接、不广播。
- `WebSocketRequest`、`WebSocketResponse` 和 `WebSocketSubscriptions` 值模型保留 Go 字段格式、类型与拼写；响应及自定义请求参数保留未知 JSON 字段。过滤器用 UTF-8 字节比较，区分 Go 中不相等的组合/分解 Unicode 字符串。

```swift
let session = try WebSocketSession(endpoint: URL(string: "wss://node.example/ws")!)
let sdk = try OntologySDK(node: NodeClient(backend: session))
try await session.connect()
let height = try await sdk.node.currentBlockHeight()
await session.close()
```

## Go 向量和本机验证

`Tests/OntMigrationTests/Fixtures/websocket.json` 来源于固定提交 `7be3a87f67896f1f18a0c404107896d244d00f4a` 的实际 SDK 执行，不运行真实节点、不新增签名、不广播资产：

- 42 个 Go 常量/默认值，38 个协议值和另外 4 个上层事件标签均由 Swift 验证。
- 19 组响应：空值、缺失字段、错误类型、整数范围、大整数、未知扩展字段、远端错误和歧义大小写别名。歧义别名按已记录的 SDK JSON 规则拒绝，避免依赖字典遍历顺序。
- 10 组过滤器状态：去重、删除、不存在项、空字符串和不同 UTF-8 编码。状态采样复制 Go slice，避免后续修改污染之前的期望。
- 27 类实际调用的网络帧：查询、二次请求的当前区块哈希、三种不支持查询、预执行、广播、三种订阅快照。此基础数据检查补以在线串行更新、失败回滚及重连恢复测试。
- Go 内部 `WSRequest` 含 channel，不能整体 json.Marshal。兼容对象为实际发送的扁平 Params map。随机关联 ID 在采集后统一改成 `fixture-id`；其余值和 JSON 类型保留。
- 正常验证先用 Go 重新采集对照冻结数据，再用 Go 解码和检查 Swift 新产生的响应/过滤器状态/请求记录。大整数使用 `json.Number` 比对，不经浮点数。

运行请求增量验证：

```sh
bash Tools/verify-websocket-requests.sh
```

脚本仅监听 `127.0.0.1` 的临时端口，使用 Go Gorilla 服务测试 Foundation 的真实握手、收发、拒绝跳转、拒绝握手、超长数据、非法消息和远端关闭；保存每次独立日志并退出时关闭自己启动的服务。测试包含 64 个并发请求的反序响应、串行写、超时、取消、关闭、容量限制、握手中断及无请求时对象释放。无环境变量时三项真实传输测试禁用；该脚本显式开启，要求实际运行。

数据分类、来源索引及不存在直接上游 WebSocket 测试的说明见 `websocket-fixture-provenance.json`；不将派生数据标为原始 Go 测试固定数据。

新增 `websocket-push.json` 复用冻结 `core.json` 数据，由 Go 实际执行 WSClient 使用的四类 utils 解析器，提供 25 组有效/非法推送向量。Swift 的类型化字段摘要和无损原始 JSON 再由 Go 反验；JSON 区块是修复 Go 缺失分发的显式新增场景。

当前共 35 项 WebSocket 测试，全部在回环开启时实际执行，包含 3 项 Foundation 真连接测试。这不是完整阶段 7 门禁，也不代替阶段 0–6 完整门禁、模拟器 App 运行或发布环境检查。

## 已确认的 Go 差异

- 修复超时后待处理映射残留、并发写入未串行化、已关闭对象重复关闭 panic 等生命周期问题。
- Go 回调 setter 在持有写锁后再次调用读取同一锁的 getter，存在死锁；向量采集不调用这些 setter。Swift 已以独立生命周期异步流替代可变回调；完整 Go 公共类型/回调映射将在阶段验收前审计。
- 当前区块哈希用两个新的关联 ID 请求，避免 Go 复用 ID 后旧请求清理可能删除新请求。
- 拒绝覆盖 Id/Action/Version 的保留参数及错配的响应 Action，避免污染请求关联。
- Go 删除过滤器失败后再追加回数组可能改变原顺序；Swift 保留原快照。推送的 Error 非零时按远端失败处理，避免 Go 在该分支忽略错误码后分发为有效数据。

## 在线订阅与事件

- `setSubscribed(_:enabled:)` 管理原始区块、JSON 区块、交易哈希与合约事件；`addContractFilter`、`removeContractFilter` 修改过滤器；`replaceSubscriptions` 替换完整快照。所有更新共用可取消、有容量上限的 FIFO，使用收到确认后的最新快照构造下一次请求。
- `subscriptions` 只显示已成功确认的状态。节点明确拒绝时保留原值和过滤器顺序；超时或取消可能发生在服务端已经应用之后，因此断开连接，后续从上一份已确认状态恢复。排队任务的取消不发送数据、不影响正在处理的更新。
- 手动重连的恢复请求持有同一个订阅队列许可，后续更新排队等候；一次连接只恢复一次完整快照，显式关闭、取消与失败都会释放等待者。
- `events(actions:bufferCapacity:)` 返回独立的 `AsyncThrowingStream<WebSocketEvent, Error>`。默认事件缓冲 1024 项，与 Go 通道容量一致；可指定更小缓冲；每个 session 默认最多 32 个事件/生命周期观察者。资源上界由流数量、缓冲事件数及帧大小共同约束。
- `WebSocketEvent.Payload` 提供 `rawBlock`、`jsonBlock`、`blockTransactions`、`notify` 和 `log`。数值及未知字段保留在 `response` 中；收到的区块仅做结构解码，不认证共识。扩展公钥算法可通过 session 的 `context` 注入。
- 每个流由一个消费者迭代；多消费者分别创建流。超出缓冲容量时，该流以 `streamOverflow` 结束，不静默丢失推送，也不阻塞 reader 或其他流。已有缓冲内容可先被读出，然后抛出错误。
- 取消迭代任务移除本地观察者；观察流与节点订阅显式分离，不隐式改变共享 session 的远端订阅。需要退订时显式 `setSubscribed(..., enabled: false)`。关闭 session 正常结束所有流；远端断线保留流供重连后继续使用。
- `lifecycleEvents` 提供初始状态、后续连接状态、错误及 `subscriptionsRestored`。`.connected` 表示传输已建立；有恢复任务时，使用 `subscriptionsRestored` 或等待 `connect()` 返回确认恢复完成。默认生命周期缓冲 64 项。
- 其他请求与推送解析相互独立：非法推送载荷和未知 action 发送到生命周期错误流，不污染事件流或断开健康连接；非法外层消息仍断开连接。

```swift
func observeContractEvents(endpoint: URL) async throws {
    let session = try WebSocketSession(endpoint: endpoint)
    let events = try await session.events(actions: [.notify, .log], bufferCapacity: 64)
    do {
        try await session.connect()
        try await session.setSubscribed(.events, enabled: true)
        for try await event in events {
            print(event.category.rawValue)
        }
    } catch {
        await session.close()
        throw error
    }
    await session.close()
}
```

## 进入验收前仍需完成

1. 可注入时间的心跳与接收空闲超时、受控自动重连及失败退避；取消或关闭后不再建立连接；广播始终不重发。
2. 生命周期回调的完整替代映射审计，补齐底层 WebSocket 公共类型/构造器与心跳相关声明；剩余 19 项阶段 7 映射不提前标记完成。
3. 整合完整阶段 0–6 前置回归、iOS 宿主运行及自动重连/心跳覆盖，形成正式阶段 7 门禁与验收记录。
4. 完整阶段 7 验收后进入凭证阶段 8 和 Layer2 阶段 9，保留最低环境、真机及最终发布要求。

请求增量历史提交为 `0b14fbd`。本次订阅/事件增量记录见 `validation/stage7-subscription-increment.json`；覆盖为 64/83，累计 667/770，不能据此视为阶段已验收。
