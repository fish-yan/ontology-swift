# 兼容性边界

## 基准与数据来源

`baseline.json` 固定 Go SDK、协议提交、go.mod/go.sum 摘要及 Swift 依赖。`go-api.json` 使用 Go AST 记录导出声明；`go-tests.json` 记录上游 46 个测试函数，已有地址/哈希及预执行结果 API 的实现和测试映射，其他条目仍为 pending；详见 `core-coverage.json`。原测试部分涉及节点访问，不直接批量运行。

主 fixtures 由 `Tools/GoFixtures` 通过 Go SDK 生成。私钥均为公开测试数据，严禁用于真实资产。向量标注为从原测试场景派生，不冒充原始固定向量。签名采样一次后固定；重新导出属于显式更新，不在正常验证中执行。

`compatibility.json` 包含 12 个算法/曲线签名向量、3 个 HD 向量、一个 scrypt 向量和离线 ONT 转账。扩展包携带相同副本，验证脚本比较两者一致性。

## 已确定的协议差异点

- ontio/go-bip32 使用 P-256 与 `Nist256p1 seed`，不是 Bitcoin 的 secp256k1 / `Bitcoin seed`。
- SDK 路径为 m/44'/1024'/0'/0/index，BIP39 passphrase 为空。
- P-256/SHA256 的 64 字节 r||s 省略方案头；其他方案按 Go 编码。
- secp256k1 ECDSA 的 Go compact 格式为 scheme || (27 + recoveryID) || r || s；不可持久化第三方库内部 opaque representation。
- SM2 包含终止的 ID 字段；空 ID 对应默认身份 1234567812345678。
- ExtraSigners 必须在签名前固定，多账户集合与多签地址分别处理。
- 凭证签名依赖 Go JSON 的字段顺序、省略和转义规则；JWT Header/Payload 使用标准 Base64。后续不能直接用通用 JWT 库替代。
- Layer2 只验证指定版本证明；state root 的可信性由调用方提供。
- WIF 严格限定为 ECDSA P256，版本 0x80、32 字节 scalar、压缩标记 0x01。Go `WIF2Key` 没有检查版本和标记；SDK 钱包使用的 `GetP256KeyPairFromWIF` 还遗漏长度检查，短输入可能 panic。Swift 修复这些非法输入行为，同时保留上游原始有效向量和两个 scalar 边界的完全一致输出。
- Go SDK 的旧 mnemonic 派生入口仅拒绝空字符串，使用原字符串 UTF-8 与空 passphrase；Swift 的 `HDPrivateKey.ontology(goMnemonic:index:)` 保留该恢复行为。`Mnemonic` 为显式严格校验入口，拒绝错误校验和和非规范空白；不会将修改过的词组用于恢复。
- Go BIP39 不进行 passphrase NFKD；Go 的 P256 BIP32 私钥 child 先对 IL+parent 取模而不因 IL>=N 跳过索引。Swift 保留这些派生规则；深度超过 255 时抛错，修复 Go 的 byte 回绕。扩展 key 的 xprv/xpub 前缀沿用 Go，不能据此前缀当作 secp256k1 节点。
- 密钥保护的新加密拒绝空密码；Go Encrypt 可产生空密码数据，但其 Decrypt 明确拒绝空密码。旧 CTR 解密额外核对派生地址，修复 Go 对错误密码可能返回不同有效 scalar 的遗漏；CTR 无认证标签，短明文仍有密码碰撞边界，见 `CRYPTO.md`。GCM 保留 Go 的原地址字符串 AAD 规则。解密保留对非空 salt 的支持边界，资源预算拒绝后可明确调整，绝不静默修改 scrypt 参数。
- AccountData 导入与解密会绑定实际公钥、地址、descriptor 和可签名方案，修复 Go GetAccount 只解密但忽略这些元数据的遗漏。新建数据遵循 Go 工厂限制，导入保留其他可恢复组合。CheckKeyTypeCurve 对未知类型默认 true 的错误改为拒绝；Value 类型的复制也消除了 Go Clone 对参数字典/指针的可变别名。无效原始私钥或不可能签名的组合在创建时提前报错。
- Go BIP32 fork 的公开 CKD 解压公式遗漏 P256 的 -3x 项，可能错误或 panic。Swift 以 OpenSSL 成熟点运算修复，并以 Go 私有 CKD 后的公钥/元数据作为正确兼容期待。既有 Go 私有派生路径保持不变；不承诺复现错误公开分支生成的结果。公开 child 需要显式可选 provider，普通 P256 密钥/签名仍由 CryptoKit 处理。
- 新生成 SM2 曲线私钥使用 1...N-2 范围；Go 的通用 EC 生成可能包含 N-1，该值无法计算 SM2 所需的 (1+d) 逆元。导入保留其合法 ECDSA 用途；SM2 签名在 Swift/C 前置检查中返回 invalidPrivateKey，避免后端停滞。

## 用户提供的 OntSwift 参考

只读检查 `Sources/OntSwift/RFC6979.swift`、`Signer.swift`、`PrivateKey.swift` 和对应测试。默认签名仍采用 CryptoKit，新增对旧库固定签名向量的验签测试。

旧 RFC6979 使用 CryptoKit HMAC，但签名运算采用自定义曲线实现。其 bits2octets/输入归约和 bits2int 的位宽截断需要额外边界验证，不直接移植。当前要求为跨语言验签兼容，没有要求确定性签名或与旧签名逐字节相等。

