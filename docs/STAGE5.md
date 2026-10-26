# 阶段 5：网络与常用合约（进行中）

阶段 4 已通过当前工具链本机验收，本阶段开始 HTTP 网络层迁移。已提供完整原始 HTTP 操作接口；类型化 ClientMgr 替代、SDK 聚合、广播超时的 hash 信息、出块等待、ONT/ONG V1/V2、OEP4 及合约部署/调用服务仍待完成，不能将当前增量视为阶段 5 验收。

## HTTP 配置与传输

- RPCClient / RESTClient 用不可变 endpoint、HTTPClientLimits 和 any HTTPTransport 初始化，替代 Go 先构造再 SetAddress / SetHttpClient 的可变配置。要求显式 http/https URL，拒绝无 host 或 user/password URL；不默默补 http://。
- 默认 URLSessionHTTPTransport 使用系统 Foundation，300 秒默认超时、每 host 最多 5 个连接。ephemeral 配置关闭 cookie、credential storage 和缓存，不新增第三方依赖。自定义传输协议覆盖原 SetHttpClient 的注入能力。
- 实际读取使用 URLSession.AsyncBytes，先检查已知 Content-Length，再逐步限制响应体；不先无界缓存再检查。默认请求最多 4 MiB、响应 40 MiB，JSON 字符串与总字节一致，另外保留深度/值数限制。标准原始提交还受 1 MiB 交易上限约束。
- SDK 不重试请求；默认 delegate 不跟随重定向，避免 POST 被隐式重新发送。检查非 2xx HTTP 状态，并保留 URLError。网络栈的内部行为不能替代交易广播服务的超时核对；完整广播 hash 错误模型尚待实现。
- 编码和网络派发前、响应返回后检查取消。RPC ID 使用独立 actor，复制 client 共享该 actor；自动 ID 用实例 UUID + 顺序号，可显式提供字符串 ID。SDK 不整体 MainActor，不使用不安全 Sendable 标注。

## RPC / REST 线格式

NodeQueryClient / NodeQuery 覆盖 Go OntologyClient 的全部 21 个只读操作，以及显式 submit(serializedTransaction:preExecute:)。参数使用 Address、Hash256、UInt32、Data 和无损 JSONNumber；查询返回 JSONValue，完整高层类型转换将在 ClientMgr 替代中提供。

RPC 使用 jsonrpc=2.0、字符串 id、method 和数组 params；Ontology 响应的 error 是 Int64 标量、desc 是字符串，完整 error 对象属于不同协议，不混用。校验 ID，拒绝 missing result / ambiguous case aliases；未知额外字段保留在 result 中，显式 result:null 不同于缺失。error/desc 为 null 时按 Go 零值规则处理。RPC height=count-1 拒绝 count=0，修复 Go UInt32 下溢。

REST 保留 Go API 路径、raw=1/0 和 preExec=1。POST 仍为 Action/Version/Type/Data 大写字段（含 Type:0）。基础 endpoint 的 path 被操作路径替换；没有操作 query 时保留 base query，有操作 query 时替换它，与 Go 保持一致。动态 path segment 单独转义；query 使用 Go url.Values 风格排序及 form 转义，避免 + / & 等字符被重解释。REST 响应检查 action/version 的字符串形状。

REST 的 currentBlockHash 先读 height 再读 hash；RPC 直接 getbestblockhash。crossStatesProof / crossStatesLeafHashes / crossChainMessage 在 REST 中不支持，派发前直接报错，保持原行为。storeProof 只提供传输查询，不等于阶段 9 的 Layer2 状态根/证明验证。

低层 submit 只在显式调用时发送，preExecute 参数必须由调用方选择；构造交易和创建 client 不发送请求。它尚未替代完整 SendTransaction/PreExecTransaction 服务，也不认证查询响应或证明。

## 固定数据与验证

http-wire.json 由锁定 Go SDK 对 httptest 本地服务的实际调用导出：53 个操作（包括 REST 不支持时无请求）、30 个 response 场景。请求覆盖完整操作表、UInt32.max、非对称 hash/address 字节、空 storage key、跨链数字、预执行/提交、base path/query；响应包含 UInt64.max、大小写字段、null、remote error、missing/id/status/alias/type 错误。全部为明确标注的确定性派生数据，交易 bytes 复用已有 Go draft fixture，不冒充原测试网输出。

Swift 使用可注入传输逐项生成实际请求和结果，再交回 Go 比较 path/query、方法、JSON body 和无损数字。额外测试并发 100 个 ID、取消前/中、资源上限和 URL 转义。真实 URLSession 测试只访问 Tools/http-test-server.py 启动的 127.0.0.1 临时端口，核对成功、重定向、503、超时、Content-Length / EOF-stream 大小限制，以及请求次数，不访问任何节点或资产。

```sh
bash Tools/verify-http-clients.sh
```

门禁创建独立回环服务，退出时只停止自己的 PID，保留日志；运行完整主包/扩展测试、Go 固定/实际输出比较、格式和两个 generic iOS Simulator 构建。CI 先运行阶段 0–4 统一门禁，再用 --after-stage4 复用其实际输出，只补跑真实 URLSession 测试，避免重复高开销 KDF。

九个声明映射见 client-coverage.json，总覆盖 288/770。后续六项 SDK 服务继续 pending。阶段 4 验收脚本只要求既有覆盖不回退，并允许后续阶段增加实现；历史 stage4-local-acceptance.json 保留当时 279/770 和源码快照。

当前没有真实区块链节点、网络共识、交易广播、iOS HTTP runtime 或真机结果。HTTP 默认系统安全策略由宿主 App 管理，实际 http 地址可能需要其 ATS 配置；SDK 不修改宿主 Info.plist。完整阶段 5 和最终发布门槛不变。
