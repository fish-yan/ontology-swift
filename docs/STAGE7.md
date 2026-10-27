# 阶段 7：WebSocket

状态：当前 Xcode 本机完整验收通过，83/83 项声明及相关字段已映射；完整前置回归、62 项主机测试及 140 项 iOS App 宿主测试通过。范围、原始证据与发布边界见 STAGE7-AUDIT.md。

## 当前实现

- `WebSocketSession` actor 统一保存连接代次、唯一请求 ID、待处理 continuation、串行写队列与超时任务。一个连接只有一个 reader 和一个 writer，响应可乱序返回。
- 请求截止时间从排队前开始计算，包含排队和写入时间。取消已发送请求清理等待者；中断正在写入的请求时关闭连接，完成其他等待者；不自动重发请求或交易。
- 写入尚未返回时，即使响应提前到达，仍保留写入截止任务，避免永久阻塞后续请求。
- 限制待处理请求数量、排队字节、请求字节与响应字节。关闭幂等、终止所有等待者；显式关闭后不能重连。远端断线后默认按受控退避自动重连，也支持调用方手动 `connect()`。`connect()` 在有已确认订阅快照时等待一次恢复确认才返回。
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
- 28 类实际调用的网络帧：查询、二次请求的当前区块哈希、三种不支持查询、预执行、广播、三种订阅快照以及 Go 实际定时器触发的 heartbeat（仅采样时将 interval 设为 1 秒）。此基础数据检查补以在线串行更新、失败回滚及重连恢复测试。
- Go 内部 `WSRequest` 含 channel，不能整体 json.Marshal。兼容对象为实际发送的扁平 Params map。随机关联 ID 在采集后统一改成 `fixture-id`；其余值和 JSON 类型保留。
- 正常验证先用 Go 重新采集对照冻结数据，再用 Go 解码和检查 Swift 新产生的响应/过滤器状态/请求记录。大整数使用 `json.Number` 比对，不经浮点数。

运行请求增量验证：

```sh
bash Tools/verify-websocket-requests.sh
```

脚本仅监听 `127.0.0.1` 的临时端口，使用 Go Gorilla 服务测试 Foundation 的真实握手、收发、拒绝跳转、拒绝握手、超长数据、非法消息和远端关闭；保存每次独立日志并退出时关闭自己启动的服务。测试包含 64 个并发请求的反序响应、串行写、超时、取消、关闭、容量限制、握手中断及无请求时对象释放。无环境变量时七项真实传输测试禁用；该脚本显式开启，要求实际运行。

数据分类、来源索引及不存在直接上游 WebSocket 测试的说明见 `websocket-fixture-provenance.json`；不将派生数据标为原始 Go 测试固定数据。

新增 `websocket-push.json` 复用冻结 `core.json` 数据，由 Go 实际执行 WSClient 使用的四类 utils 解析器，提供 25 组有效/非法推送向量。Swift 的类型化字段摘要和无损原始 JSON 再由 Go 反验；JSON 区块是修复 Go 缺失分发的显式新增场景。

当前共 62 项 WebSocket 测试，全部在回环开启时实际执行，包含 7 项 Foundation 真连接测试。这不是完整阶段 7 门禁，也不代替阶段 0–6 完整门禁、模拟器 App 运行或发布环境检查。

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

## 心跳与自动重连

- 默认启用 JSON `heartbeat`，不是 RFC6455 ping。interval 为 60 秒、接收空闲 timeout 为 300 秒，保留 Go 默认值；`setHeartbeatInterval` / `setHeartbeatTimeout` 可在连接中调整。所有正常收到的消息都会推迟下一次心跳，与 Go 的活跃消息行为一致。
- 心跳走相同的有界、串行写队列和请求关联，使用普通请求 timeout。没有回复时只保留一个待处理探针；探针超时后可继续下一次探测，真正达到接收空闲 timeout 才关闭静默连接。写入被阻塞时仍有既有写入截止保护。
- 默认自动重连策略为初始 1 秒、指数退避、最大 30 秒、无限次；可传入 `WebSocketReconnectPolicy` 设置正数次数上限，或传 nil 禁用。与 Go 每秒 tick/300 秒空闲重连不同，Swift 立即处理 reader/write 故障并受控退避；到达次数上限发送 `reconnectExhausted`，不忙循环。
- 构造不连接。显式 `connect()` 的初次网络失败仍抛错，默认策略同时安排后台重试。成功建立连接且所需订阅恢复确认后，退避计数归零。恢复被节点拒绝时继续退避，不将一次握手成功误当成恢复完成。
- 自动重连仅重建传输和恢复一次已确认的完整订阅快照，不重发任何等待中的查询、预执行或交易；调用方保留失败结果，广播继续由 NodeClient 保留本地交易哈希。
- `setReconnectPolicy(nil)` 取消排队重试、自动握手或自动恢复；已健康连接保持使用。再启用策略可以继续已有连接意图。取消调用方的 `connect()`（包括恢复中取消）会清除该连接意图；之后需重新显式 connect。关闭是终态，等待活动连接尝试取消及资源清理完成。
- 生命周期流另有 `reconnectScheduled(attempt:delay:)` 和 `reconnectExhausted(attempts:)`。自定义时钟须单调并响应取消；检测到时钟/Duration 边界错误后停止该维护循环，避免立即失败导致重连忙循环。
- 后台定时器和连接尝试不跨 sleep、握手或订阅回复持有 session。内部心跳/恢复回复由 actor 待处理项管理，不依赖持有 actor 的长生命周期 Task；已测对象释放时取消待处理心跳、重试、自动握手和自动恢复。
- 如需完全手动连接测试，可传 `heartbeatEnabled: false, reconnectPolicy: nil`。业务默认使用正常维护策略；原请求/订阅测试显式隔离自动维护行为，另有默认策略专项及真实 Foundation 维护测试。

```swift
let policy = try WebSocketReconnectPolicy(
    initialDelay: .seconds(1), maximumDelay: .seconds(30), maximumAttempts: 10)
let session = try WebSocketSession(endpoint: endpoint, reconnectPolicy: policy)
try await session.connect()
// Application owns the session lifetime.
await session.close()
```

## 完整门禁与后续阶段

`bash Tools/verify-stage7.sh SIMULATOR_UDID` 顺序执行完整阶段 0–6、WebSocket 主机/Go 反验和 140 项 App 宿主测试；要求原始结果、源码快照、UDID 与权限全部匹配。本机已通过，原始记录见 `validation/stage7-local-acceptance.json`。

底层 `WebSocketConnection.isConnected` 支持独立查询状态，transport 错误在返回前关闭并更新状态。`OntologySDK(webSocketEndpoint:)` 提供默认维护策略的聚合构造入口；高级配置可自行创建 session 并传给 NodeClient。完整构造器、类型、回调及 exported fields 适配见 `stage7-api-responsibilities.json`。应用持有自己的处理闭包/消费者任务，不通过 SDK getter 取回可变回调；SDK 不复现 Go 默认回调的 stdout 输出。

现在允许进入凭证阶段 8，随后继续 Layer2 阶段 9；最低环境、真机及最终发布要求保持不变。

历史增量提交为 `0b14fbd`（请求）和 `d7908a8`（订阅/事件）。心跳与自动重连增量证据见 `validation/stage7-maintenance-increment.json`；最终完整验收见 `validation/stage7-local-acceptance.json`，覆盖为 83/83，累计 686/770。