## 尚未声称完成

阶段 0 的加密依赖测试仍是探针，不是完整密钥/签名业务 API，也不覆盖所有合法参数组合；阶段 1 的核心类型状态另见 `core-coverage.json`。尚未进行用户 Keychain、网络广播、真实资产或生产验证。缺少最低 Swift/iOS 环境的结果不得从当前工具链编译结果推导。

## 验证工具完整性

Go 反向验签必须指定 `-verify-group base` 或 `-verify-group extra`，并与规范 fixture 的完整集合比较。`check-package-locks.py` 验证所有包清单及锁定 revision，防止仅文档声明最低版本而实际配置漂移。

## 核心协议向量

`core.json` 使用同一个锁定 Go 协议依赖，独立导出且不重采样签名数据。包含 5 个地址、15 个非法地址、21 个 NeoVM 整数编码、10 个解码/符号扩展样例、12 个 VarUInt 边界、8 个非法 VarUInt 和 4 个哈希样例。

其中 9 对整数值/字节直接复用 `common/bigint_test.go::TestBigInt` 的固定数据，其他条目标注为从原场景派生的固定边界。Go 导出器先断言原固定字节匹配，再生成 JSON。正式门禁重新运行 Go 导出并与受版本控制的文件逐字节比较。

阶段 0 正式验收后，OntCore 已使用这些向量验证首批实现。新增 6 组 Merkle 根和 4 组区块头向量；区块体与其余待迁移类型仍不计入覆盖。阶段 1 尚未验收，不进入阶段 2。


## OntCore 明确差异

- Swift 值类型不缓存可变哈希，不存在 Go 可变 Header 修改后缓存 hash 过期的问题。
- 二进制顶层初始化拒绝尾随字节；嵌套读取通过 `inout BinaryReader` 明确消费边界。Go 某些顶层便捷函数允许残留字节。
- 单次读取失败不修改偏移；错误通过 `throws` 表达，不返回默认值加多个标志。
- 字符串使用合法 UTF-8；若协议字段需要保留任意 Go string 字节，应使用 VarBytes。非法 UTF-8 不静默替换。
- NeoVM 整数解码保留 Go 的符号扩展行为；VarUInt 必须规范编码。可配置解码长度限制是资源边界，不改变规范编码。
- `RawBlockHeader` 对应 Go RawHeader 的结构读取边界；不能将其成功解析解释为公钥合法、签名有效或 state root 可信。


## 原始区块与交易边界

`RawBlock` 校验交易哈希唯一性及 Merkle 根，保持 Go wire 字节。`RawTransaction` 区分四类交易及其哈希算法；EIP155 的 hash 是内嵌交易编码的 Keccak，不是 Ontology 双 SHA256。

原始类型保留签名脚本和 EIP155 编码，没有完成 Go Transaction 的全部脚本、公钥、RLP、发送者及 chain ID 检查。调用方不能把原始解析结果视为已认证交易。后续正式交易类型必须完成这些检查，覆盖表保留 pending。

新增 Go fixtures 含 4 类原始交易、5 个有效区块和 2 个被 Go 拒绝的非法区块；原有 4 个哈希条目补充 Go Keccak 期望。固定私钥的 EIP155 签名由 Go Ethereum 生成，正常门禁重导出并检查确定性。


## JSON 与预执行结果差异

- `JSONValue` 直接解析数字词法文本，不经过 Double/Decimal，也不借用 Foundation `JSONDecoder` 解码动态数字。`JSONNumber` 保留整数、小数和指数的原始拼写，固定宽度整数转换明确检查范围。
- `PreExecutionResult` 修复 Go `UnmarshalJSON` 经过 float64 的精度问题：Go 将 Gas `9007199254740993` 变成 `9007199254740992`；Swift 保留输入整数。Go 导出器实际断言并记录该差异，Swift 不复刻此缺陷。
- State/Gas 拒绝负数、越界、小数或指数形式；避免 Go 将浮点值截断/转换为整数的隐式行为。Result 中非法成员会在初始化时被拒绝，而不是延迟至 ToArray。
- `VMResult.boolean()` 保持 Go 规则：只有标量字符串 `01` 为 true；整数采用 NeoVM 编码；非法 UTF-8 的结果可用 bytes() 保留，但 string() 抛出错误。
- JSON 拒绝重复键，包括 Swift String 规范等价但 UTF-8 不同的键，防止静默覆盖字段。Go 默认接受并覆盖重复键。未知且不重复的字段保留在 JSONValue 中。
- 动态 JSON 的编码对对象键排序，但不承诺原始空白/转义字节一致，也不作为后续凭证的 Go JSON/JWT 签名编码器。
- 解析及编码均限制输入/输出字节、深度、值数量与字符串大小，避免无界递归与内存增长。


## 查询结果模型

`JSONModel` 将原始 `JSONValue` 与类型化属性共同保留：未知字段、null、原始字段大小写和通知数字均可重新编码。属性遵循普通 Go 结果 struct 的缺省/数值 null 归零规则；这与 `PreExecResult` 的自定义必填规则不同。

