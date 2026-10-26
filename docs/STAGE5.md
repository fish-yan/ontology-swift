# 阶段 5：网络与常用合约（当前工具链本机验收通过）

阶段 4 已通过当前工具链本机验收。本阶段已提供完整原始 HTTP 操作接口、类型化节点查询、显式预执行/广播、出块等待、NeoVM/WASM 及 ONT/ONG V1/V2 合约服务；SDK 当前服务聚合已实现，公开协议声明已闭合，完整本机阶段门禁及当前 iOS 宿主运行已通过，验收证据与最终发布边界见 STAGE5-AUDIT.md。

## HTTP 配置与传输

- RPCClient / RESTClient 用不可变 endpoint、HTTPClientLimits 和 any HTTPTransport 初始化，替代 Go 先构造再 SetAddress / SetHttpClient 的可变配置。要求显式 http/https URL，拒绝无 host 或 user/password URL；不默默补 http://。
- 默认 URLSessionHTTPTransport 使用系统 Foundation，300 秒默认超时、每 host 最多 5 个连接。ephemeral 配置关闭 cookie、credential storage 和缓存，不新增第三方依赖。自定义传输协议覆盖原 SetHttpClient 的注入能力。
- 实际读取使用 URLSession.AsyncBytes，先检查已知 Content-Length，再逐步限制响应体；不先无界缓存再检查。默认请求最多 4 MiB、响应 40 MiB，JSON 字符串与总字节一致，另外保留深度/值数限制。标准原始提交还受 1 MiB 交易上限约束。
- SDK 不重试请求；默认 delegate 不跟随重定向，避免 POST 被隐式重新发送。检查非 2xx HTTP 状态，并保留 URLError。网络栈的内部行为不能替代交易广播服务的超时核对；高层 NodeClient 广播将本地交易 hash 与原始错误一起返回，供调用方查询。
- 编码和网络派发前、响应返回后检查取消。RPC ID 使用独立 actor，复制 client 共享该 actor；自动 ID 用实例 UUID + 顺序号，可显式提供字符串 ID。SDK 不整体 MainActor，不使用不安全 Sendable 标注。

## RPC / REST 线格式

NodeQueryClient / NodeQuery 覆盖 Go OntologyClient 的全部 21 个只读操作，以及显式 submit(serializedTransaction:preExecute:)。参数使用 Address、Hash256、UInt32、Data 和无损 JSONNumber；查询返回 JSONValue，高层 NodeClient 提供明确的模型与数值类型。

RPC 使用 jsonrpc=2.0、字符串 id、method 和数组 params；Ontology 响应的 error 是 Int64 标量、desc 是字符串，完整 error 对象属于不同协议，不混用。校验 ID，拒绝 missing result / ambiguous case aliases；未知额外字段保留在 result 中，显式 result:null 不同于缺失。error/desc 为 null 时按 Go 零值规则处理。RPC height=count-1 拒绝 count=0，修复 Go UInt32 下溢。

REST 保留 Go API 路径、raw=1/0 和 preExec=1。POST 仍为 Action/Version/Type/Data 大写字段（含 Type:0）。基础 endpoint 的 path 被操作路径替换；没有操作 query 时保留 base query，有操作 query 时替换它，与 Go 保持一致。动态 path segment 单独转义；query 使用 Go url.Values 风格排序及 form 转义，避免 + / & 等字符被重解释。REST 响应检查 action/version 的字符串形状。

REST 的 currentBlockHash 先读 height 再读 hash；RPC 直接 getbestblockhash。crossStatesProof / crossStatesLeafHashes / crossChainMessage 在 REST 中不支持，派发前直接报错，保持原行为。storeProof 只提供传输查询，不等于阶段 9 的 Layer2 状态根/证明验证。

低层 submit 只在显式调用时发送，preExecute 参数必须由调用方选择；构造交易和创建 client 不发送请求。NodeClient 的显式方法在此基础上提供 SendTransaction/PreExecTransaction 服务；两层均不认证查询响应或证明。

## 固定数据与验证

http-wire.json 由锁定 Go SDK 对 httptest 本地服务的实际调用导出：53 个操作（包括 REST 不支持时无请求）、30 个 response 场景。请求覆盖完整操作表、UInt32.max、非对称 hash/address 字节、空 storage key、跨链数字、预执行/提交、base path/query；响应包含 UInt64.max、大小写字段、null、remote error、missing/id/status/alias/type 错误。全部为明确标注的确定性派生数据，交易 bytes 复用已有 Go draft fixture，不冒充原测试网输出。

