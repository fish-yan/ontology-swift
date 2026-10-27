# 阶段 7：WebSocket

状态：请求、协议和底层传输增量已实现；阶段 7 尚未验收。继续保留心跳、自动重连、订阅恢复、过滤器在线更新、事件流与生命周期事件的原定范围。

## 当前实现

- `WebSocketSession` actor 统一保存连接代次、唯一请求 ID、待处理 continuation、串行写队列与超时任务。一个连接只有一个 reader 和一个 writer，响应可乱序返回。
- 请求截止时间从排队前开始计算，包含排队和写入时间。取消已发送请求清理等待者；中断正在写入的请求时关闭连接，完成其他等待者；不自动重发请求或交易。
- 写入尚未返回时，即使响应提前到达，仍保留写入截止任务，避免永久阻塞后续请求。
- 限制待处理请求数量、排队字节、请求字节与响应字节。关闭幂等、终止所有等待者；显式关闭后不能重连。当前远端断线后仅支持调用方手动 `connect()`，自动重连尚未实现。
- `URLSessionWebSocketConnector` 使用临时 URLSession、系统 TLS 验证、握手超时和消息大小限制；禁用缓存、凭据和 cookie，不跟随 HTTP 跳转。只接受 ws/wss、无内嵌凭据与 fragment 的 URL。
- `WebSocketSession: NodeQueryClient` 适配查询、预执行、显式广播；三个 Go 本就不支持的跨链查询在 I/O 前报错。`NodeClient` 继续提供类型化解码及广播失败保留本地哈希的行为。
- `OntologySDK(node: NodeClient(backend: session))` 共享同一 actor；`webSocketClient` 取得该实例。构造不建立连接、不广播。
- `WebSocketRequest`、`WebSocketResponse` 和 `WebSocketSubscriptions` 值模型保留 Go 字段格式、类型、拼写及未知 JSON 字段。过滤器用 UTF-8 字节比较，区分 Go 中不相等的组合/分解 Unicode 字符串。

```swift
let session = try WebSocketSession(endpoint: URL(string: "wss://node.example/ws")!)
let sdk = try OntologySDK(node: NodeClient(backend: session))
try await session.connect()
let height = try await sdk.node.currentBlockHeight()
await session.close()
```

## Go 向量和本机验证

`Tests/OntMigrationTests/Fixtures/websocket.json` 来源于固定提交 `7be3a87f67896f1f18a0c404107896d244d00f4a` 的实际 SDK 执行，不运行真实节点、不新增签名、不广播资产：

- 42 个 Go 常量/默认值，其中 38 个协议值在当前 Swift 请求增量中验证；另外 4 个面向上层事件的标签等待事件流实现。
- 19 组响应：空值、缺失字段、错误类型、整数范围、大整数、未知扩展字段、远端错误和歧义大小写别名。歧义别名按已记录的 SDK JSON 规则拒绝，避免依赖字典遍历顺序。
- 10 组过滤器状态：去重、删除、不存在项、空字符串和不同 UTF-8 编码。状态采样复制 Go slice，避免后续修改污染之前的期望。
- 27 类实际调用的网络帧：查询、二次请求的当前区块哈希、三种不支持查询、预执行、广播、三种订阅快照。这里只验证订阅请求数据，尚未实现在线订阅生命周期。
- Go 内部 `WSRequest` 含 channel，不能整体 json.Marshal。兼容对象为实际发送的扁平 Params map。随机关联 ID 在采集后统一改成 `fixture-id`；其余值和 JSON 类型保留。
- 正常验证先用 Go 重新采集对照冻结数据，再用 Go 解码和检查 Swift 新产生的响应/过滤器状态/请求记录。大整数使用 `json.Number` 比对，不经浮点数。

运行请求增量验证：

```sh
bash Tools/verify-websocket-requests.sh
```

脚本仅监听 `127.0.0.1` 的临时端口，使用 Go Gorilla 服务测试 Foundation 的真实握手、收发、拒绝跳转、拒绝握手、超长数据、非法消息和远端关闭；保存每次独立日志并退出时关闭自己启动的服务。测试包含 64 个并发请求的反序响应、串行写、超时、取消、关闭、容量限制、握手中断及无请求时对象释放。无环境变量时两项真实传输测试禁用；该脚本显式开启，要求实际运行。

这不是完整阶段 7 门禁，也不代替阶段 0–6 回归、模拟器运行或发布环境检查。

## 已确认的 Go 差异

- 修复超时后待处理映射残留、并发写入未串行化、已关闭对象重复关闭 panic 等生命周期问题。
- Go 回调 setter 在持有写锁后再次调用读取同一锁的 getter，存在死锁；向量采集不调用这些 setter。Swift 事件与生命周期接口将用异步流表达，仍待实现。
- 当前区块哈希用两个新的关联 ID 请求，避免 Go 复用 ID 后旧请求清理可能删除新请求。
- 拒绝覆盖 Id/Action/Version 的保留参数及错配的响应 Action，避免污染请求关联。

## 进入验收前仍需完成

1. 可注入时间的心跳与接收空闲超时；受控自动重连及失败退避；取消或关闭后不再建立连接。
2. 完整订阅/退订、原始与 JSON 区块、交易哈希、Notify、Log 分发；支持有界 AsyncThrowingStream 及取消、溢出和关闭清理。
3. 并发订阅更新串行化、过滤器事务更新、恢复一次完整有效快照，无重复订阅；断线时不重发交易。
4. 类型化事件与生命周期通知，覆盖 Go 全部回调能力；Go 推送向量和 Swift→Go 互通。
5. 关闭剩余 33 项阶段 7 映射；完整前置回归、iOS 宿主测试与验收记录。阶段 8、9 在阶段 7 完整验收后开始。