- 事件及日志的交易哈希/地址按原字符串保留，以兼容不同事件生产者的格式。`BlockTransactionHashes` 按 Go `GetBlockTxHashes` 校验并转换为 `Hash256`，保持 wire 字节序。
- 通知 States 为无损 JSON；列表中的 nullable 通知、事件和内存池项保留为 Swift Optional。`decodeOptional` / `decodeList` 表达 Go 指针响应的顶层 null。
- 内存池数量响应采用 RPC 的 `[verified, verifying]` 格式。Swift 属性修正 Go `Verifing` 的拼写，原始编码仍保留。
- `BlockTransactionHashes.encoded()` 保留 RPC 输入的十六进制哈希字符串，`MempoolTransactionCount.encoded()` 保留 RPC 输入数组。它们不等同于对 Go 已返回结构调用 `json.Marshal`：后者分别产生 Uint256 数字字节数组，以及包含 `Verified`/`Verifing` 的对象。Swift 类型化属性逐项与这两种 Go 返回结构的字段比较；原始响应编码和返回结构的默认 JSON 编码须区分。
- Go 单个事件解析使用 UseNumber，但事件列表解析经过 float64；Swift 两者均保留数字精度。新增 fixture 明确展示列表通知金额的差异。
- 已知字段遵循 Go 对 ASCII 字段名的 SimpleFold 匹配，包括 `ſ` 与 `s`、`K` 与 `k`；不采用会把 `ß` 展开为 `ss` 的完整大小写转换。多个键同时匹配同一已知字段时抛错；未知字段的不同大小写形式均保留。Go 则可能按输入顺序覆盖已知字段。
- `MerkleProofResponse` 和 `CrossStatesProofResponse` 只表示服务端返回的证明数据；不宣称执行了证明验证、认证 state root 或节点共识。

模型 fixtures 共 46 组（26 组 Go 接受、20 组 Go 拒绝），来自固定输入运行锁定 SDK 的查询解析函数；未连接节点。测试同时比较 Go 属性预期并验证 Swift 未丢失输入中的未知字段和精度。


## 基础值类型与阶段核对

- 转账记录合并为 `TransferRecord` 的四种类型别名；UInt64 与可空 BigInt 分开，sender 表达委托语义。构造和解码均保留 Go 的数据范围；业务层尚未进行余额、负金额可用性或交易有效性检查。
- Go common.Address 的 JSON 数组行为（短数组补零、超过 20 项忽略）在转账记录适配中保留；`Address(wireBytes:)` 仍严格要求二进制长度 20。
- 读取后重新编码保留原 JSON 的未知字段；使用结构化构造器产生的值与 Go struct 的 JSON 语义一致，不承诺对象键顺序相同。
- UInt64 词法转换拒绝负号，包括 `-0`，与 Go 的 typed integer decoder 一致；有符号 Int64 支持完整范围。版本/跨链消息字符串、存储字节及 Hash256 响应有 Go 直接对照。
- 原生资产常量已按实际 `GetAssetAddress` 结果修正。注意 native wire 地址 `0000…0001` 的显示 hex 是 `0100…0000`，不能混用。
- 不复制 SDK 中未被使用的可变交易版本全局变量；Swift 暴露不可变的 `ProtocolConstants.transactionVersion`。

`GoInventory` 原先默认把共享 utils/common 文件中的未分类声明放在阶段 1。已按真实功能依赖修正完成阶段，保留全部 770 个声明及未完成状态。尤其 `GetBlock` 的完整语义依赖阶段 2 的公钥验证及阶段 4 的交易脚本/RLP 解析；本阶段只完成 Core 原始结构格式，不将该 SDK 方法标为实现。阶段路由修正不会减少最终功能覆盖要求。


## 正式密钥与签名原语（阶段 2 进行中）

- 私钥 EC scalar 按 Go 实际实现使用大端固定宽度；上游 SerializePrivateKey 注释中的 little endian 与代码不符，以实际 Go 字节向量为准。Ed25519 的私钥编码保存 seed || public key，Swift 导入会额外校验二者一致，拒绝 Go 解析器可能放过的不一致尾部。
- 公钥解析接受规范压缩/未压缩形式，重新编码为 Go 标准形式；拒绝尾随字节与离曲线点。上游未压缩点解析存在未执行的 on-curve TODO，Swift 使用成熟后端真正校验。
- Typed Signature 严格检查已知曲线的编码长度，保留 P256/SHA256 64 字节无头格式、secp256k1 compact header 和 SM2 终止 ID。超长或非规范形状提前抛错；密码学无效且形状合法的签名返回 false。
- SigningInput 明确区分 message 与 ethereumDigest。Ethereum message 无论长度都只做一次 Keccak；对已算摘要使用 ethereumDigest，要求 32 字节。Go Verify 对长度 32 的输入假设它已经是摘要，因此对应对照工具显式传入该摘要，避免双方误重复哈希。
- 普通 ECDSA 的 secp256k1 compact 验签验证恢复出的完整公钥，支持 Go compressed flag；Ethereum 方式按 Go 只验证 r/s、忽略 recovery 字节。不能把这两种规则混用。
- 保留 Go Verify 的空 message 返回 false 规则。Signer 接口改为 async throws，并按用户要求去掉强制 GetPrivateKey；显式持有 PrivateKey 的调用方仍可主动导出。
- Go EthereumPrivateKey 继承的 Public 方法返回未包装的 ecdsa.PublicKey，直接交给 Go keypair.SerializePublicKey 会 panic。向量工具按 SDK Account 保存单独 EthereumPublicKey 的方式显式包装；Swift PrivateKey.publicKey 保持描述符一致。
- EC 密钥算法标签与实际签名方案并非一一对应；有效的 SM2 标签 P256 密钥执行 ECDSA 已通过 Go 对照。P256 执行 SM2 签名则被 Go 以非 SM2Curve 拒绝，属于明确负向用例。