Swift 使用可注入传输逐项生成实际请求和结果，再交回 Go 比较 path/query、方法、JSON body 和无损数字。额外测试并发 100 个 ID、取消前/中、资源上限和 URL 转义。真实 URLSession 测试只访问 Tools/http-test-server.py 启动的 127.0.0.1 临时端口，核对成功、重定向、503、超时、Content-Length / EOF-stream 大小限制，以及请求次数，不访问任何节点或资产。

```sh
bash Tools/verify-http-clients.sh
```

门禁创建独立回环服务，退出时只停止自己的 PID，保留日志；运行完整主包/扩展测试、Go 固定/实际输出比较、格式和两个 generic iOS Simulator 构建。CI 先运行阶段 0–4 统一门禁，再用 --after-stage4 复用其实际输出，只补跑真实 URLSession 测试，避免重复高开销 KDF。

累计 188 个客户端/合约服务声明映射见 client-coverage.json，总覆盖 467/770；ClientMgr 的 RPC/REST/WS 工厂代理仍待聚合阶段审计，不靠类型声明提前计入完成。阶段 4 历史审计中的 SDK 网络聚合三项已实现；凭证及 Layer2 三项继续按阶段 8/9 pending。阶段 4 验收脚本只要求既有覆盖不回退，并允许后续阶段增加实现；历史 stage4-local-acceptance.json 保留当时 279/770 和源码快照。

当前没有真实区块链节点、网络共识、真实资产广播或真机结果；iOS HTTP 已有受控回环运行证据。HTTP 默认系统安全策略由宿主 App 管理，实际 http 地址可能需要其 ATS 配置；SDK 不修改宿主 Info.plist。阶段 5 本机验收已完成；最终发布门槛不变。


## 类型化节点服务

NodeClient 用不可变 backend 替代可变默认客户端；可注入 RPCClient、RESTClient 或测试实现。查询使用已有 BlockDocument、TransactionDocument、ContractDeployment、SmartContractEvent、Mempool、证明响应模型及新增 CrossStateLeafHashes；不经 Double 转换金额。Go 的 null/空字符串规则在相应入口保留，已知字段的歧义别名拒绝，未知 JSON 扩展字段保留。读取大型区块/合约 hex 直接进行有界解码，不重新经过默认 1 MiB JSON 字符串限制。

preExecute 接受草稿或读取的 document，显式提交 preExecute=true，返回无损 Gas 与 VMResult；不广播。broadcast 接受 SignedTransaction 或 LegacyEthereumTransaction，分别核对签名域或显式 Ethereum chain ID。broadcastUnverified 保留 Go 提交未签/部分签名交易的能力，名称明确表示不作授权保证。所有广播核对返回 hash 是否与本地一致，无自动重试。派发前取消直接抛 CancellationError；一旦开始派发，错误、迟到响应或取消以 BroadcastFailure 保留已知 hash 和 underlyingError。该错误表示需要核对节点状态，不保证节点已经接纳。

```swift
import OntSDK

let endpoint = URL(string: "https://your-node.example/rpc")!
let node = try NodeClient(backend: RPCClient(endpoint: endpoint))
let height = try await node.currentBlockHeight()
let simulation = try await node.preExecute(draft)
// 调用方决定是否发送，draft.signAll 返回已授权的不可变 SignedTransaction。
let signed = try await draft.signAll(using: signers)
do {
    let hash = try await node.broadcast(signed)
} catch let failure as BroadcastFailure {
    // 保存 failure.transactionHash；先查询节点，再决定后续处理。
    throw failure
}
```

waitForBlocks 接受正 timeout/pollInterval 和可注入 NodeClock，默认等两块，显式 blockCount=0 也按 Go 等两块。使用单调时钟，将初次查询及每次轮询的在途请求纳入总 deadline；初次查询错误立即传播，轮询暂时错误忽略，超时带最近高度。高度回退不作无符号减法，避免 Go 的下溢假成功。为准确遵守 deadline，到达截止时不再发起最后一次查询；不同于 Go 把 timeout 截为整秒、至少睡一秒后再查询。底层 backend/clock 必须响应取消，结构化任务组才能在返回前清理所有子任务。