## 身份 ID（阶段 3）

CreateID 使用 RIPEMD160(nonce) 直接作为 20 字节标识，版本 0x41，再加 Base58Check；没有账户地址的前置 SHA256。空 nonce 属于合法 Go 输入。Swift 生成使用系统随机 32 字节。Go VerifyID 只检查长度和校验和，遗漏版本；Swift IdentityID 强制 0x41，并拒绝额外前导零及非法字符。合法输出逐字节保持一致，错误版本拒绝属于明确的输入校验修复。

## Controller / Identity（阶段 3）

Swift 保留 Go IdentityData 的 Extra 和 IsDefault，修复 Go 恢复/导出时遗漏字段的问题；新增控制者继承身份的自定义 scrypt，修复 Go NewController 总是使用默认参数导致 AddControllerData 参数不匹配。空 ID、含糊字段别名、同一点的重复规范公钥、元数据与实际密钥不符均明确拒绝。Go 的索引从 1 开始，兼容入口明确命名为 goIndex；Swift at 索引从 0 开始。ControllerData 的未知字段不会被当作 AccountData 的 label / lock 等元数据解释，保留可往返的控制者专有扩展。

## 完整钱包业务（阶段 3）

自动持久化替代 Go 手动 Save，文件路径换为 stable wallet ID + 可配置 Keychain service。导出只返回加密 Data，不写磁盘；WalletDocument 仍可单独构造/解析未持久化数据。Go 全局可变默认名称/版本换为不可变默认值和逐实例初始化参数。

修复 Go SetLabel / SetIdentityLabel 留下旧标签索引、AddIdentity 未校验唯一性及更新标签索引、SetSigScheme 判断反向、导入无 flags 后可删除实际默认账户、批量导入/导出新 AccountData 未关联 scrypt、导入标签判断反向及部分提交等遗漏。Swift 保留重复账户地址不新增语义，拒绝重复身份，所有非空标签唯一；批量变更先全部校验再提交。Go OpenWallet 未拒绝重复地址/身份映射覆盖及 null 条目，Swift 提前拒绝，避免后续不可确定的查询和崩溃。

同一 service 使用一个 WalletRepository，统一管理各钱包 actor。原子快照提交和 revision 只覆盖该所有者内的会话；没有跨独立仓库或跨进程 CAS 保证。带密码的导入解密验证全部账户和控制者；不带密码只保证格式/元数据合法，不宣称密文认证。

## 文件存在性与 Keychain 宿主验收（阶段 3）

Go utils.IsFileExist 直接使用 Foundation.FileManager.fileExists(atPath:)，8 个文件系统边界输入由 Go 与 Swift 双向核对；没有新增钱包磁盘存储。当前 iOS 27.1 模拟器专用 App 宿主已完成真实 Keychain 验证，独立 xctest/CLI 仍可能缺少权限。模拟器权限实际位于 Mach-O 的 __TEXT,__entitlements，codesign 输出空字典不能替代实际权限和运行检查。SDK/App 最低 iOS 16 不变；测试 bundle 匹配当前测试框架 minimum=17，不将这一开发工具设置用作 iOS 16 运行证明。

## 交易草稿与脚本基础（阶段 4 进行中）

Go ParamsBuilder 与 ProgramBuilder 在整数 16、字节串长度 75 的输出不同，Swift NeoScriptEncoding 明确保留两种编码。参数空字节串保持 PUSH0，程序空 push 返回错误而非 Go panic。部署元数据保留 Go string 的原始字节（含非 UTF-8），不依赖 String 解码后重编码。

TransactionDraft 的 payer/ExtraSigners 在无签名的不可变值上编辑；重复输入去重保留顺序，原始重复 signer 拒绝，最多 15 extras。废弃的 Go SetPayer 可能生成 payer 与 extra 重复的无效交易，Swift 提前报错。GetSmartContract 的 JSON hex 路径拒绝 Go helper 忽略的尾随数据。TransactionEnvelope 仅表示有界帧结构，尚不保证 witness/签名/授权，不映射完整 GetMutableTx/GetTxData。


## 交易签名的输入修正（阶段 4 进行中）

Go 主链验证在多签到达 m 后可以忽略后续无效签名，也可让重复公钥与重复签名补足门限。已冻结两个实际被 Go 接受的反例；Swift 验证所有提供的签名，重复规范公钥不能重复计数，不将这些输入认定为 SignedTransaction。

Go SDK MultiSignToTransaction 合并组时只比较公钥，忽略 m，导致相同成员的 1/2 与 2/2 被错误合并。测试先复现 SDK 错误，再用 Go 协议原语生成两个独立组并通过节点验证。Swift 以包含门限的组地址定位，保留两个声明与 witness。

Swift 预先固定 payer / ExtraSigners；不会在首签调用中偷偷更新草稿。签名域和账本声明策略由调用方提供。已签名结果只允许取值、验证、序列化；编辑字段需创建新草稿并重新签名。原始信封保持不验证授权的较低层语义。


## 合约参数 ABI（阶段 4 进行中）

Swift 用显式枚举及有序结构体字段代替 Go interface{} / reflect，完整保留 NeoVM 数组倒序、结构体顺序和参数编码器的整数 16 差异。Go 的 native SDK wrapper 对空列表补空串，此行为在 Swift 原生调用入口保留。WASM 区分 byte 与 I128，金额使用 BigInt，无浮点中间值；I128 溢出按 Go 返回错误。