node-client.json 由 Go 实际 ClientMgr + httptest 导出 151 条响应，包含全部类型化读取、预执行及发送；复用 core/transaction-draft 固定数据，新增 scalar/null/非法输入和 Unicode SimpleFold 字段。逐项比较 Swift RPC 结果，并覆盖 REST 支持的服务；生成实际 Swift 投影交回 Go 比较接受状态与字段/字节/hash。投影只比较已知语义字段，将缺省列表规范为空数组；未知字段另由核心模型保留测试覆盖。已知 eventList 浮点丢失样本继续留在 core.json 独立验证，未用修正后的结果冒充原 Go 输出。预执行投影递归比较布尔值与字节转换，包括非法 hex，不使用 Go ResultItem 的空 JSON 对象作为结果证据。

等待测试使用可控单调时钟，覆盖回退、暂时失败、UInt32.max、截止、初次失败、在途请求取消和时钟 waiter 清理；广播覆盖正确/错误 hash、网络超时、取消前/后、签名域不符、显式未验证提交以及预执行标记。当前尚无真实节点接纳或 iOS 网络 runtime 证据。


## NeoVM / WASM 合约服务

OntContracts 的 NeoVMContract 和 WasmVMContract 都是不可变 Sendable 值，持有已选好的 NodeClient 和可选参数限制。invocation/deployment 同步返回 TransactionDraft，不签名、不读取私钥、不联网；preExecute 显式构造零 gasPrice/gasLimit 交易并预执行；invoke/deploy 显式签名后广播。signers 顺序决定 payer 与 ExtraSigners，列表在首次签名前固定，签名域取自 node.signingDomain。仅接收 TransactionSigner 协议，不要求导出私钥；取消、签名失败和编码错误会在广播前返回，派发后的失败沿用 BroadcastFailure。

部署接收 Data 与 DeploymentMetadata，Hex 字符串可由调用方先显式解码。VM 标志固定为对应服务的 NeoVM=1 / WASM=3；NeoVM 的 Go NewDeployNeoVMCodeTransaction 即使传入另一个 VM 的 DeployCode，也会重新编码为 NeoVM，测试已覆盖。Go needStorage 参数没有使用，Swift 不增加无效开关。WASM method 使用 Data 保留 Go 任意字节字符串，普通文字传入 Data("transfer".utf8)。元数据仍保留非 UTF-8 原始字节。

vm-contracts.json 复用 contract-parameters.json 的全部 18 组 NeoVM/WASM 参数（包括原 Go TestUnexportFields），从实际公开构造函数及本地 httptest 预执行请求导出固定字节，明确将随机/时间 nonce 归一到已记录值。6 组部署覆盖两个 VM 的空、Unicode/NUL 与非 UTF-8 元数据；WASM 二进制来自锁定 Go SDK 的 OEP4.wasm。NeoVM 使用公开部署构造函数，WASM 使用其 convenience wrapper 同样调用的固定协议构造函数，未为生成 Go 签名调用成功部署路径。

Go 根据固定测试账户 1/2 的地址计算 payer/ExtraSigners 后的 unsigned/hash，Swift 显式服务测试捕获实际发送的签名交易，交回 Go 检查完整 unsigned 前缀、hash、签名授权与 payload 验证。签名字节本身不要求相等。两个非法部署探针在 Go convenience wrapper 中复现超长名称后忽略构造错误导致的 nil transaction panic；Swift 的元数据构造和服务传播 throws，不尝试签名或发送。

```swift
let contracts = NeoVMContract(node: node)
let draft = try contracts.invocation(
    contract: contractAddress,
    parameters: [.string("balanceOf"), .array([.address(owner)])],
    gasPrice: 0, gasLimit: 0)
let estimate = try await node.preExecute(draft)
// 发送必须显式调用 contracts.invoke 或自行签名后 node.broadcast。
```

测试另覆盖参数字节上限、WASM code 超限、签名拒绝、空签名者、取消前拒绝、节点拒绝单次派发、预执行错误传播、Layer2 签名域和去重后的 ExtraSigners。构造函数接受的是部署数据，不执行或模拟 VM；Go 反验中的 WASM 模块静态校验也不证明链上执行结果。没有访问真实节点，没有发起实际部署或使用资产。


## 原生 ONT / ONG 服务

NativeContract 提供通用 invocation/preExecute/invoke，继续保持构造、预执行与广播分离。NativeTokenContract 用 asset=.ont/.ong 和 format=.v1/.v2 选择 Go 两个资产的全部方法，避免复制两套同构封装。format 只决定 transferV2、allowanceV2 等方法后缀，contractVersion 默认仍为 0；name/symbol 不添加 V2。所有金额均为合约基本单位的 BigInt，不使用浮点或自动换算精度。V1 输入必须落在 UInt64 范围，V2 构造保留 Go signed BigInt 编码（包括负值），编码成功不表示合约会接受该金额。

transferDraft/multiTransferDraft/transferFromDraft/approveDraft/withdrawalDraft 返回不可变 TransactionDraft。批量结构、嵌套 TransferFrom、空数组均按 Go 编码。withdrawalDraft 仅用于 ONG，等价于 sender=owner、from=ONT 合约、to=owner 的 ONG transferFrom，unboundONG 等价于该 owner 对 ONT 合约的 allowance。

异步 transfer/approve/transferFrom/withdrawONG 接收 TransactionSigner，可选 payer；省略时由操作 signer 支付，重复 payer 自动去重。multiTransfer 显式接收完整 signers 数组，既支持 Go ONT 的 payer+signer，也支持 Go ONG 批量的单 signer。所有签名者在首次签名前固定，使用 node.signingDomain。调用方仍负责提供合约执行所需的全部授权；离线验签不模拟合约状态。

balance/allowance/totalSupply 返回无损 BigInt：V1 查询拒绝超出 UInt64 的值，V2 保留 signed BigInt；decimals 要求 UInt8 精确可表示。修复 Go 对负数和超大数调用 Uint64()/byte 后截断的行为。资产查询先要求 State=1，缺失 Result 返回类型化错误，避免 Go 的 nil pointer panic；通用 preExecute 保留完整原始 State，不在底层掩盖失败信息。nameBytes/symbolBytes 保留 Go 任意字符串字节，name/symbol 要求有效 UTF-8。

native-contracts.json 由 Go 实际公开构造及本地 httptest 查询导出 58 组交易、286 组响应。使用原 ont_sdk_test.go 的公开测试私钥和 native-payload.json 中已有原始 V2 金额，补充 V1 0/UInt64.max、V2 -1/2^200、空批次以及委托/授权/ONG 提取。nonce 明确归一，Go 仅派生公开地址和预定签名者列表，不重新采样签名。

286 个查询逐项核对零 gas 原始请求字节、方法名、版本及响应转换，包含两种资产/格式的 balance、allowance、totalSupply、decimals、name、symbol，以及 ONG unbound。每项覆盖 11 种响应：空、1、UInt64.max、溢出、负数、非法 hex/array、missing/null 和失败 State。Go 接受 182 项，Swift 接受 126 项；56 项差异为明确拒绝截断或失败状态。另有 26 项 missing Result 在 Go panic，Swift 安全报错。原 Go 数值和接受状态均留在 fixture，没有覆盖成 Swift 预期。

Swift 导出实际 58 笔签名交易及全部查询结果，Go 再检查 unsigned/hash、payer/ExtraSigners、签名授权与返回值。附加测试覆盖签名拒绝、空 signers、超限、取消、超时 hash 保留、不重试、UTF-8/原始字节、nil/重复 payer 和 Layer2 签名域。所有请求都由本地测试后端处理，没有真实资产操作。

```swift
import OntSDK

let ong = NativeTokenContract(asset: .ong, format: .v2, node: node)
let balance = try await ong.balance(of: owner)
let draft = try ong.transferDraft(
    from: owner, to: recipient, amount: 100,
    gasPrice: 500, gasLimit: 20_000)
let simulation = try await node.preExecute(draft)
// 确认后显式调用 ong.transfer，或自行签名再广播。
```


## OEP4 服务与事件

OEP4Contract(address:node:) 使用已实现的 NeoVMContract，提供 transfer/approve/transferFrom、批量和对应多签发送；另提供纯同步 draft，构造不会联网。OEP4Transfer 把批量 from/to/amount 放进同一值，消除 Go 并行数组长度不一致的问题；批量发送要求每个 from 都有对应 TransactionSigner，重复 from 可以共享 signer，不支持专用多签批量封装。独立 payer 可选，省略时由操作 signer 支付。所有金额为 BigInt 基本单位，不使用浮点或自动缩放。