字符串参数使用 UTF-8，方法名保留 Data 入口以支持 Go 非 UTF-8 string。WASM string / []byte 采用相同 VarBytes 格式；NeoVM string / []byte 采用相同 push 格式，因此原始无效 UTF-8 数据可通过 bytes 表达，无须有损 String 往返。Swift 增加可收紧的深度、值数和总字节限制，不复制 Go 无界递归和反射 panic。


## 有限模式 Payload / 事件解析的修正（阶段 4 进行中）

固定数据复现 Go ParsePayload 忽略错误 SYSCALL 和错误 PACK 数量、V1 金额被 Uint64 截断的情况。Swift 拒绝这些输入，检查每个结构 opcode 和 EOF；不把任意相似尾部当作原生转账。

Swift 补齐 Go 固定尾偏移在 version >15 时的失败、合法 PUSHDATA 别名、空 packed 列表和 V2 PUSHM1。V2 保留负整数仅表示读取脚本，不证明合约会执行。批量结果显式使用脚本顺序，对齐 Go 输出，与构造的数组顺序相反。

交易 Payload 入口检查 witness 的结构，允许未验证的签名字节和部分签名，与 Go 读取语义一致；SignedTransaction 才检查全部签名及授权。V2 通知 whole/fraction 采用 BigInt 算术，修复 Go helper 的 Int64 上限，实际 JSON 仍由 Go 的 BigInt 事件模型接受；V1 保留 UInt64 上限。所有通知字符串视作生产者提供的数据，不新增信任声明。


## 标准交易 document 与 legacy EIP155 helper（阶段 4 进行中）

读取保留原始 witness push 编码；显式 normalizedSerialization 对齐 Go GetMutableTx/GetTxData 的规范化输出。编辑草稿自动丢弃旧 witness。只检查 Go 接受的结构，不额外要求部分签名已经获授权。标准空 push 可读取但 Go 重编码会 panic，Swift 返回类型化错误。

Go Ethereum core 只接受 legacy 交易，nonce / gas / wei 单位限制保持一致；Swift 仅实现 flat 九字段 RLP 和成熟 secp recovery，不扩展为 EVM SDK。普通 Ethereum verify 按 Go 忽略恢复位，新增 recovery API 则严格使用 v 并要求 low-s，两者不可互换。

实测 pinned NewPragueSigner(0) panic，因此原 SDK 的 Homestead / chain-zero 入口和 EIP SigHashForChain(0) 不可用。Swift 的对应行为由同版 go-ethereum EIP155Signer 参考验证，保留原 Go panic 记录，不伪称其原接口通过。原 SDK GetTxData(EIP155) 返回错误；Swift 保留合法 EIP155 序列化结果。chain ID 校验改为每次调用显式配置，避免共享全局状态。

## HTTP 原始客户端（阶段 5 进行中）

Swift 用不可变构造与可注入 HTTPTransport 替代 Go 客户端的可变地址/http.Client setter，必须显式给出 http(s) URL。完整 21 个读取操作、RPC/REST 请求字段和不支持的 REST 操作保留；UUID 前缀自动 ID 与 Go 顺序字符串不同，但仍是协议允许的字符串，可显式指定。

Swift 增加 HTTP 状态、RPC ID、缺失 result、歧义大小写字段、大小上限和取消检查；Go 会忽略部分这些错误。RPC count=0 不再下溢。REST action/version 等已知字符串字段保持 Go 类型校验，null error/desc 使用零值；数字通过 JSONValue 保持 UInt64/任意整数精度。默认不重定向、不缓存、不保存 cookies/credentials、不做 SDK 层重试，避免发送语义被隐式改变。NodeClient 已提供派发后 BroadcastFailure，保留本地 hash 与原始错误；不自动重试。


## 类型化节点与出块等待（阶段 5 进行中）

NodeClient 沿用 Go 查询/预执行的响应语义；合约完整 payload 拒绝 Go 忽略的尾随数据。返回 hash 必须等于本地提交 hash，修复 Go 只解析而不比对的情况。广播一旦进入派发便保留 hash 和 underlyingError，取消后也不能把交易视为肯定未提交。

等待使用单调时钟、正 Duration 和可取消的结构化 deadline；初次及在途查询计入总超时。0 blockCount 仍表示默认两块；轮询失败忽略，初次失败传播。拒绝非正 timeout/interval；不复刻 Go 最少等待一整秒及高度回退导致 UInt32 下溢的假成功。Swift 的精确截止不承诺在截止时再发最后一次查询。

新增 Go 查询 fixture 明确标注 null 区块计数下溢和合约尾随数据的拒绝差异；预执行 Gas 与事件数字保持无损。没有把 proof 查询结果升级为可信证明验证，后者仍属于阶段 9。


## NeoVM/WASM 服务（阶段 5 进行中）

invocation/deployment 仅同步构造，preExecute/invoke/deploy 才显式联网。invoke/deploy 使用 TransactionSigner 及节点明确的签名域，完整确定 payer/ExtraSigners 后签名，保留广播错误 hash，不重试。Go 参数为空时的编码、WASM method 第一参数、元数据原始字节及对应 VM 标志保持一致。needStorage 在 Go 未使用，Swift 不保留该无效开关。