多签入口收集完整公钥组，检查 2...16 成员和阈值，用组地址作为付款人与脚本中的操作角色；在签名前冻结这些字段，使用 PartiallySignedTransaction 按组追加签名并最终验证完整授权。组成员由 signers 确定，与 Go 的 accounts 列表一致，按输入顺序请求每位签名者；实际脚本公钥按协议排序。支持 node.signingDomain，不需要私钥导出。

修复 Go Oep4.MultiSignTransferFrom 的确定错误：原函数向 NeoVM 构造器传入 approve 与四个委托转账参数，Swift 使用 transferFrom。Go fixture 通过 AST 直接读取原函数中的方法名，保留其原始错误 unsigned bytes，同时由同版 Go NeoVM 构造器生成正确的协议预期；不把修正结果冒充原 wrapper 的输出。

name/symbol 同时提供 UTF-8 String 和保留任意 Go 字符串字节的 Data 入口。decimals、totalSupply、balance 均返回 BigInt，对齐 OEP4 的原类型；decimals 不套用原生资产的 UInt8 范围。typed 查询拒绝 State!=1 和缺失 Result，通用 NeoVM 预执行仍保留全部状态。

OEP4TransferEvent(notification:) 读取 Go 的四个 hex 字符串：名称原始字节、from/to 地址原始字节、NeoVM 小端整数金额。该底层入口保留任意名称；name 要求 UTF-8，nameBytes 始终可用，description 对齐原 String 的正常文本格式（非法 UTF-8 仅作替换显示，原字节不变）。OEP4Contract.transferEvents 只返回合约地址正确且名称为 transfer 的记录，跳过 null、畸形通知和错误地址，不再将 approve 等事件误作转账。事件数据解析本身不证明交易执行成功或节点可信。

oep4-contracts.json 复用原 TestOep4 的 scriptHash（Go AST 提取）、金额 1000、gasPrice=2500/gasLimit=500000，以及已有原测试公开密钥；新增 -1/2^200、独立 payer、2/2 和 1/3 多签。39 组交易由公开 NeoVM 构造器产生固定 unsigned，并由 Go 设置签名者计算最终 unsigned/hash；没有调用成功的 Go 签名发送 convenience wrapper 来重采样签名。Swift 捕获实际签名交易，再由 Go 检查签名授权、payload、完整 unsigned 前缀和 hash。

55 个查询使用 Go 原 OEP4 公共方法 + httptest，复用原生资产 fixture 的 11 种响应；Go 接受 35 项，Swift 接受 30 项，五项差异为拒绝失败 State，五项 missing Result 的 Go panic 改为错误。15 个事件场景直接调用 Go FetchTx/FetchBlock，保留原 Go 结果/接受与 panic 状态及 Swift 目标，覆盖原测试地址字节、匹配/错误合约、非 transfer 名称、NULL、畸形输入与跨区块聚合。Go 反验逐项核对 Swift 查询 bytes/值和事件金额、地址、名称、描述。

额外测试覆盖非法阈值、超过 16 成员、重复成员不足阈值、缺失批量 signer、空批次、拒签、取消、资源上限、派发后超时 hash、原始事件字节、UTF-8 错误、无效合约地址不得匹配零地址，以及 Layer2 多签。所有发送与事件查询均在本地测试后端，没有实际合约调用或资产操作。

```swift
let token = OEP4Contract(address: tokenAddress, node: node)
let balance = try await token.balance(of: owner)
let draft = try token.transferDraft(
    from: owner, to: recipient, amount: 1000,
    gasPrice: 2500, gasLimit: 500_000)
// 调用方显式决定预执行、签名与广播。
let simulation = try await node.preExecute(draft)
```


## SDK 入口与剩余声明审计

OntologySDK 是不可变 Sendable 值，仅 import OntSDK 即可使用。显式用 rpcEndpoint/restEndpoint 初始化，或注入已有 NodeClient；rpcClient/restClient 只返回当前实际 backend 的对应类型，不保留隐藏的优先级或回退。using(node) 返回新值，旧 SDK 不变，钱包仓库与参数限制共享。凭证、ONT ID/管理服务和 Layer2 仍按阶段 6/8/9 实现，未来会在此入口组合真实服务；当前不提供假业务接口，也不据网络 facade 的类型映射宣称完整 Go SDK 已迁移。

native/neoVM/wasmVM/ont/ong/nativeToken/oep4 工厂传递同一 node 和编码限制。默认节点签名域为 Ontology；其他域和 Ethereum chain ID 校验通过显式 NodeClient 配置。broadcast/preExecute/waitForBlocks 是现有 typed client 的代理，沿用签名域检查、已知 hash 错误、取消和无自动重试语义。

钱包仓库由调用方可选注入，SDK 不自行创建第二个 Keychain owner，不隐式打开钱包或访问磁盘。sdk.wallets 暴露阶段 3 的 WalletRepository API；没有仓库时为 nil。网络设置替换继续共享同一 actor，测试已确认创建/打开返回同一个 Wallet session。

本轮按函数体和使用位置审计共享源文件，保留所有 770 个声明和 46 个原 Go 测试：43 项 WebSocket 工厂/协议/timing 归阶段 7，7 项 Layer2 类型/键/查询/IAVL 验证归阶段 9；4 项资产类型/原生网络声明从原文件级阶段 6 归入阶段 5。后者功能早已在原生服务中实现。完整身份、原归属、原因与后续能力记录见 stage5-api-responsibilities.json，没有丢弃算法或接口。

上轮列出的 55 项 client/define.go RPC/REST 常量与公开封包类型现已完整表示并逐项验证；阶段 5 的 188 项声明映射全部闭合。统一验收已包含完整阶段 0–5 和真实 iOS HTTP/合约服务宿主测试，本机阶段接受；后续阶段 6 才开始身份/管理功能。Go nodeclient 的广播路径本轮改为通过原 NewOntologySdk/SetDefaultClient/SendTransaction 代理，151 条冻结结果及 Swift 反验仍保持一致。


## 公开 HTTP 协议表示

RPCMethod 与 RESTRoute 各 24 个 case 完整保留 Go client/define.go 的公开操作/路径值，包括 Go 没有额外 convenience helper 的余额、出块时间、治理请求等常量；NodeProtocol 保存两种版本值，REST 的 sendrawtransaction action 复用 RPCMethod.sendTransaction。RPCClient.call(RPCMethod) 与 RESTClient.get(RESTRoute, arguments:query:) 仍使用原有取消、超时、资源限制与单次派发，不直接访问节点。REST 参数按独立段转义，前缀 route 的末尾斜线在有参数时由参数替换，无参数时保留，base query 规则不变。

RPCRequest/RPCResponse/RESTRequest/RESTResponse 是 Sendable JSONModel。请求默认版本和 REST 大写字段/Type:0 接入现有客户端编码，实际响应通过公开模型解码；RPC ID 检查仍在响应模型之前，成功响应缺少 result 继续拒绝，远端错误仍保留原 result。字段匹配使用 Go 对 ASCII 字段的 Unicode SimpleFold，含 long s/Kelvin 等价字符，歧义别名拒绝。

独立模型按 Go 普通结构体零值规则接受 null/missing；RPC params 区分 nil 与 []，response.result 区分缺失与显式 null。jsonValue/encoded 保留原 JSON（含未知字段、大小写与任意精度数字）；protocolJSONValue 生成 Go Marshal 对应的已知字段投影，缺省 RawMessage 编为 null。网络层仍要求响应是 object，不把独立 DTO 的零值规则当作成功响应。

http-protocol.json 由 Go 公共常量和四种结构体实际 encoding/json 编解码导出 51 个值、69 个边界输入。Go 接受 37、Swift 接受 33；四项差异是重复 case-fold 别名的严格拒绝。RPCRequest.params 的标准 Go interface{} 解码会先转 float64，fixture 同时保留 defaultGoJSON 和明确使用 UseNumber 的无损 projection；Swift 与后者核对，额外原行为不被覆盖。响应 RawMessage 仍保留 Go 原数字。

Swift 逐项实际走全部 enum/route 的本地注入传输（包括有/无动态段、斜线/query/特殊字符），比较封包原始回转和已知投影，再将 51 个值/69 个实际结果交回 Go。追加测试覆盖构造器、nil/[]、missing/null、Int64.min/max、远端错误 Unicode 字段与 UInt64.max 结果，以及原有全部 HTTP/SDK 回归。没有实际调用治理请求、发送资产或访问区块链节点。