Go 的两个部署 convenience wrapper 均覆盖了构造返回的 error，并把 nil transaction 传入 SignToTransaction；固定探针以 253 字节名称实测 panic。Swift 先构造有效 DeploymentMetadata/ContractDeployment 并传播错误；不会把该 panic 当作兼容要求。WASM 部署仅包装二进制，完整 VM 执行与共识不属于本 SDK；使用原 Go OEP4.wasm 通过静态 payload 反验，不代表实际链上部署通过。


## ONT/ONG V1/V2 原生服务（阶段 5 进行中）

统一 NativeTokenContract(asset:format:node:) 覆盖两种资产的全部接口；format=.v2 只变更方法后缀，原生 version 默认仍为 0。V1 金额输入限制 UInt64，V2 保留原 Go signed BigInt ABI；不做浮点数转换或精度缩放。ONG 提取和 unbound 分别按原 transferFrom/allowance 角色编码，批量 signers 由调用方明确给出，默认 payer 与去重规则对齐 Go。

Go typed 查询对 negative/overflow 调用 big.Int.Uint64()/byte 会取绝对值低位或截断；Swift 的 V1 结果及 decimals 要求精确可表示，拒绝这些输入。资产 typed 查询拒绝 State!=1，missing Result 返回 missingResult，修复 Go 错误解释失败状态和 nil pointer panic；通用预执行仍返回全部状态。nameBytes/symbolBytes 兼容任意 Go 字符串字节，name/symbol 对非法 UTF-8 报错。

58 个实际构造和 286 个查询固定向量保留 Go 原始接受、panic 和数值结果；56 项成功语义差异为上述严格拒绝，另 26 项 Go panic 改为错误。签名授权与请求字节通过 Go 核验，不等于原生合约执行或链上交易接纳。


## OEP4 服务（阶段 5 进行中）

OEP4 合约方法使用 [method, arguments-array] 的 NeoVM 编码，transferMulti 的 State 是有序结构数组；金额及 decimals 等查询均保留 BigInt。独立 payer、多签组地址/阈值、完整 signers 在签名前确定，广播不重试。批量值替代 Go 并行数组，并验证每个 from 的 signer 存在；不提供专用多签 transferMulti。

Go MultiSignTransferFrom 确实构造 approve，Swift 改为 transferFrom；fixture 保留 AST 读取的原始错误 unsigned，并使用同版 Go 协议构造器生成修正预期。五个查询缺失 Result 时 Go panic，Swift 返回 missingResult；五个失败 State 的 Go 成功转换在 Swift 拒绝。OEP4 decimals 保留 BigInt，未错误套用原生 token 的 UInt8 范围。

底层事件形状解析保留任意名称和非 UTF-8 名称字节；transferEvents 查询只返回 transfer 名称，避免将 Go 误返回的 approve 等事件作转账。跳过 null event/notification 和畸形状态；非法 ContractAddress 不因 Go 忽略错误后得到零地址而被匹配。正常事件名称、地址、金额及 String 描述与 Go 一致；description 的非法 UTF-8 仅作替换显示，原 nameBytes 保留。事件结果不表示已认证执行/共识。


## SDK 网络聚合（阶段 5 进行中）

OntologySDK 用显式不可变 backend 配置取代 Go 的 ClientMgr 可变 RPC 优先级与 fallback。rpcClient/restClient 对当前 backend 类型返回可选值；切换 backend 产生新 SDK 并共享同一 WalletRepository actor。不会因复制 SDK 创建竞争的 Keychain owner。钱包使用既有仓库 API，而非 Go 文件路径；不注入仓库时网络服务仍可独立使用。

当前 SDK 聚合网络与已实现的 common contracts；ONT ID/管理、凭证和 Layer2 服务组合仍是原阶段 6/8/9 的待办，记录于 stage5-api-responsibilities.json，不以 nominal SDK 类型映射掩盖这些缺口。所有 770 个声明继续保留；WS/Layer2 共享文件归属按行为修正，没有删减最终范围。


## HTTP 公开协议值与封包（阶段 5 进行中）

51 个 RPC/REST 值完整映射为 RPCMethod、RESTRoute、NodeProtocol 与发送 action；四种公开封包类型保留零值、nullable Params、可选 Result 及任意精度 JSON。encoded 返回原 JSON，含未知字段；protocolJSONValue 返回 Go 结构体 Marshal 对应已知字段投影。独立 DTO 接受 null 不代表网络成功：实际客户端仍要求 object、成功 result 和匹配 RPC ID。

四项 Go 允许的重复大小写/Unicode 别名在 Swift 拒绝；其余已知字段匹配遵循 Go 的 ASCII SimpleFold，包括 long s。标准 Go JsonRpcRequest.Params 解码为 interface{} 会丢大数精度，fixture 同时记录原始 defaultGoJSON 和 UseNumber 无损投影，Swift 不复刻浮点损失。REST prefix 路由末尾斜线和段转义均逐项核对，不通过拼接用户字符串构造 URL。

## ONT ID 查询增量

Go 的 ONT ID 查询忽略预执行 State，并在缺少 Result 时可能 panic。Swift 拒绝 State 非 1 和缺失结果；原始 Data 查询保留非 UTF-8 返回值，字符串入口严格检查 UTF-8。全部九类查询及 243 组对照数据见 [STAGE6.md](STAGE6.md)，阶段 6 尚未验收。

## 控制者密钥索引与组编码

Go NewRemoveKeyByControllerTransaction 的未导出 publicKeyIndex 被构造器忽略，原始交易缺少合约必需的索引。Swift 使用 UInt32 明确编码该参数；相关 fixture 同时冻结原错误字节及依据 core ABI 通过 Go 公开 native 构造器生成的修正前像，详见 [STAGE6.md](STAGE6.md)。

Group 序列化保留 Go 数字 Base58 身份验证行为（前导零数字及不强制版本字节），而钱包 IdentityID 继续严格校验；Participant 则直接保留原始字节。组深度、阈值和成员授权是否满足合约要求仍由链检查，编码成功不代表权限验证通过。

## 认证密钥方法名与已签名权限预执行

Go 的三个 NewSetAuthKey...Transaction 构造器调用 addNewAuthKey...，与核心合约注册的方法不符。Swift 使用 setAuthKey...；36 组原始错误交易与修正后协议前像同时冻结，详见 [STAGE6.md](STAGE6.md)。

权限验证使用 preExecute=true，不广播；只读返回值仍受所选节点影响。ToBool 保留仅标量 01 为 true 的 Go 规则，但 VM fault/缺失结果明确抛错。已验证 SignedTransaction 直接提交并检查签名域，避免用另一套 CryptoContext 重解密钥；P224/SM2 专项测试通过。

## DDO 交换模型及全局参数

旧版 DDO 的 nil/空数组、Base64/数字字节数组和未导出 Owner 索引行为已固定。Swift 保留原始扩展 JSON，同时提供 Go 已知字段投影；不把旧 DDO 当现代 W3C 文档。Foundation 的 Base64 填充/字符表宽松差异在该模型内明确校验，五类 JSON 歧义输入拒绝。

GlobalParams 使用明确有序的原始字节条目，重复键最后值覆盖且保留首位置，避免依赖 Go map 的随机顺序及 Swift String 规范等价。查询响应重复键取首值；拒绝 Go 忽略的 fault、尾随数据及部分截断/极大计数的伪成功。真实 map 输出排列及全部 Go 容错差异见 [STAGE6.md](STAGE6.md)。

该 Base64 待办已在阶段 6 正式验收关闭：DDO 与 ProtectedKey 共用 OntCore.Base64，Go 标准库/ProtectedKey JSON 变异和完整密码学/钱包回归通过。

## 原生导出值及 Auth/Governance

原生六类地址、版本和 Go legacy opcode 表使用不可变值表达，避免 Go 的共享全局可变状态；通用 native 构造器及 token 显式版本配置仍可用于自定义构造。Auth VerifyToken 保持显式广播语义；Governance 仅覆盖当前 Go SetFeePercentage，不新增其他治理或完整节点功能。全部 Go 声明/算法范围和 46 个原测试记录保留。


## WebSocket（阶段 7 已完成当前工具链本机验收）

请求为 Go Params 的扁平对象，保留参数 JSON 类型及协议拼写；内部 Go WSRequest 含 channel，不能将其结构体 JSON 当成 wire format。未知响应字段和数值原文保留；拒绝保留参数覆盖和歧义 schema 别名。新的唯一关联 ID 替代 Go 当前区块哈希查询中复用 ID 的清理竞态。

Swift 串行写入、清理超时/取消/关闭请求，并将远端订阅状态更新串行提交；只有确认成功才提交快照，拒绝更新时保持过滤器原顺序。提交后结果不确定时断开连接，从最后已确认状态恢复，不猜测服务端结果，也不自动重发交易。nil 与空过滤器数组保留本地状态差异，wire 上均为空数组。

事件以独立、有界 AsyncThrowingStream 表达，默认事件缓冲 1024，与 Go 相同；每个 session 默认最多 32 个事件/生命周期流。取消消费者移除本地观察者，不隐式退订共享的节点订阅；显式关闭结束所有流。慢消费者溢出会抛错而不静默丢失数据，其他流和请求仍可继续。Go 事件标签全部保留；新增 JSON 区块分发修复 Go 有常量/订阅项却无 handler 的遗漏。推送 Error 非零按失败处理，修复 Go 在该分支忽略错误码的行为。

可变回调的能力通过生命周期异步流表达；心跳与自动重连已实现，公共类型/回调映射及完整门禁已通过，详见 STAGE7-AUDIT.md；早期的手动恢复增量记录本身不代表完整验收。源数据分类与 25 组推送向量的逐条索引见 `websocket-fixture-provenance.json`，当前证据和边界见 STAGE7.md。


心跳保留 Go 60/300 秒默认值和 JSON 消息；活跃接收推迟探测。Swift 使用精确单调截止时间，拒绝非正配置，并按默认 1 秒至 30 秒指数退避处理连接故障，支持次数上限；不照搬 Go 多 goroutine 竞态重连。构造不启动网络，显式连接失败仍返回错误；后台重试行为可配置，取消连接意图或关闭后不再建立连接。重试仅恢复传输/订阅，绝不自动重发请求或交易。旧请求/订阅测试显式关闭维护以固定场景，默认维护由专项及真实 Go peer 测试覆盖。

回调迁移保留注册、独立处理和取消能力；应用持有自己的处理闭包/任务，SDK 不提供可变回调 getter 或 Go 默认回调的 stdout 输出。原始连接状态通过 async isConnected 查询；本地输入错误不破坏健康连接，传输失败返回前关闭连接。close 完成本地取消/清理，不承诺远端关闭握手确认，也不伪造 Foundation 未提供的 Go socket-close syscall 错误。

## 凭证模型与编码（阶段 8 进行中）

原始 JSON 与 Go 已知字段的签名编码分别提供；保留未知扩展字段不代表它们已被签名认证。legacy JWT 使用标准带填充 Base64，不能用 Base64URL 替换；结构解析不等同于签名验证。

Go helper 遇到缺失 proof/nil 成员会 panic，Swift 抛错；构造前像不暂改输入。Go presentation 的全部 proof 清 hex helper 与创建时单 proof 前像不一致，Swift 分别提供并由 Go 向量验证。Go JWT 解码动态数字的 float64 损失不复刻，实际输出及 UseNumber 无损结果均保存在 fixture。歧义字段别名拒绝，其余零值和字段省略规则一致。详细来源、边界和待审计差异见 [STAGE8.md](STAGE8.md)。

双向转换已实现；与 Go 相同的字段投影、nonce/aud 覆盖、iat/nbf 优先级及 exp=0 的 1970 年输出保留。对象 id 提取、nil、sub 丢失、输入 proof 修改和 metadata 精度损失已修正；不输出 Go 自身无法按固定四位 UTC layout 解析的年份，未知算法明确拒绝。四个转换方法保留已有 JWS 数据而不签名或验签，转换成功不代表签名继续有效。95 组原 Go/修正参考结果和差异逐项冻结，详见 STAGE8.md 与 credential-conversion.json。

凭证密钥目录依据 ONT ID 的 type 解释 raw 公钥，也接受匹配的 legacy 完整头，修复 Go 直接匹配/反序列化 raw 数据的错误。实际 key index 来自规范 #keys-N，避免撤销过滤后的数组位置偏移；重复 ID、跨身份和歧义公钥明确拒绝。SM2 raw 丢失非默认曲线信息时不猜测，完整头仍支持该信息。nil 列表表示空集合，nil 条目报错；原始响应可通过 ONTIDContract.queryJSON 查看。白名单支持对象 issuer id，拒绝空 ID，保持 Go 字节级相等而不使用 Unicode 规范等价。53 组查询、9 组白名单及各自原 Go 结果见 credential-keys.json；本增量不是凭证签名验证或共识证明。

消息签发/验签现已独立实现：56 种标准 key/scheme 组合重放五个 Go 创建器，280 份新鲜 Swift 签名经 Go 验证。多 proof VP 按创建器 singleton 前像验证，修复原全 proof helper 的不一致；请求绑定准确 verificationMethod，JSON proof/JWT alg 绑定实际 key type，JWT 要求 typ=JWT。alg 沿用 Ontology key-type 标签，真实摘要来自 wire signature 的 scheme，不能当通用 JWA 编码。JWT VP 默认类型及 subject ID 处理已修复；JSON/JWT 创建均拒绝过期日期，纯验签不自动判定日期。认证结果只返回已知字段前像，未知扩展不因保留而被认证；签名、日期、白名单、子凭证与链上状态分别验证。详细固定 Go 接受/拒绝差异与原始/新鲜签名来源见 STAGE8.md。

## 阶段 8 生命周期增量（2026-10-27）

已补齐状态查询、提交、撤销、删除和不可变 SDK 合约配置，63/63 项凭证声明有映射，累计 749/770。详细 API、Go 原行为与修正见 STAGE8.md 的“状态、提交、撤销与删除”。固定 48 组草稿、24 笔生命周期交易和 34 组状态决策由 Go 实际 API 本地服务导出；新鲜 Swift 交易经 Go 授权反验，另有 P224/SM2 各一笔代付交易。

生命周期与既有签名门禁均通过，日志分别为 `.tools/stage8-records-gate.log`（新鲜目录 `.tools/credential-records.XbNqlZ`）、`.tools/stage8-signing-after-records.log`。主包回归 236 项，实际通过 227、条件跳过 9；扩展 21 项实际通过、无跳过。当前 Xcode generic iOS Simulator 构建成功。精确状态比较、固定合约、实际 key 索引和 signer 快照差异均有测试。完整阶段 0–8 门禁、凭证宿主执行、Swift 6.1 配套环境、实际 iOS 16、真机、真实节点和远程 CI 仍未证明；不以接口映射闭合代替阶段验收。

## Layer2 模型与查询

头包含额外 StateRoot，块仍检查交易重复及根；此结构校验不认证共识。Swift 拒绝头/块尾随字节、非法地址 hex/长度和响应歧义字段别名；原 Go 接受或静默处理这些输入，差异保存在 layer2-models.json。GetLayer2StoreKey 的合法输入按地址 wire 顺序逐字节一致。Layer2SDK 用组合保留普通 SDK 服务并固定签名域 1；普通主链 block parser 与 Layer2 parser 入口保持明确。查询不签名/广播，响应 Type/Height/StateRoot 不自动成为信任来源。


最终原始脚本复核：原 `TestOntologySdk_TrabsferFrom` 的中间 Java transferFrom 赋值在原函数中被覆盖，没有执行最终 ParsePayload 断言。补充工具对六个字面量逐一调用实际 Go parser，两个返回 unexpected EOF，四个成功；Swift 结果一致。原始数据和 Go 错误保存在 native-payload.json，未通过删除这些输入或更改生产语法获得通过。导出工具现在拒绝混用 -verify / -verify-swift / -output，避免首个模式返回导致误认执行了其他验证。
