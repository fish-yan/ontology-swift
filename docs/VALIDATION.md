# 迁移验证记录

状态：**阶段 0–2 已按用户指定的当前 Xcode 工具链通过本机验收；阶段 3–9 待完成，最低环境与真机发布检查仍未完成。**

最新验收见 `STAGE1.md` / `STAGE2.md`。本文件保留执行历史；下方早期阻塞、pending 状态与测试数量是当时的快照。

## 已完成

- 根包 ont-sdk 与两个独立扩展包清单；全部设置 Swift tools 6.1、Swift 6 语言模式、最低 iOS 16，默认 nonisolated。
- 精确版本锁定：BigInt 6.0.1、CryptoSwift 1.10.0、swift-secp256k1 0.23.2、OpenSSL-Package 3.6.5000；各 Package.resolved 保留实际 revision。
- Go SDK 基准及 go.mod/go.sum 摘要验证；源 Go 仓库保持干净。
- Go AST 导出 770 个导出声明、46 个测试函数。仅为清单，不代表业务覆盖；初始状态均为 pending。
- 共享 fixtures：12 个签名向量、3 个 HD 向量、scrypt 和离线 ONT 转账；测试密钥不是用户钱包。
- 主包 5 项 Swift Testing 测试通过：基准、依赖实运算、Go 签名与 scrypt、P-256 HD 派生、旧 OntSwift 固定签名。
- Go 接受主包探针生成的 5 组签名：P256、P384、P521、Ed25519、secp256k1。
- 上游 ExtraSigners 的 4 个离线原测试通过，仅运行指定函数，没有广播或部署。
- `xcodebuild -scheme OntSDK -destination 'generic/platform=iOS Simulator' ... build` 成功；这是最低部署目标为 16.0 的编译，不是 iOS 16 运行测试。
- OntLayer2 骨架 build 成功，不代表证明验证已实现。
- 三个 Package 清单解析通过；CI YAML 和 shell 脚本语法检查通过。

本机工具：Xcode 27.1、Swift 6.4、工作区内 Go 1.27.3。BigInt 的第三方 Package 清单在新工具链下有旧 watchOS 目标弃用提示，自有代码未发现编译警告。

## 补充验证（不代替正式依赖）

本机 OpenSSL 3.6.2 验证了 7 组 Go 签名：P224/SHA224、P224/SHA3-224、P256/SHA3-256、P384/SHA3-384、P521/SHA3-512、P256/RIPEMD160、SM2/SM3。Go 也接受对应生成的 7 组签名；篡改消息被拒绝。

测试 C 适配层以 -Wall -Wextra -Werror 编译通过；同一 Swift 测试文件也在临时系统 OpenSSL 测试包运行通过。该临时链接使用 macOS 系统环境，不能推出 iOS 或官方 XCFramework 兼容性。

可复现的补充命令：

```sh
python3 Tools/verify-system-openssl.py
```

## 阻塞与待验收

1. 官方 OpenSSL XCFramework 下载多次发生网络连接中断，最后一次约在 45.1 / 45.4 MB 时失败；GitHub API 替代入口返回 HTTP 403。没有改用未经核验的镜像或改写正式依赖。
2. 因此 `Tools/verify-stage0.sh` 在 OpenSSL 获取阶段失败，尚未验证正式扩展包的构建、Swift 测试和 iOS 构建。不能将系统 OpenSSL 的补充结果算作通过。
3. Swift 6.1.3 官方工具链已下载并通过 Apple 开发者签名和公证验证，仅解包在工作区。已实际尝试编译：本机 Xcode 27 的 SDK 头文件与 Swift 6.1 不兼容，报错 `-target-arch-variant` 和 `_c_standard_library_obsolete`；这不是最低工具链验收通过。需要配套旧 SDK / Xcode 16.4。iOS 16 模拟器运行与真机验证仍未执行。CI 未在远端触发或声称通过。
4. 全部业务 API 尚未实现。阶段 0 通过后才进入阶段 1。

网络恢复后的正式门禁：

```sh
bash Tools/verify-stage0.sh
```

Go fixtures 显式重新导出：`bash Tools/export-fixtures.sh`。签名具有随机性，重新导出后须审阅差异，不在正常验证中重写 fixtures。

## 后续复核与门禁修正

- 官方工具链安装包在受限沙盒中最初显示签名无效；允许访问系统信任服务后，pkgutil 确认受信任开发者签名、时间戳和 Apple 公证。未执行未验证的工具链。来源及哈希记录在 `swift61-validation.json`。
- OpenSSL 再次尝试断点恢复、IPv4/TLS 1.2、使用系统可信根的 Python 分段下载，以及 GitHub 官方兼容 CDN；随后只读发现现有 Clash 配置并仅为下载复用其 HTTP 代理，仍在 TLS 握手阶段 EOF/超时。未关闭 TLS 验证，未改用第三方镜像，也未修改依赖版本。
- Go 反向验签现在强制覆盖 base=5 / extra=7 个向量，并逐项核对规范 fixture 的名称、方案、曲线、公钥和消息；缺项、重复、替换来源、坏签名不能通过。
- Go 门禁测试 12 个场景通过；原 5 项 Swift 测试、Go 对 5 组 Swift 签名的验证，以及系统 OpenSSL 的 7 组补充双向验证再次通过。
- 新增清单门禁，实际解析三个 Package，检查 Swift 6 / tools 6.1 / iOS 16、精确依赖来源与版本、所有锁定 revision、扩展包依赖方向。真实清单通过；语言、平台、工具链、浮动依赖、锁定 revision 和重复 pin 的 6 种篡改被拒绝。
- `verify-stage0.sh` 会执行上述门禁，并支持 `ONT_SWIFT=/absolute/path/to/swift` 选择配套工具链。它仍要求正式 OpenSSL 包验证，不能通过开关跳过。

按用户最新要求，后续使用当前 Xcode 自带 Swift 6.4，不再把安装旧 Xcode/SDK 作为阶段 0 的前置条件。包声明保留 Swift tools 6.1 / Swift 6 / iOS 16；Swift 6.1 实际运行结果仍如实记录为未通过环境验证。阶段 0 剩余阻塞是正式 OpenSSL 归档与对应包的构建/互通验证，未通过前不进入阶段 1。

## 本次继续复核

- 当前工作区及 Go 对照源码均保持既定基准；再次请求官方 GitHub release API 返回 HTTP 403，正式 OpenSSL 下载阻塞未解除。
- 新增核心协议 Go 导出器及 `core.json`，覆盖地址、NeoVM 整数、VarUInt 与哈希；连续两次独立导出结果完全一致，来源基准检查、shell 语法检查及 diff 检查通过。
- 按原阶段顺序，OntCore 仍未实现。用户已明确选择“严格等待阶段 0 全部通过”，不提前实施独立 OntCore；最终覆盖与正式验收要求不变。


## 重新下载后的正式验收（2026-10-26）

- 官方 `OpenSSL.xcframework.zip` 3.6.5000 重新下载成功，SHA256 为 `f50188506490c643715489217d32e458d06cee5579399ff616f0ce2038169fea`，与锁定值一致；`unzip -tq` 完整性检查通过。未修改依赖版本、来源或 TLS 校验。
- SwiftPM 也成功获取正式二进制依赖；`bash Tools/verify-stage0.sh` 完整执行，退出码 0。基准与清单锁定检查、Go 门禁测试、核心 fixture 重导出比对、主包 5 项测试、扩展包 1 项测试、OntLayer2 骨架构建均通过。
- 正式 OpenSSL 测试验证 7 组 Go 签名，并拒绝篡改消息；Go 接受其生成的 7 组 Swift 签名。主包的另外 5 组签名也通过 Go 验证。此前系统 OpenSSL 补充测试不再是唯一证据。
- 当前 Xcode 下主包 `OntSDK` 和扩展包 `ont-crypto-extra` 的 generic iOS Simulator 构建均成功。扩展包实际 scheme 是 `ont-crypto-extra`；原 CI 中的 `OntCryptoExtra` 不存在，已修正并使用实际 scheme 重验通过。
- 此轮正式离线门禁仅出现 BigInt 第三方清单的 watchOS 目标弃用警告；两个 iOS 构建日志均无编译警告或错误。
- 验证使用 Xcode 27.1 / Swift 6.4，包最低声明仍为 Swift tools 6.1 / iOS 16。Swift 6.1 配套环境、iOS 16 模拟器实际运行、真机与远端 CI 尚未验证，不据此宣称这些发布项通过。阶段 1 尚未实施。

本次本机日志位于忽略目录 `.tools/stage0-redownload.log`、`.tools/ios-main-redownload.log` 和 `.tools/ios-extra-redownload.log`；已校验归档位于 `.tools/downloads/OpenSSL-retry.zip`。


## 阶段 1：首批 OntCore 实现（2026-10-26）

- 实现 `Address`、`Hash256`、`Hashing`、`Hex`、`Base58Check`、`NeoInteger`、`BinaryReader`/`BinaryWriter`、`MerkleTree` 和 `RawBlockHeader`；从聚合入口 `OntSDK` 可直接访问。
- 所有公开值类型符合 `Sendable`，同步纯编码不引入 actor、主线程隔离或不安全并发标注。读取操作失败不消耗偏移；限制输入、字节串和集合长度，拒绝非规范 VarUInt、非法布尔值与截断输入。
- 在原有 75 组核心向量上增加 6 组 Go Merkle 根和 4 组 Go 区块头。高度 321 的空字段区块头直接复用 `TestHeader_Serialize`，其余使用固定输入由锁定 Go 实现导出。
- 主包现在共 15 项测试通过；正式 `verify-stage0.sh` 全部回归通过，包括 12 组 Swift→Go 验签、OpenSSL 扩展测试和两个扩展包构建。主包当前 Xcode generic iOS Simulator 构建通过。
- 区块头对全部截断位置、尾随字节、非规范长度、超限集合和 payload 有失败测试；Go 编码、unsigned 编码及 hash 逐字节匹配。公钥和签名只保留原始编码，认证仍未实现。
- 5 个 SDK 地址/哈希辅助 API 有已实现映射；协议依赖支持与剩余范围记录在 `core-coverage.json`。`GoInventory` 重新生成清单时读取该映射，不能以重新生成掩盖状态。
- 阶段 1 保持 in progress：区块体、完整公钥/区块头验证、脚本地址摘要和其余结果类型仍未完成，不进入阶段 2。本次不增加 iOS 16 运行、Swift 6.1 环境、真机或链上验证声明。

日志：`.tools/stage1-gate.log`、`.tools/stage1-ios-build.log`（忽略目录）。


## 阶段 1：原始区块体（2026-10-26）

- 新增 `RawTransaction` / `TransactionKind` 和 `RawBlock`。解析 InvokeNeo、InvokeWasm、Deploy、EIP155 的 wire 边界，保留完整交易编码，分别计算 Ontology 双 SHA256 或 EIP155 Keccak 哈希。
- Keccak 使用已锁定的 CryptoSwift 1.10.0，OntCore 增加该 target 依赖，没有新增远端库或调整版本。SHA256 仍使用 CryptoKit。
- Go 导出器新增 4 类交易、5 个混合区块、2 个非法区块，以及 4 个 Keccak 摘要期望。所有预期通过锁定 Go 实现生成；EIP155 使用固定公开测试私钥，不接触节点。
- 原始交易限制 1 MiB、最多 15 个 ExtraSigners、16 个签名脚本项，拒绝重复 signer、错误版本、未知类型和非法部署长度/标志。原始区块拒绝重复交易和错误 Merkle 根。
- 四类交易及混合区块每个截断位置均测试失败；保留原有 Go 已签名 ONT 转账，并匹配其哈希。主包现有 19 项测试通过。
- 这些是结构解析边界。`RawTransaction` 的签名脚本与 EIP155 RLP 作为不可信编码保留；不将其解释为签名通过或可直接广播。完整语义仍属于后续加密/交易阶段。

本轮完整门禁 `.tools/stage1-block-gate.log` 退出码 0；主包 iOS 模拟器目标构建 `.tools/stage1-block-ios.log` 成功。离线门禁仍只有 BigInt 第三方清单弃用警告；iOS 构建无编译警告。未增加模拟器运行或真机验证声明。


## 阶段 1：无损 JSON 与预执行结果（2026-10-26）

- 新增 `JSONValue`、`JSONNumber`、`JSONLimits`、`VMResult` 和 `PreExecutionResult`，均为 Sendable 值类型，未引入不安全并发标注。
- 新增 9 组 Go 预执行结果向量，覆盖标量、嵌套数组、空数组、布尔、负数、字节和字符串转换；另导出并验证 Go Gas 精度缺陷及 Swift 的明确修正值。
- 新增大整数、长小数、指数、Unicode、JSON 语法、重复键、深度/大小限制、越界与非法预执行字段测试。主包共 24 项测试通过。
- `ResultItem` / `PreExecResult` 的 8 个声明和方法加入覆盖映射；阶段 1 尚未验收，其余事件/结果模型仍待实现，不进入阶段 2。

完整回归 `.tools/stage1-json-gate.log` 退出码 0，主包 24 项和扩展包 1 项测试通过，Go 仍接受全部 12 组 Swift 签名；`.tools/stage1-json-ios.log` 中 iOS 模拟器目标构建成功。未增加 Swift 6.1 环境、iOS 16 运行或真机验证声明。


## 阶段 1：事件与查询结果模型（2026-10-26）

- 新增保留原始 JSON 的 `JSONModel`、事件/通知/日志、区块交易哈希、内存池状态/数量、Merkle 与跨状态证明响应模型。保持 Sendable，不读取 Keychain 或发起网络请求。
- 新增 Go 查询解析器向量：46 组输入，含 26 组成功和 20 组失败，覆盖大小写、Unicode SimpleFold、缺省/null、有符号整数边界、未知字段、无损通知金额和非法字段。
- 结果类型与解析函数的 16 个 SDK 声明加入映射，累计 29 个声明有实现和测试对应；上游其他 API 继续 pending。
- 主包 26 项测试通过。证明响应只解码数据，不等于执行密码学证明验证；阶段 1 保持进行中，后续阶段未提前实施。

最终门禁 `.tools/stage1-results-gate.log` 退出码 0：主包 26 项测试、OpenSSL 扩展 1 项测试及 12 组 Go 反向验签通过；`.tools/stage1-results-ios.log` 显示主包 generic iOS Simulator 构建成功。没有新增 Swift 6.1、iOS 16 运行、真机或链上验证声明。


## 阶段 1：本机验收（2026-10-26）

- 补齐四种转账值表示（对应 Go 八种记录）、GlobalParameter、BlockTransactionHashStrings、基础响应解析、原生资产查询和不可变交易版本常量。
- 新增 80 组转账、126 组基础响应、5 组参数、8 组资产、6 组哈希字符串向量，均由锁定 Go 源码导出。验证 UInt64/BigInt/null、地址数组填充/截断、字段保留、构造后的 Go JSON 语义往返及数值边界。
- 新增资产向量发现并修正原有 ONT/ONG 常量的 wire 顺序错误：Go 原生地址为 19 个零字节后跟 1/2。通用地址的 display hex 仍反转 wire 字节；没有修改该协议规则。
- 修正按文件路径猜测的阶段归属：加密辅助方法属于阶段 2、文件钱包检查属于阶段 3、完整区块/交易/部署解析属于阶段 4、订阅标识属于阶段 7、Layer2 专属类型属于阶段 9。770 个原始声明全部保留，未把这些接口标为完成；Raw 编解码不替代完整语义。
- `bash Tools/verify-stage1.sh` 退出码 0：完整阶段 0 回归、主包 30 项测试、扩展包 1 项测试、12 组 Go 反向验签、Go AST 与覆盖表一致性、自有 Swift 格式检查、主包 iOS 模拟器目标构建均通过。
- 48 个基础声明已有实际 Swift API/测试映射，其余功能继续待实现。阶段 1 的格式与值类型范围通过本机验收；加密认证、交易脚本/EIP155 语义仍按阶段 2/4 验收，不算在此处完成。
- CI 已切换阶段 1 门禁入口；没有声称远端执行通过。验证仍使用 Xcode 27.1 / Swift 6.4，没有新增最低 Swift 6.1、iOS 16 运行或真机验证声明。

最终日志：`.tools/stage1-acceptance.log`。详细需求与验证边界见 `STAGE1.md`。


## 阶段 2：正式 native Crypto API（2026-10-27）

- 新增 KeyDescriptor、SignatureScheme、Signature、PublicKey、PrivateKey、CryptoContext / CryptoProvider，以及不要求导出私钥的异步 TransactionSigner 和 KeySigner actor。
- NIST P-256/P-384/P-521 由 CryptoKit 执行密钥与 ECDSA；SHA224/SHA3 由锁定 CryptoSwift 计算后交给 CryptoKit Digest API；Ed25519 使用 CryptoKit。secp256k1/Ethereum 始终使用锁定 swift-secp256k1。
- 新增来自 Go 的 10 组密钥编码、82 个固定签名样本、12 个方案名称和 4 个签名拒绝场景；Go 校验冻结数据与完整确定性规格一致，不在常规验证时重采样签名。
- 本机正式 API 验证 45 个 Go 签名并产生 45 个 Swift 签名，Go 全部接受。覆盖 native 曲线多种摘要、SM2 标签的 P256 密钥执行 ECDSA、Ethereum 原消息/已算摘要及 32/非 32 字节消息。
- 主包共 38 项测试通过，包含并发签名、无私钥导出接口、私钥显示脱敏、密钥编码往返、零/越界私钥、离曲线公钥、坏恢复 ID 和无效 compact 签名不会终止进程。
- 原阶段 0 的 5 个 base 反向验签现在使用正式 API 产生签名；额外 7 个 OpenSSL 探针仍是依赖探针，不作为生产扩展完成证据。
- 当前剩余 37 组签名需要生产 OpenSSL provider；RIPEMD160 地址、多签地址、WIF、助记词/HD 和完整 Account 映射尚未完成，不进入阶段 3。

native 门禁：`bash Tools/verify-crypto-native.sh`；记录 `.tools/stage2-native-gate.log`。详细编码和 C 桥接边界见 `CRYPTO.md`。

最终验证：`.tools/stage2-native-gate.log` 退出码 0（10 个 Go 密钥编码、82 个 Go 签名、38 项主包测试、45 组正式 native 反向验签）；`.tools/stage2-regression.log` 退出码 0（原 base/extra 双向探针、AST/格式与 iOS 目标构建）。C 桥接使用 `clang -Wall -Wextra -Werror -fsyntax-only` 检查通过。远端 CI 已配置 native 门禁但未声称执行通过；未增加最低 Swift/iOS 运行与真机验证声明。

## 阶段 2：正式 OpenSSL provider（2026-10-27）

- `OntCryptoExtra.OpenSSLProvider` 实现 P224、SM2 的密钥生成、编码校验和全部已冻结的 EC 摘要/签名组合，并提供 RIPEMD160 / SM3。通过不可变 CryptoContext 显式注入，默认 CryptoKit 和 swift-secp256k1 路径保持优先。
- 正式 XCFramework 上的 5 项扩展测试通过：验签全部 82 个 Go 样本，生成完整 37 组扩展签名，Go 全部接受。测试另含生成密钥、零/越界 scalar、离曲线公钥、SM2 ID 边界/篡改、摘要向量与 32 个并发操作。
- OpenSSL 3 EVP EC 导入拒绝 SM2 曲线；仅 Go 允许的“SM2 曲线 ECDSA”组合调用上游兼容接口。局部弃用诊断例外、原因及升级回归要求见 `CRYPTO.md`，没有自行实现 EC/ECDSA 或修改曲线参数。
- 默认加密回归：38 项主包测试通过，Go 接受 45 组正式 native 签名。当前 Xcode 的 `ont-crypto-extra` generic iOS Simulator 构建通过，无编译警告/错误。扩展 Swift 格式检查及 C 的 Wall/Wextra/Werror 语法检查通过；C 单独语法检查使用本机 Homebrew 头文件，正式验签与 iOS 构建均使用锁定 XCFramework。
- 新增 `Tools/verify-crypto-extra.sh` 和 CI 门禁，比较共享 fixture 并要求完整扩展分组。远端 CI 未运行。本机 SwiftPM 输出仍包含第三方 BigInt 清单的旧 watchOS 目标弃用警告。
- 阶段 2 仍未验收：RIPEMD160 普通/多签地址、WIF、助记词/HD 和完整 Account / protected-key 映射待完成。未进入阶段 3。Swift 6.1 配套环境、iOS 16 运行、真机和网络验证仍未新增证据。

日志：`.tools/stage2-extra-gate.log`、`.tools/stage2-native-regression.log`、`.tools/stage2-extra-ios-build.log`，均退出码 0。`Tools/verify-stage1.sh` 全量回归也以 0 退出（`.tools/stage2-extra-regression.log`），包含原 base/extra 反向验证、Go AST 覆盖比对、格式检查和主包 iOS 目标构建。

## 阶段 2：WIF（2026-10-27）

- 新增 `PrivateKey(wif:)` / `exportWIF()`，仅支持 Go 的压缩 ECDSA P256 格式。导出明确返回明文密钥字符串，不自动保存文件或加入钱包。
- `wif.json` 的一组标量/字符串直接复用 ontology-crypto `TestKey2WIF` / `TestWIF2Key`；另两组为固定 scalar 1 和 P256 阶减 1 的 Go 导出边界。`Tools/GoFixtures/wif` 的普通验证会重新计算确定性规格并检查完整集合，不重写 fixture；同时测试 `WIF2Key` 与 SDK 使用的 `GetP256KeyPairFromWIF`。
- 正式 Swift API 的导入私钥、公钥编码与导出 WIF 全部匹配 3 组 Go 向量。Swift 导出记录由 Go 验证通过。新测试覆盖全部字符串截断位置、校验和、非法字符/空白/超长输入、错误版本/压缩标记/长度、零及越界私钥和其他 descriptor 导出拒绝。
- 边界测试发现 CryptoKit 的非法 scalar 会直接抛出后端错误；现由 native provider 映射为 `CryptoError.invalidPrivateKey`，与扩展 provider 一致。Go 缺失头部和短输入检查的差异已记录，没有将非法输入行为照搬到 Swift。
- `Tools/verify-wif.sh` 通过，主包 40 项测试通过；native 45 组、extra 37 组正式反向验签回归通过，扩展 5 项测试通过。`Tools/verify-stage1.sh` 全量回归及主包 generic iOS Simulator 构建通过。格式、shell 语法和 diff 检查通过。
- 阶段 2 仍未完成：普通/多签地址与排序、助记词/HD、完整 Account 和 protected-key 映射待完成。阶段 3 钱包 WIF 导入及 Keychain 未实现。未新增 Swift 6.1 配套环境、iOS 16 实际运行、真机、远端 CI 或网络验证声明。

日志：`.tools/stage2-wif-gate.log`、`.tools/stage2-wif-native.log`、`.tools/stage2-wif-extra.log`、`.tools/stage2-wif-regression.log`，均通过。

## 阶段 2：地址、HASH160 与公钥排序（2026-10-27）

- 新增默认 RIPEMD160、`Address(vmCode:)` / `Address(contractCodeHex:maximumBytes:)`、`PublicKey.address()` / `sorted` / `uncompressedRepresentation()`、`VerificationScript` 和普通/多签/bookkeeper 地址。Go 的单钥 Ethereum 特殊规则、门限及 16 钥上限、重复密钥保留规则均有测试。
- 普通 HASH160 复用 Bitcoin Core v28.0 的未修改 RIPEMD160 最小源码子集（MIT），Git 提交和六个文件 SHA256 锁定。新增 `check-vendored.py` 并接入阶段 0 门禁；不增加另一套曲线库，主包仍不依赖 OpenSSL 扩展。C++20 目标在 SwiftPM 中独立编译，Swift 并发边界只接收和返回 Data。
- `Tools/verify-addresses.sh` 通过。Swift 实际导出与 Go 完整比对：16 个公钥/未压缩坐标/单钥脚本及地址、6 组多签/排序/bookkeeper 结果、12 个 RIPEMD160 块边界与百万字节输入、4 个合约代码地址。Go 导出工具同时核对 SDK 的 `GetMultiAddr`、`GetAdddrByPubKey` 和 `utils.GetContractAddress` 包装接口。另原样复用 ontology-crypto 的 `TestSort` 七个公钥和期待顺序，来源标记与新增派生向量分开保留。
- 主包 42 项、扩展包 6 项测试通过；全部 45 + 37 组生产 Swift 签名仍被 Go 接受。阶段 1 全量回归、AST 覆盖核对与两个包的 generic iOS Simulator 构建通过。两个 iOS Simulator 架构 arm64 / x86_64 均编译了新增 C++ 原语。iOS 构建日志无警告/错误；SwiftPM 仍有第三方 BigInt 清单的 watchOS 弃用警告。
- 自有 Swift 格式检查、C/C++ 桥接的 Wall/Wextra/Werror 语法检查通过。Bitcoin Core 未修改源码在单独 Wextra 检查中有两个未使用参数，补充检查仅对上游文件允许此诊断；未对正式构建添加全局警告屏蔽。C/OpenSSL 的单独语法检查使用 Homebrew 头文件，正式互通和 iOS 构建使用锁定 XCFramework。
- `GetMultiAddr` / `GetAdddrByPubKey` 的文件级初始阶段猜测从 4 改为计划所属的阶段 2；加上 `GetContractAddress`，SDK 公开声明映射累计 52 / 770。没有因此声明交易阶段完成。阶段 2 还需助记词/HD、完整 Account / protected-key 和其余 helper 映射；未进入阶段 3。
- 最低 Swift 6.1 配套环境、iOS 16 实际运行、真机、远端 CI 与网络验证仍待执行。

日志：`.tools/stage2-address-gate.log`、`.tools/stage2-address-regression.log`、`.tools/stage2-address-extra-ios.log`、`.tools/stage2-address-native-gate.log`、`.tools/stage2-address-crypto-extra-gate.log`，均退出码 0。

## 阶段 2：助记词与 P256 HD 私钥派生（2026-10-27）

- 新增 `Mnemonic`、`HDPath` 和 `HDPrivateKey`。BIP39 支持全部五种熵长度、校验、系统随机生成和显式种子导出；HD 使用 Go 的 `Nist256p1 seed`、P256、raw UInt32 child 索引、metadata、xprv 导入/导出与 xpub 序列化。曲线原语仍使用 CryptoKit，scalar 加法/取模使用已有 BigInt，HMAC/PBKDF2 使用成熟原语。
- 英语词表直接提取自已锁定的 Go 依赖，许可证、来源版本和两个文件 SHA256 加入依赖基准；CI/阶段 0 与运行时加载均校验。没有新增浮动依赖。普通类型描述和 Mirror 隐藏词组、熵、scalar 与 chain code。
- `Tools/verify-hd.sh` 退出码 0：12 组 phrase/entropy/seed、108 个完整 HD 节点全部与 Go 一致；Go 核对实际 Swift 输出。包含原始 SDK `TestGenerateMemory` 的固定词组与四个期待私钥，其他案例标记为派生数据。覆盖全部熵长度、原始 Unicode passphrase、普通/hardened child、UInt32 最大索引、父指纹、地址、xprv/xpub 和旧 SDK 未校验字符串入口。
- Go 的非空原始 mnemonic 恢复入口明确保留，另提供严格校验的 Mnemonic 类型。保留 Go 子私钥 IL 相加取模规则；新增 IL=N、零结果、格式/校验和错误、深度 255 与显示脱敏测试。Go depth 溢出回绕在 Swift 中改为报错。公开 HD 父节点的子派生尚未实现，不声明整个 BIP32 迁移完成。
- 主包 45 项、扩展包 6 项测试通过；阶段 0/1 回归、源码/词表校验、覆盖 AST 比对、Go 5+7 原探针反向验签与两个包 generic iOS Simulator 构建通过。自有 Swift 格式、shell 语法及 diff 检查通过。SwiftPM 仍有既有第三方 BigInt 清单弃用警告；iOS 构建无新增编译警告/错误。
- SDK 实现声明映射累计 57 / 770。阶段 2 尚有公开 HD 子派生、coin 常量目录、Account/protected-key 和 helper 映射及最终审计；阶段 3 未开始。最低 Swift 6.1 配套环境、iOS 16 实际运行、真机、远端 CI 与网络验证没有新增结果。

日志：`.tools/stage2-hd-gate.log`、`.tools/stage2-hd-regression.log`、`.tools/stage2-hd-extra-ios.log`，均退出码 0。

## 阶段 2：密钥保护交换格式（2026-10-27）

- 新增不可变 `ProtectedKey`、`ScryptParameters` / `ScryptLimits`，实现 scrypt + AES-GCM 加解密、旧 CTR 导入与改密升级。使用 CryptoSwift scrypt/CTR、CryptoKit GCM 和 Security salt；没有新依赖、密码缓存、磁盘钱包或 Keychain 操作。
- Go 的 nonce/key 截取、原始地址 AAD、EC 最短大端 scalar、Ed25519 seed||public64、旧 CTR 地址 salt、默认参数和 DKLen=32 均有固定向量。SM2/P224 通过明确注入 OpenSSL context 解密；Go 不支持的 Ethereum wrapper 返回错误。
- `Tools/verify-protection.sh` 退出码 0，Go 接受 20 组 Swift 保护数据，逐项核对元数据、密文并实际解密。包含 ontology-crypto `TestDecrypt` 原始 JSON、密码、scalar 和默认 scrypt 参数；其他记录为固定公开 scalar/seed/salt 的派生数据。共享 fixture / 测试适配器由门禁比较一致。
- 最终主包 49 项测试通过；扩展包 7 项测试通过。覆盖错误密码、GCM address/key/salt 篡改、空密码拒绝、密码修改、源值不变、EC/Ed25519 未知元数据保留、字段别名歧义、schema、scrypt 溢出和资源预算。Go 20 组反向比对再次通过。
- 固定 scalar-1 的旧 CTR 明文只有一个字节，测试密码 `[1]` 恰好解出原 scalar；独立 Go 检查确认，并已固化在导出器和 Swift 测试。地址核对可拒绝解出不同密钥的错误密码，不能对无 MAC 的 CTR 声称完整密码认证。所有新加密和改密输出 GCM。支持边界及与 Go 的非法输入差异见 `CRYPTO.md` / `COMPATIBILITY.md`。
- 阶段 0/1 全量回归、覆盖 AST 比对、Go 原 base/extra 反向验签和主包 iOS 构建通过；最终元数据保留检查后，主包 49 项及两个包 generic iOS Simulator 构建再次通过。自有 Swift 格式、shell 语法和 diff 检查通过。iOS 构建无新增警告/错误；既有 BigInt 清单警告仍属于第三方 SwiftPM 清单。
- 本轮为密钥保护原语及交换数据实现，AccountData/钱包整合尚未完成，SDK 声明映射仍为 57 / 770。阶段 2 另有公开 HD 子派生、coin 目录与 helper 审计；未进入阶段 3。最低 Swift 6.1 配套环境、iOS 16 实际运行、真机、远端 CI 与网络没有新增验证。

日志：`.tools/stage2-protection-gate.log`、`.tools/stage2-protection-regression.log`、`.tools/stage2-protection-final-tests.log`、`.tools/stage2-protection-final-ios.log`、`.tools/stage2-protection-final-extra-ios.log`，均退出码 0。

## 阶段 2：Account / AccountData 整合（2026-10-27）

- 实现软件 Account 的创建、导入、同步签名原语、async TransactionSigner、显式私钥导出及 KeySigner 适配；AccountData 的加密创建、导入/解密、身份绑定、metadata 更新、改密、参数关联及值复制。没有持久化、密码缓存、Keychain 或网络访问。
- Go 验证 19 组实际 Swift 账户交换数据，覆盖既有 GCM/CTR、曲线及算法标签组合；11 个 Go 工厂方案的 Swift 新建账户可由 Go 解密并验签。179 个 helper 案例核对类型名、曲线、方案与旧编码前缀规则。原始 TestDecrypt 的非地址 AAD 仍由 keypair 保护格式测试覆盖，不将其冒充可用钱包账户。
- 账户服务重用 82 个既有场景，Swift 验证冻结 Go 签名，并实际输出 45+37 个账户服务签名，Go 全部接受。SM2 账户服务沿用 Go 默认 ID，输出明确标记空 ID；底层自定义 ID 测试保持独立。Go 验证器新增实际 ID/metadata 绑定检查，账户专用模式仅改变默认 ID 期待。
- 主包 51 项、扩展包 8 项测试通过。验证了错误密码、元数据地址/公钥不匹配、有效 GCM 密文对应其他私钥时拒绝恢复、标签/默认/lock 更新、未知扩展保留、参数和数据副本隔离、显式 key replacement，以及 signer 不要求私钥 getter。创建遵守 Go 限制，导入保留其他合法可恢复组合。
- 修复 Go CheckKeyTypeCurve 对未知类型的默认 true、GetAccount 忽略公钥/地址元数据及 Clone 可变别名等遗漏；无效原始私钥或不可能签名组合提前报错。旧 GetCurveName 的 header-only 行为有独立兼容接口，typed curve.name 给出实际曲线。
- `account.go` 全部 20 个导出声明均有映射（Signer 前已映射，其余本轮 19 个）；累计 76 / 770。阶段 2 仍需公开 HD 子派生、coin 目录、utils helper 和全量审计；没有进入阶段 3。
- 基础阶段全量回归、源码/词表/依赖校验、AST 覆盖对比、原 base/extra Go 反向验签通过。两个包当前 Xcode generic iOS Simulator 构建通过，自有格式及 shell/diff 检查通过。未新增最低 Swift 6.1 配套环境、iOS 16 实际运行、真机、远端 CI 或网络验证结果。

本轮执行账户门禁的全部校验子步骤；最终测试由带账户导出环境变量的 `Tools/verify-stage1.sh` 完整回归承载，随后重新执行 Go 账户/工厂/签名核对。日志 `.tools/stage2-account-regression.log`、`.tools/stage2-account-extra-ios.log` 均退出码 0；`Tools/verify-accounts.sh` 已加入 CI。

## 阶段 2：P256 公开 HD 派生（2026-10-27）

- 新增 `HDPublicKey`、`HDPrivateKey.publicNode(context:)` 和可选 `P256PublicKeyTweakProvider`，支持 xpub 导入/导出、普通 child/path、链码及元数据。主包可独立导入/查看，派生通过明确注入 OpenSSLProvider 完成点运算。P256 普通 key/signature 仍由 CryptoKit 优先处理；没有改变包依赖方向或新增第三方依赖。
- Go fork 的公开分支仍按 x^3+B 解压 P256，遗漏 -3x，之后可能返回错误或 panic。测试独立保存该错误分支是否匹配正确结果；Swift 使用上游 OpenSSL 点乘/点加，以 Go 私有 CKD 后 PublicKey() 的字节作为正确期待，未实现自有椭圆曲线或复制错误公式。
- 24 组实际 Swift 公开派生与 Go 私有路径的公钥、链码、父指纹、深度、child index、xpub 完全一致。Go 正常解析 Swift xpub；其原公开分支在全部 24 个案例中都未得到正确私有路径结果。数据来源为既有固定种子，无节点或随机采样依赖。
- 测试覆盖 root/已 hardened 私有父节点、中间普通路径、最大普通索引、缺少公开后端、hardened 拒绝、depth 255、格式、zero/N/N+1 tweak、结果无穷远及 16 个并发公开派生。zero/N 规则与已接受的私有模派生一致，零子密钥仍报错。
- 主包 52 项、扩展包 10 项测试通过，基础阶段完整回归、AST 映射及两个包 generic iOS Simulator 构建通过。Go 再次接受最终输出的全部 24 节点。自有格式、shell/diff 检查及 C 桥接 Wall/Wextra/Werror 语法检查通过；单独 C 语法检查使用本机 Homebrew 头文件，正式测试/构建使用锁定 XCFramework。
- 本轮补充 HD 依赖类型能力，SDK 声明映射维持 76 / 770。阶段 2 尚有 coin 目录、PubKeysEqual / HasAlreadySig 及全量审计，不进入阶段 3。最低 Swift 6.1 配套环境、iOS 16 实际运行、真机、远端 CI 与网络没有新增验收结果。

执行了 `verify-hd-public.sh` 的 fixture/Swift 测试/Go 反向核对子步骤；最终全量回归由带 ONT_HD_PUBLIC_RECORDS 的 `verify-stage1.sh` 承载。日志 `.tools/stage2-hd-public-tests.log`、`.tools/stage2-hd-public-regression.log`、`.tools/stage2-hd-public-extra-ios.log` 均退出码 0；公开 HD 门禁已加入 CI。

## 阶段 2：目录、签名辅助与完整验收（2026-10-27）

- 补齐 94 个 Go coin 常量的 typed hardened 目录和两个签名辅助接口，Go 验证 9 个多重集、328 个签名集合案例。阶段 2 全部 124 声明映射闭合，累计 172 / 770；没有用集合去重替代重复次数，也没有让 coin 标签改变 P256 派生曲线。
- 审计发现 SM2 d=N-1 在实际后端签名中不能及时返回。通过进程状态确认并仅终止本次工作区测试进程后，生成器排除 N-1，Swift/C 在 SM2 签名前增加成熟 BN 范围检查。新定向测试证明同一导入密钥的 ECDSA-on-SM2 仍有效，SM2 签名明确报 invalidPrivateKey。失败/终止的早期日志不作为验收通过证据。
- `bash Tools/verify-stage2.sh` 完整执行，退出码 0。所有固定数据先由 Go 独立验证，再由主包 53 项、扩展包 12 项测试生成实际输出并交给 Go 核对；包括两个 45+37 签名分组、WIF、HD、公开 HD、地址、保护格式、账户、全部工厂和目录/helper 表。
- Go 接受 10 个密钥/82 个冻结签名、3 组 WIF、12 种子/108 私有 HD 节点、24 公开 HD 节点、16 公钥/6 多签/12 RIPEMD160 向量、20 保护数据、19 账户、11 工厂方案、94 coin/9 多重集/328 签名集合场景。签名数据重复使用但分别验证低层原语与账户服务；账户默认 SM2 ID 与底层自定义 ID 期待没有混淆。
- AST/依赖/源码与词表/共享数据和测试适配器核对、格式及两个包当前 Xcode generic iOS Simulator 构建通过。CI 合并使用同一个完整阶段 2 门禁，保留独立子门禁便于定位，远端 CI 尚未执行。自有 crypto 代码未发现 unchecked Sendable、nonisolated(unsafe) 或整体 MainActor 标注。
- Swift tools 6.1 / Swift 6 / iOS 16 声明保持不变；实际验收编译器为用户指定的当前 Xcode 27.1 / Swift 6.4。Swift 6.1 配套 SDK、iOS 16 实际运行、真机和网络结果仍未新增，不因此声明满足发布要求。
- 阶段 2 当前工具链本机验收通过，下一阶段为 Keychain 钱包及导入导出生命周期，完整阶段 3–9 范围保持不变。

最终证据：`.tools/stage2-acceptance.log` 退出码 0。详见 `STAGE2.md`；Go 对照工作区保持未修改。

## 阶段 3：存储基础与身份 ID（2026-10-27，未验收）

- 新增版本化无损快照、Keychain 存储接口与实现、串行工作队列及取消语义；使用 LAContext.interactionNotAllowed 消除旧认证 UI API 的自有弃用警告。
- 7 个固定 nonce 的 IdentityID 与锁定 Go CreateID / VerifyID 双向一致；Go 遗漏版本字节校验，Swift 严格拒绝非 0x41，见 STAGE3.md。覆盖新增 3 个声明，累计 175 / 770，阶段 3 的其他接口仍 pending。
- 主包 62 项报告含 61 项实际执行通过和 1 项默认跳过的真实 Keychain 测试；当前 Xcode OntSDK generic iOS Simulator 构建通过。初次 iOS 命令误用包名 ont-sdk 作为 scheme 返回 65，纠正为既有 OntSDK scheme 后构建成功，前次失败不作为验收证据。
- 显式开启真实 Keychain 测试，命令行宿主返回 -34018（缺少 entitlement），该测试未通过。没有用 mock、普通磁盘或旧式 Keychain 替代真实验证；后续需要具备权限的模拟器/真机宿主。
- 钱包完整模型、业务导入校验、actor 事务及 Go 钱包往返尚未完成。当前进度不等于阶段 3 验收；继续执行完整迁移目标。

## 阶段 3：Controller / Identity 值模型（2026-10-27，钱包阶段未验收）

- 补齐 Controller / ControllerData 与 Identity 的生成、导入、解密、签名、明确私钥导出、密钥替换、改密、列表查询和编辑；保留未知字段、Extra、默认项和自定义 scrypt。修复 Go 的字段遗漏、参数未继承及元数据未绑定问题，详见 STAGE3.md。
- 全部 19 个既有 Go 加密账户向量派生为控制者/身份交换数据，13 条原生和 6 条扩展的实际 Swift 结果经 Go 解密和验签接受；11 个控制者工厂方案的随机新建加密数据及签名也全部通过 Go 验证。随机签名不要求字节相同。
- `Tools/verify-identity.sh` 完整门禁退出码 0。主包报告 66 项（65 项实际通过、1 项真实 Keychain 默认跳过），扩展包 13 项通过；两个当前 Xcode generic iOS Simulator 目标构建通过。自有 Swift 格式和并发编译通过，仅保留既有 BigInt manifest 的上游 watchOS 弃用诊断。最后类型化初始化新增后另做定向回归。
- 累计 207 / 770 声明映射。6 个 DDO / 密钥状态声明根据 native_contract.go 的实际引用归到阶段 6，仍为 pending，总范围不变；未用移除接口制造完成。CI 在现有两套完整回归后检查身份输出，避免重复高开销派生；远端尚未执行。
- 证据为 `.tools/stage3-identity-gate.log` 与 `.tools/stage3-identity-final-targeted.log`。真实 Keychain 仍受已记录宿主 entitlement 限制；钱包 actor、完整文档、Go 钱包往返和阶段 3 全量验收未完成，后续 4–9 范围不变。

## 阶段 3：完整钱包业务与 actor 事务（2026-10-27，平台验收 pending）

- 实现完整 WalletDocument、Wallet actor 和 WalletRepository：字段/默认/标签/重复校验、账户和身份工厂/查询/编辑/删除、WIF、改密、密码可选的完整导入、批量导入与加密导出。单一仓库管理唯一会话，变更在 await 期间排队；提交成功后更新内存，写入失败保留旧快照，取消按实际提交结果处理。
- 50 个并发变更全部保留 revision，覆盖写入失败、错误密码、取消、批量原子性、导入前完整解密、旧会话失效及字段保留。没有密码/私钥缓存；不把内存故障注入存储当作真实 Keychain 验证。
- `Tools/verify-wallet.sh` 退出码 0：主包报告 75 项（74 项实际通过、1 项真实 Keychain 默认跳过），扩展包 14 项通过。真实 Go OpenWallet 接受 19 个实际 Swift 完整钱包与账户签名，分别验证账户与控制者的私钥恢复；未知 9007199254740993 边界用 UseNumber 完整比较。两个当前 Xcode iOS Simulator 目标编译通过。
- 累计 253 / 770 声明有映射，阶段 3 共 82 个声明，81 个业务声明有映射；utils.IsFileExist 的平台替代仍 pending。阶段 3 仍未验收：Keychain entitled 运行与完整阶段审计未完成；最低工具链/运行时、真机、远端 CI 和网络结果未新增。下一步构建并运行真正的 Keychain 测试宿主。
- 证据 `.tools/stage3-wallet-tests.log`、`.tools/stage3-wallet-extra-tests.log`、`.tools/stage3-wallet-gate.log`。Go 对照源码未修改；CI 仅新增钱包输出复核，未声称远端运行成功。

## 阶段 3：真实 Keychain 与完整本机验收（2026-10-27）

- utils.IsFileExist 用 Foundation 原生 API 替代，8 个文件/目录/链接边界场景双向一致；阶段 3 全部 82 声明映射闭合，累计 254 / 770。
- 普通 macOS CLI 与 iOS 独立 xctest 实际返回 -34018，OntSDK 产品 scheme 的空 TestConfigurations 也未被算作测试成功。新增 xcodeproj 1.25.1 生成的专用 App 宿主，链接生产 OntSDK，并复用存储测试。
- `Tools/verify-stage3.sh` 全部执行退出码 0，证据 `.tools/stage3-acceptance.log`：主包报告 76 项（75 项实际通过、1 项宿主专用测试默认跳过），扩展包 14 项通过；此前全部 Go/core/crypto 门禁、身份、钱包、8 个文件系统案例以及两个 iOS 目标构建通过。
- iOS 27.1 arm64 专用宿主执行 8 项，xcresult 确认零失败/跳过；包括真实 Generic Password 属性、CRUD、Keychain 钱包改密、失败不改变原数据、重新打开和签名。检查实际 Mach-O 模拟权限与隔离访问组后才更新验证文件，没有读取用户钱包 service。可复核摘要 `validation/stage3-keychain-simulator.json`。
- 最后仅将测试 bundle 配置为当前 XCTest/Testing 框架所需 minimum=17（由框架 plist 读取），SDK 和宿主 App 保持 iOS 16；`.tools/stage3-keychain-final.log` 再次完成 8 项实际测试。自有 Swift 没有编译/并发警告；Xcode 无 AppIntents 元数据提示和上游 manifest 诊断未全局屏蔽。
- 阶段 3 在当前 Xcode 本机验收通过，可以继续阶段 4。Swift 6.1 配套环境、iOS 16 实际运行、真机、远端 CI 和网络集成仍待最终发布验收，不宣称完整 SDK 迁移完成。

## 阶段 4：草稿与基础脚本（2026-10-27，未验收）

- 实现 OntClient 不可变 TransactionDraft / TransactionEnvelope / RawTransactionWitness，OntCore ContractDeployment / 原始字节元数据和 NeoScriptBuilder。支持三个标准 payload 类型，保留单独 EIP155 raw 路径，未加入未验证的签名类型或网络广播。
- 原始 Go program_test.go 的 0…19999 整数范围复用，新增整数/字节长度与 metadata 边界。Go 独立接受实际 Swift 的最终 8 个交易和 42 个脚本记录，普通/跨链 hash、nonce/gas 最大值、非对称地址字节、SetPayer、ExtraSigners 去重与最多 16 地址均一致。
- 主包完整回归报告 80 项（79 项实际通过、1 项真实 Keychain 在普通宿主默认跳过）、当前 Xcode generic iOS Simulator 编译通过。最终增加 Go SetPayer / 原始 signer 输入正向对照后 4 项定向测试、Go 复核再次通过；未重复无变化的高开销回归。
- 本轮 SDK 源码只增加值类型和聚合导出，既有钱包/加密实现保持原逻辑。新增 4 个公开声明映射，累计 258 / 770。签名服务、witness 校验、完整参数和有限模式解析仍待完成，不标记阶段 4 验收。
- `.tools/stage4-draft-gate.log`、`.tools/stage4-draft-final-tests.log`、`.tools/stage4-draft-output-gate.log` 为证据。未新增 Swift 6.1 配套环境、iOS 16 实际运行、真机、远端 CI 或网络结果。


## 阶段 4：单签、多签与不可变授权（2026-10-27，阶段未验收）

- 新增 VerificationProgram、TransactionWitness、PartiallySignedTransaction、SignedTransaction 及外部 signer 流程；分离结构解析、部分签名与完整授权，payer / ExtraSigners 先固定再签名，支持主链 / Layer2 签名域和显式 legacy 账本策略。
- 169 个冻结 Go 交易记录复用全部 76 个密钥 / 方案组合，并补充 25 个固定密钥及多账户、多签、混合算法、不同门限、取消、恶意 signer 和非法输入边界。正常校验不重新采样签名。
- 完整 `bash Tools/verify-transaction-signing.sh` 退出码 0（`.tools/stage4-signing-gate.log`）。主包报告 86 项（85 项实际通过，真实 Keychain 在普通宿主按既有条件跳过 1 项），OpenSSL 扩展 15 项实际通过。106 个原生和 60 个扩展 Swift 有效交易均经 Go 实际授权验证及每个签名的方案/公钥/顺序核对，导入的完整原始字节保持一致。
- 两个当前 Xcode generic iOS Simulator 构建通过，包含 arm64 / x86_64、iOS 16 deployment target；这不等于 iOS 16 runtime 或真机测试。自有代码格式检查和 Swift 6 编译通过，仅有既有上游 BigInt manifest 的 watchOS 弃用诊断。
- 累计 261 / 770 公开声明有实现与证据映射。Go 的无效尾随签名、重复成员计数和同成员不同门限误合并已用固定反例复现并记录；Swift 明确拒绝或修正。任意 VM 执行、EIP155 完整语义、节点接纳和广播不由此门禁证明。
- CI 已加入实际签名输出和反向验证，但本地仓库无 remote，未执行远端 CI。本轮没有新增真实 Keychain、真机或节点运行结果；阶段 3 的历史验收不被重写。类型化参数、有限模式 Payload 解析及完整阶段审计仍待完成。


## 阶段 4：NeoVM / 原生 / WASM 类型化参数（2026-10-27，阶段未验收）

- OntContracts 新增显式参数枚举、受限编码器和三个通用离线交易工厂，OntSDK 聚合导出；保留所有 Go 可接受的标量表示、数组/结构体顺序和原生空参数补位，不依赖 Swift 反射或浮点金额。
- 22 个确定性 Go 向量与 Swift 实际输出的参数、调用代码、unsigned bytes 和 hash 一致；包含原 core TestUnexportFields 数据和新增 ABI 边界。Go 拒绝两个 I128 越界值，Swift 同样拒绝；额外校验深度、值数、字节上限以及恰好达到上限的输入。
- `bash Tools/verify-contract-parameters.sh` 完整门禁退出码 0，证据 `.tools/stage4-parameters-gate.log`。主包报告 88 项（87 项实际通过、真实 Keychain 在普通宿主跳过 1 项），扩展包 15 项实际通过；169 个冻结签名向量、106 / 60 个实际签名交易反验及两个 generic iOS Simulator 构建继续通过。
- 本轮同时修正签名 fixture adapter 中嵌套可选上下文引起的 #require 宏警告，先提取非可选方案再构造 Account；最终编译无此自有警告，仅有既有 BigInt manifest watchOS 弃用诊断。
- Go AST 重新生成并比较通过，共 770 个声明 / 46 个上游测试，264 个声明映射完成。三项通用离线调用构造按职责从文件默认猜测改归阶段 4，合约业务和网络接口仍在原后续阶段，不移除任何范围。
- 本轮未新增节点、真机或最低 iOS 16 runtime 结果；阶段 4 尚需有限模式 Payload 解析和完整验收。CI 已加入参数输出反验，尚未远端运行。


## 阶段 4：有限模式原生转账 Payload / 事件（2026-10-27，阶段未验收）

- NativeTransferPayload 识别 transfer / transferFrom / transferV2 / transferFromV2，检查固定结构语法、PACK 数量、地址、UInt8 版本、SYSCALL 与 EOF，不执行 VM。V1 严格 UInt64，V2 保留 BigInt；输出显式使用 Go 的脚本顺序。完整交易入口补齐 TransactionWitnessLayout，区分结构检查、部分签名与实际授权。
- 冻结 81 个 Payload/交易和 17 个事件场景；通过 Go AST 提取原 TestParsePayload script，复用原账户键/金额及 TestNewOntologySdk 原事件；网络用例的已知金额配确定账户并标为派生输入，没有执行网络测试。
- 用 Go 实测确认错误 SYSCALL、错误数组数量和 V1 溢出仍可被其 helper 接受，Swift 拒绝。补齐 Go 遗漏的版本 >15、合法 PUSHDATA、空列表及 V2 PUSHM1。4 个实际 witness 场景验证允许无效签名字节和空部分签名，但拒绝错误程序/指令。Go 结构解析不等于授权，这一点在 Swift 保持一致。
- NativeTransferEvent 无损读取数字，V2 whole × 10^9 + fraction，避免 Double 和不必要的 Int64 上限；保留 Go 对有符号整数的算术，不将未知事件方字符串认证为地址。实际 JSON 输出由 Go 两种事件模型解码核对，含 V2 超出 Int64 的金额。
- 最终 `bash Tools/verify-native-payload.sh` 退出码 0，日志 `.tools/stage4-payload-gate.log`。主包报告 91 项（90 项实际通过、普通宿主真实 Keychain 跳过 1 项），扩展包 15 项实际通过；Go 核对 76 个有效 Swift Payload / 7 个事件、事件模型 JSON 往返，已有 22 个参数和 106/60 个签名实际结果反验继续通过。
- 两个当前 Xcode generic iOS Simulator 构建通过（arm64 / x86_64、iOS 16 deployment target），自有代码格式及 Swift 6 编译通过；仅有既有 BigInt manifest 弃用诊断。没有新增 iOS 16 runtime、真机、节点或广播证据。
- 8 个声明新增映射，累计 272 / 770，46 个原 SDK 测试清单保留；AST 重新生成比较通过。其余交易 helper、完整阶段审计和后续 5–9 阶段未完成。CI 已加入实际结果反验，但未远端执行。


## 阶段 4：交易 document / RPC helper / legacy EIP155（2026-10-27，统一验收 pending）

- 完成 TransactionDocument、BlockDocument 和 LegacyEthereumTransaction；补齐五个 Go helper 的字段与处理语义。标准交易包括未签名、部分签名和未验证 signature bytes，保留输入字节并显式提供 Go 规范化；替换草稿丢弃旧 witness。区块补齐公钥和交易布局检查，不认证共识。
- 180 个标准交易记录复用全部已冻结签名/草稿及原 core 向量；120 个原生和 60 个 OpenSSL 扩展的原始 bytes、Go 规范化与 hash 通过 Go 反验。8 个块场景中 5 个有效，另有重复、根错误和错误 bookkeeper；已有 core 合法 EIP155 块通过较高层解析。
- 显式冻结 32 个 Ethereum 场景，验证 sender recovery、所有字段、交易 hash、实际签名 digest、Go hashUnsigned 和链域 hash；包括 chain ID/nonce/价格/数据极值、创建、恢复位、high-s、zero r/s、错误 v、canonical RLP、typed 交易与截断/尾随数据。正常 verifier 不签名，并绑定固定场景、输入规格、非法变体及公钥。
- 10 个有效 Swift Ethereum 结果中，8 个由原 Ontology core 接受；2 个 chain-zero / Homestead 分支原 core 会 NewPragueSigner(0) panic，使用同版 go-ethereum 的成熟 EIP155Signer 独立复核。所有 EIP SigHashForChain(0) 同样会在原 core panic，Swift 补齐；此差异不计为原 SDK 通过。原 GetTxData(EIP155) 返回 wrong payload type，Swift 保留正确重编码。
- 新增恢复功能仅桥接锁定 swift-secp256k1 / libsecp 的 recovery 和 signature normalize，校验 Ethereum 0/1 恢复位及 Homestead low-s；不实现曲线数学。普通 Go-compatible Ethereum verify 仍忽略恢复位，新 recovery API 则严格区分。Root 和 extra 的既有完整签名回归继续通过。
- 最终 `bash Tools/verify-transaction-documents.sh` 退出码 0，日志 `.tools/stage4-documents-gate.log`。主包报告 96 项（95 项实际通过、普通宿主真实 Keychain 跳过 1 项），扩展包 16 项实际通过；全部已完成阶段 4 增量 Go 反验及两个当前 Xcode generic iOS Simulator 构建通过。
- 自有 Swift 编译和格式通过，仅保留上游 BigInt manifest 既有 watchOS 弃用诊断。本轮修正上一增量 fixture adapter 的可选赋值上下文 #require 警告。C 恢复桥接在 arm64 / x86_64 iOS Simulator 构建通过，SDK deployment target 保持 iOS 16。
- AST 清单新增五项，累计 277 / 770，46 个原 Go 测试清单保留。CI 已加入实际结果反验但未远端执行。阶段 4 尚需统一职责审计与验收；未新增最低 iOS 16 runtime、真机、共识或节点广播证据，后续阶段仍未完成。


## 阶段 4：统一职责审计与本机验收（2026-10-27）

- 对照函数体审计八项 ont_sdk.go 文件级误归类：CreateWallet/OpenWallet 两个纯代理映射至已实现 WalletRepository 并补查实际 Go SDK 代理；SDK/网络三项仍 pending 阶段 5、凭证一项仍 pending 阶段 8、Layer2 两项仍 pending 阶段 9。原 770 个声明身份集合逐项比较不变、46 个原 Go 测试保留；当前阶段 23 项映射闭合，累计 279 项实现，钱包当前 84 项（历史 82 项快照不重写）。
- 完整 `bash Tools/verify-stage4.sh 04E8D21D-58EC-46F3-BA72-8E21F9369927` 退出码 0，日志 `.tools/stage4-acceptance.log`。包含阶段 0–3 全部门禁、全部阶段 4 fixture/实际输出反验、AST 重新生成比较、主包/扩展当前 iOS generic 构建及真实 Keychain。
- 在 iOS 27.1 App 测试宿主额外运行原始 20 项原生交易测试；连同既有 8 项 Keychain/钱包测试共 28 项，xcresult 核对实际设备身份、测试名、零跳过/失败/运行警告及 Mach-O entitlement。SwiftPM 主机报告 96 项（95 项实际通过、普通宿主 Keychain 跳过 1 项），扩展 16 项实际通过。
- 验收历史快照含 source SHA256 与完整宿主摘要，见 validation/stage4-local-acceptance.json；职责及明确验证边界见 STAGE4-AUDIT.md。新增宿主资源桥接仅在测试 target，不影响三个生产 Package。
- 本地阶段 4 接受，不等于发布：Swift 6.1、iOS 16 runtime、真机、节点/共识及后续 5–9 功能仍待完成。没有真实资产转账/部署/撤销，未运行远端 CI。


## 阶段 5：RPC/REST 原始 HTTP 操作与受限传输（2026-10-27，阶段未验收）

- 完成 HTTPTransport 注入、URLSession bounded streaming、不可变 RPCClient/RESTClient 与 NodeQueryClient 的全部 21 个读取操作及显式预执行/原始提交格式。默认 300 秒、限制字节、禁用重定向/cookie/credential/cache，无 SDK 层重试；actor 管理并发 ID，编码/派发前及响应后检查取消。高层 ClientMgr、广播已知 hash 错误、等待和合约服务仍 pending。
- 锁定 Go 通过 httptest 抓取 53 个操作 / 30 个响应场景；Swift 实际方法/path/query/JSON body 和 10 个有效无损响应交回 Go 比较通过。记录大小写/空值、缺失/错误 ID、HTTP 状态、字段别名与类型等 Go 行为，新增严格拒绝和 count=0 下溢修复。
- 真实 Foundation URLSession 仅连接 127.0.0.1 临时端口，成功、307 不跟随、503 单次发送、资源超时、Content-Length/EOF-stream 字节上限及请求次数测试通过。其余四项覆盖全部 query/submit 线格式、并发 100 ID、取消前/中、编码与资源错误。没有节点或资产操作。
- 最终 `bash Tools/verify-http-clients.sh` 退出码 0，日志 `.tools/stage5-http-gate.log`：主包报告 101 项（100 项实际通过、普通宿主真实 Keychain 默认跳过 1 项），扩展包 16 项实际通过；新 Go HTTP 固定/实际输出核对、格式和两个当前 Xcode generic iOS Simulator 构建通过。自有代码无编译/并发警告，仅有上游 BigInt manifest 既有诊断。
- CI 复用路径 `--after-stage4` 也实际通过，日志 `.tools/stage5-http-ci-path.log`；它只补跑 live loopback 测试并核对已有实际输出，不代替主包完整回归。独立脚本和最初探针的任务私有 server 均已停止，日志保留。
- 九个公开声明新增映射，累计 288/770，46 个原 Go 测试仍保留。阶段 4 脚本改为检查已验收覆盖不回退，允许后续阶段新增实现；历史 279/770 和 source-hash 报告保持不变。远端 CI 尚未运行。
- 本轮没有 HTTP iOS runtime、真机、真实节点、广播接纳或最终发布证据；阶段 5 和后续 6–9 仍未完成。


## 阶段 5：类型化节点、显式广播与单调时钟等待（2026-10-27，阶段未验收）

- 新增 NodeClient 与 CrossStateLeafHashes；查询直接返回已有区块/交易、合约、事件、mempool、证明响应和无损 JSON 模型。后台选择不可变，SDK 不整体 MainActor，无不安全 Sendable 标注。预执行/广播显式分离，派发前核对签名域或 Ethereum chain ID；广播异常保留已知 hash 和 underlyingError，收到 hash 必须与本地一致，不自动重试。
- 单调 NodeClock 可注入；初次查询和在途轮询计入 deadline，结构化子任务响应取消并清理。测试覆盖高度回退、UInt32.max、初次/暂时查询失败、超时、取消和时钟 waiter 清理；补验迟到查询丢弃、派发前取消、派发后广播取消保留 hash，以及正确/错误 chain ID 的预执行和广播。
- Go nodeclient 工具实际运行锁定 ClientMgr + httptest，151 条固定记录包含 75 条 Go 接受、73 条 Swift 接受；两个差异为 null block count 下溢与合约尾随数据拒绝。Swift RPC 及 REST 支持的方法逐项核对，实际输出交回 Go 比较 151 条结果。继承 core.json 的精度差异样本仍由既有核心测试验证；没有新采样签名或访问真实节点。
- 完整 `bash Tools/verify-http-clients.sh` 退出码 0，日志 `.tools/stage5-node-gate.log`：主包报告 109 项（108 项实际通过、普通宿主 Keychain 默认跳过 1 项），扩展包 16 项实际通过；Go HTTP 53 操作/30 响应固定检查、53 实际操作/10 结果反验、新增类型化固定/实际输出检查及严格格式检查通过；两个当前 Xcode generic iOS Simulator 构建成功（arm64/x86_64，iOS 16 deployment target）。只有上游 BigInt 清单已有 watchOS 弃用诊断，自有代码无编译/并发警告。
- 完整回归之后补充 Ethereum chain ID 派发前校验场景，同一测试单独重跑通过，日志 `.tools/stage5-node-chain-tests.log`。源码逻辑未因此改变。
- CI 增加 ONT_NODE_CLIENT_RECORDS 与输出归档，沿用阶段 4 的完整测试输出，不重复高开销 KDF。--after-stage4 本地复用路径的本轮结果见 `.tools/stage5-node-ci-path.log`，远端 CI 未运行。
- 新增 26 项声明映射，累计 314/770；逐项核对全部 770 个 API 身份与 46 个原 Go 测试未丢失，阶段 4 既有映射保留。主类型/工厂聚合和合约服务仍 pending。此为阶段 5 增量，不是阶段 5 验收。
- 没有新增 iOS 网络 runtime、iOS 16 实际运行、真机、节点接纳或共识结果；阶段 6–9 与最终发布门槛保持待完成。


## 阶段 5：NeoVM/WASM 部署、调用与预执行服务（2026-10-27，阶段未验收）

- 新增 OntContracts.NeoVMContract / WasmVMContract：同步 invocation/deployment 返回不可变草稿，异步 preExecute 构造零 gas 交易，invoke/deploy 才显式签名与广播。支持 TransactionSigner、可选编码限制、明确 nonce、payer/ExtraSigners 和节点选定的签名域；不要求导出私钥，不隐式重试。
- Go vmcontracts 导出器复用 contract-parameters.json 全部 18 组 NeoVM/WASM 输入（包括原 TestUnexportFields），实际调用公开构造/预执行函数，httptest 捕获请求；nonce 明确归一。6 组部署覆盖空、Unicode/NUL、非 UTF-8 元数据及对应 VM 标志；WASM 使用锁定 SDK 原 OEP4.wasm。Go 验证实际 Swift 的全部 24 笔签名交易，比较 unsigned、预执行 bytes、payer/ExtraSigners 后 unsigned/hash，执行签名授权和 payload 静态验证；没有执行合约或联网到节点。
- 最初无 export 的 WASM 测试占位模块被 Go payload 检查拒绝；已改为 SDK 原 OEP4.wasm 并保留完整验证，没有放宽为只验签。该中间失败不作为已通过证据。
- 新增两个 Go 非法部署探针：253 字节 name 使两个 convenience wrapper 忽略构造 error，nil transaction panic；Swift 先抛 invalidDeployment。错误路径测试覆盖签名拒绝、空 signer、编码/代码上限、取消前拒绝、节点失败单次派发及预执行错误；Layer2 签名域与重复 signer 去重也通过。
- 最终完整 `bash Tools/verify-http-clients.sh` 退出码 0，日志 `.tools/stage5-vm-gate.log`：主包报告 112 项（111 项实际通过、普通宿主 Keychain 默认跳过 1 项），扩展 16 项实际通过；既有 HTTP、151 条类型化结果及新增 18 调用/6 部署的固定/实际输出 Go 核对、严格格式检查全部通过；当前 Xcode 下两个 generic iOS Simulator 构建成功，自有代码无编译/并发警告，上游 BigInt 清单既有诊断保留。
- CI 新增 ONT_VM_CONTRACT_RECORDS 与实际输出归档；本地 --after-stage4 复用路径记录见 `.tools/stage5-vm-ci-path.log`，远端 CI 未运行。共享测试参数类型仅调整测试 target 的可见性，没有修改生产参数编码。
- 新增 9 项声明映射，累计 323/770；NeoVM/WASM 的 11 项公开声明映射闭合（另 2 项构造此前阶段 4 已实现）。原 770 项 API 身份及 46 个 Go 测试保留。SDK 聚合、ONT/ONG/OEP4 与后续阶段仍 pending。
- 没有实际部署、真实节点广播接纳、VM 执行、iOS 网络 runtime、iOS 16 实际运行或真机证据。本轮不构成完整阶段 5 验收或发布验收。


## 阶段 5：ONT/ONG V1/V2 与通用原生合约服务（2026-10-27，阶段未验收）

- 新增 NativeContract 通用调用/预执行，以及 NativeTokenContract(asset:format:node:)：覆盖 ONT/ONG 的单笔/批量转账、委托转账、授权、余额、额度、name/symbol、decimals、供应量和 ONG 提取/unbound。V2 仅切换方法后缀，原生合约 version 默认仍为 0；BigInt 基本单位金额，无浮点缩放。同步 draft 不签名或发送，异步操作接受 TransactionSigner 和可选 payer，签名前固定列表，沿用节点的签名域和不重试行为。
- Go nativecontracts 工具实际运行公开构造/查询接口：58 组交易复用原测试公开私钥和 native-payload.json 原 V2 金额，新增 0/UInt64.max/-1/2^200、空批次与角色边界；286 条查询由 httptest 捕获原始预执行请求，nonce 显式归一。Go 接受 182 项，Swift 接受 126 项，56 项差异是拒绝数值截断或失败 State；另外 26 项 missing Result 在 Go panic，Swift 报错。Go 原状态/数值保留在 fixture。
- Swift 实际输出交回 Go：逐项比较 58 笔 unsigned、付款人/ExtraSigners 后字节、hash 和签名授权，286 条预执行 bytes、接受状态和返回数值/原始字符串字节。所有实际发送由本地测试后端处理，没有运行真实节点调用。
- 四项新增测试还覆盖 V1 非法金额、错误资产 ONG API、空 signers、签名拒绝、参数限制、取消前拒绝、超时保留 hash/单次发送、UTF-8 错误/原始字节接口、nil/相同 payer、Layer2 域及通用 version=255 的原始方法调用。通用预执行保留 State=0，资产 typed 查询主动返回 executionFailed。
- 最终完整 `bash Tools/verify-http-clients.sh` 退出码 0，日志 `.tools/stage5-native-gate.log`：主包报告 116 项（115 项实际通过、普通宿主 Keychain 默认跳过 1 项），扩展 16 项实际通过；HTTP、类型化节点、VM 服务和原生资产的固定/实际输出 Go 核验、严格格式检查均通过；两个当前 Xcode generic iOS Simulator 构建成功，自有代码无编译/并发警告，只有上游 BigInt 清单既有诊断。
- CI 增加两份原生资产 Swift 实际输出并合并交给 Go 核对；本地 --after-stage4 复用路径日志 `.tools/stage5-native-ci-path.log`，远端 CI 未运行。
- 新增 62 项声明映射，累计 385/770；ONT/ONG 的全部 60 项公开声明及两个通用原生网络方法映射闭合。原 770 个 API 身份、46 个 Go 测试及既有阶段 4 映射保持不变；SDK 聚合和 OEP4 仍 pending，完整阶段 5 未验收。
- 无真实转账、授权或 ONG 提取；离线验签与构造不证明合约会接受负金额或满足全部执行授权，也不证明余额、节点接纳或共识。iOS 16 runtime、真机、实际网络运行和最终发布检查仍待完成。


## 阶段 5：OEP4 全部接口与事件语义（2026-10-27，阶段未验收）

- 新增 OEP4Contract、OEP4Transfer 与 OEP4TransferEvent：纯同步 draft，显式单签/多签、批量、预执行式查询及交易/区块事件读取。输入 amount 和查询 decimals/供应量/余额均为 BigInt，未对 OEP4 decimals 套用原生 UInt8 限制；文本可取原始 Data。signers 只需 TransactionSigner，支持独立 payer、组地址付款、Layer2 域与取消，不要求导出私钥。
- Go oep4contracts 工具从原 TestOep4 提取 scriptHash，复用原金额/fees、已有公开测试密钥与 11 种响应；AST 读取真实 wrapper 的方法名，公开 NeoVM 构造器生成 39 组确定性 unsigned、组地址、最终 unsigned/hash。6 组 MultiSignTransferFrom 固定保存原 approve 错误字节，并用 transferFrom 构造器产生修正协议预期。未调用成功的原签名 convenience wrapper 重采样签名。
- Swift 实际 39 笔签名交易交回 Go 检查完整 unsigned 前缀、hash、签名授权及 payload；55 个查询实际调用 Go 原公开方法 + httptest 捕获请求，比较 Swift 零 gas bytes/接受与返回值。Go 接受 35、Swift 接受 30；五项 State=0 的成功转换在 Swift 拒绝，另五项 missing Result 的 Go panic 改为错误。
- 15 组事件使用 Go FetchTx/FetchBlock 公共接口，覆盖原测试 from 地址、正常/错误合约、非 transfer/二进制名称、空事件/通知/区块成员、错误状态形状和区块聚合。保留 Go 原始结果与三项 panic，Swift 跳过空值和畸形通知，只返回 transfer 名称；底层四 hex 字符串解析仍保留任意原名称。实际事件名称字节、地址、金额和正常 String 描述均交回 Go 核对。无效合约字符串不得匹配零地址另有 Swift 测试。
- 初次固定重导出因 Go 非法 UTF-8 描述在 JSON 编码后替换、内存值仍含原始字节而比较失败。导出器现在仅对显示 description 做与 JSON 相同的编码往返归一，原 nameHex 保留；冻结 JSON 未被放宽或改写，通过原文件重复验证及 Swift 输出反验。
- 三项新增测试还覆盖空批次、批量缺失 signer、非法阈值/17 成员、重复成员不足阈值、拒签、取消、参数上限、超时 hash 保留/单次派发、UTF-8 与原始字节、Layer2 多签及跨域拒绝。公开签名便利服务不模拟合约执行，低层事件解析也不认证执行成功。
- 最终完整 `bash Tools/verify-http-clients.sh` 退出码 0，日志 `.tools/stage5-oep4-gate.log`：主包报告 119 项（118 项实际通过、普通宿主 Keychain 默认跳过 1 项），扩展 16 项实际通过；HTTP、节点、VM、原生 token、OEP4 固定与实际输出 Go 核验、严格格式检查和两个当前 Xcode generic iOS Simulator 构建通过。自有代码无编译/并发警告，只有上游 BigInt 清单既有诊断。
- CI 新增 ONT_OEP4_RECORDS 与实际输出归档；本地 --after-stage4 路径记录在 `.tools/stage5-oep4-ci-path.log`，远端 CI 未运行。新增 19 项映射，OEP4 全部声明闭合，累计 404/770；全部 API 身份、46 个原 Go 测试及既有阶段 4 映射保持不变。
- Go 对照源码仍为干净的 7be3a87。阶段 5 尚需 SDK 聚合和阶段覆盖审计，不提前进入阶段 6。无真实 OEP4 调用、资产、节点接纳/共识、iOS 网络 runtime、iOS 16 实际运行或真机证据，最终发布仍待完成。


## 阶段 5：不可变 SDK 入口与职责审计（2026-10-27，阶段未验收）

- 新增 OntologySDK：仅 import OntSDK 可显式配置 RPC/REST 或注入 NodeClient，获得 native/neoVM/wasmVM/ONT/ONG V1/V2/OEP4 工厂、预执行/广播和出块等待代理。using(node) 返回新值，原 SDK 不变，getters 只返回当前 backend 的类型；不会隐式选择/回退另一个传输。
- WalletRepository 可选注入；网络配置副本共享同一个 actor，测试中 create/open 获得同一 Wallet session，不创建竞争存储 owner。编码限制与节点签名域传递到全部已实现服务，网络构造和服务工厂零请求；签名域错误在派发前拒绝。凭证、ONT ID/管理、Layer2 的后续真实服务组合明确列入审计，不用 placeholder 业务 API 计入完成。
- 两项 SDKTests 只 import OntSDK，验证 RPC/REST 选择、构造/预执行/已签及显式未验证广播、钱包共享、配置传播、跨域拒绝及旧 SDK 不变。Go nodeclient 的既有广播记录改为实际经过 NewOntologySdk/SetDefaultClient/SendTransaction 代理，151 条固定输出及 Swift 反验全部保持一致，没有重采样 Go 签名。
- 完整 `bash Tools/verify-http-clients.sh` 退出码 0，日志 `.tools/stage5-sdk-gate.log`：主包报告 121 项（120 项实际通过、普通宿主 Keychain 默认跳过 1 项），扩展 16 项实际通过；所有已有 Go HTTP/typed node/VM/native/OEP4 固定和实际输出检查、严格格式检查、两个当前 Xcode generic iOS Simulator 构建通过。自有代码无编译/并发警告，只有上游 BigInt 清单既有诊断。
- 本地 CI 复用路径 --after-stage4 通过，日志 `.tools/stage5-sdk-ci-path.log`。独立重新生成 AST 清单与 docs 逐字节比较通过；770 个声明身份、46 个原 Go 测试、既有阶段 4 的 23 项验收声明全部保留。新增 8 项映射，累计 412/770。
- 共享文件职责复核见 stage5-api-responsibilities.json：43 项 WS 声明归阶段 7，7 项 Layer2 声明归阶段 9；4 项已实现的 ONT/ONG 类型或原生网络声明归阶段 5。每项保留原归属及理由，不删除算法/接口；另显式保留六项后续 aggregate capability，避免 nominal SDK 类型映射掩盖未来服务缺口。
- 阶段 5 仍有 55 项公开 RPC/REST 常量和封包类型待完整表示/核对，不以现有业务路径通过代替公开协议声明验收；阶段 5 未验收，未进入阶段 6。新增 SDK-EXAMPLES.md，并更新 README 当前状态。
- 本轮未新增真实 Keychain、真机、iOS 16 runtime、真实节点/资产或远端 CI 证据。既有模拟器 Keychain 证据维持原边界；整个 SDK 与最终发布仍未完成。


## 阶段 5：公开 HTTP 协议声明闭合（2026-10-27，阶段未验收）

- 新增 RPCMethod/RESTRoute（各 24 case）、NodeProtocol 版本及发送 action，对应 51 个 Go 公开值。typed RPC/REST 调用复用原传输，完整测试全部路径、无参数 trailing slash、动态段转义和 base/query 覆盖规则，不实际调用治理或节点操作。
- 新增 RPCRequest/RPCResponse/RESTRequest/RESTResponse 并接入实际 HTTP 编解码。保持 Go 字段名、REST 大写请求/Type:0、零值与 nullable Params；Result 保留缺失和显式 null 的区别。encoded/jsonValue 留原 JSON 和未知字段，protocolJSONValue 生成 Go Marshal 已知投影。实际网络仍要求 object、匹配 RPC ID 和成功结果字段，远端错误/取消/上限/无重试语义保留。
- HTTPEnvelopeFields 使用 Go ASCII 字段的 Unicode SimpleFold（long s/Kelvin），修复原 HTTP 层仅 lowercased 时无法匹配这些合法别名的问题；重复已知别名拒绝。公共模型同步 throws、跨边界 Sendable，无不安全并发标注。
- Go httpprotocol 工具实际编解码四种公共结构体，导出 51 个值和 69 个记录，Go 接受 37/Swift 接受 33；四项差异均为重复别名拒绝。RPCRequest.Params 有一条默认 interface{} float64 精度差异，fixture 明确保留 defaultGoJSON，并另用 UseNumber 得到无损比较投影，未冒称默认 Go 能保留这些数字。Swift 实际结果全部交回 Go 检查值、投影和完整原始 JSON 回转。
- 最终完整 `bash Tools/verify-http-clients.sh` 退出码 0，日志 `.tools/stage5-protocol-gate.log`：主包报告 123 项（122 项实际通过、普通宿主 Keychain 默认跳过 1 项），扩展 16 项实际通过；既有 HTTP/typed client/VM/native/OEP4 及新协议的全部固定/实际输出 Go 核验、严格格式检查、两个当前 Xcode generic iOS Simulator 构建通过。自有代码无编译/并发警告，仅上游 BigInt 清单既有诊断。
- CI 新增 ONT_HTTP_PROTOCOL_RECORDS 与归档，--after-stage4 本地复用路径见 `.tools/stage5-protocol-ci-path.log`。独立 AST 重建/比较通过，全部 770 声明身份、46 个原 Go 测试和阶段 4 的 23 项已验收映射保留。新增 55 项映射，累计 467/770；阶段 5 的 188 项声明映射全部闭合。
- 阶段 5 仍未验收：下一步需统一完整阶段门禁/职责审计及当前模拟器运行边界核对，不以声明数闭合替代运行验收，未进入阶段 6。iOS 16 runtime、真机、真实节点/资产、远端 CI 和最终发布检查继续待完成。当前两个 generic 构建不冒充本轮 iOS HTTP 运行证据。


## 阶段 5：统一门禁与当前 iOS 实际运行验收（2026-10-27）

- 新增 `Tools/verify-stage5.sh`，一次完整运行阶段 0–4 后反验阶段 5 的全部 HTTP/typed node/VM/native/OEP4/protocol 输出；新增 `check-stage5.py` 核对 188 项本阶段声明、全量 770 身份/46 个 Go 测试、职责审计、六项未来聚合能力和实际宿主/fixture 证据。错误 UDID 负例被拒绝且不写通过报告；后续阶段增加实现不会被当成已验收覆盖回退。
- App 测试宿主复用阶段 5 十个源文件和一个存储 helper，实际运行新增 27 个网络/合约/SDK 测试，与原 20 个交易和 8 个 Keychain/钱包测试合计 55 项。独立 probe 和正式完整门禁都成功；xcresult 要求真实 iOS 27.1 UDID、零失败/跳过/expected failures/runtime warnings、全部测试名称和 Mach-O 隔离访问组。
- iOS 中实际通过 URLSession 回环成功、307 不跟随、503、超时、Content-Length/EOF-stream 上限和请求计数；Go fixture/本地后端合约测试同在 iOS 运行。只有测试宿主 Info.plist 启用 NSAllowsLocalNetworking，不启用任意 HTTP，不修改 SDK 或用户应用配置。每次回环服务独立临时端口，只停止自己的 PID；目标设备初始 Shutdown，完整结束后确认恢复 Shutdown。
- 正式 `bash Tools/verify-stage5.sh 04E8D21D-58EC-46F3-BA72-8E21F9369927` 退出码 0，日志 `.tools/stage5-acceptance.log`。包含阶段 0–4 全部基准、依赖、Go 双向结果、类型/算法/钱包/交易门禁、主包/扩展 generic iOS 构建，以及阶段 5 的全部新固定/实际输出反验、格式检查与实际宿主。主机完整报告 123 项（121 实际通过，默认 Keychain/loopback 各跳过 1），扩展 16 项实际通过；macOS loopback 后续独立补跑，iOS/Keychain 由真实宿主零跳过验证。
- 自有 Swift 编译/并发无警告。日志保留 BigInt watchOS 清单诊断，以及 Xcode AppIntents 工具在无该依赖的测试宿主跳过 metadata extraction 的提示，不宣称整个构建日志零警告。初次 probe 日志 `.tools/stage5-hosted-probe.log`。
- CI 更新为阶段 0–5 统一命令并归档宿主/回环/验收产物，避免重复 KDF；远端 CI 未运行。独立原 Go 场景索引引用 20 个混合文件入口，明确区分受控协议等价与原 private wallet/testnet 执行，后者未自动运行，也未将 46 个原测试批量伪标为完成。
- 历史本机验收快照 `validation/stage5-local-acceptance.json` 保存 Xcode 27.1/Swift 6.4、实际 xcresult、55 项结果、source SHA256 和未验证项；完整要求/证据/边界见 STAGE5-AUDIT.md。阶段 5 的 188/188 声明映射闭合，累计仍为 467/770；本机阶段 5 接受，允许进入阶段 6。
- 本轮不是真机、iOS 16 实际运行、Swift 6.1 配套环境、真实节点/资产/共识或最终发布验收。未来 ONT ID/管理、WebSocket、凭证和 Layer2 全部仍在原目标范围内，不以本阶段接受代替其实现。


## 阶段 6 当前工具链正式本机验收（2026-10-27）

- `bash Tools/verify-stage6.sh 04E8D21D-58EC-46F3-BA72-8E21F9369927` 完整门禁退出 0，日志 `.tools/stage6-acceptance.log`。包含所有阶段 0–5 检查、Go 全量双向验证、密码学/钱包回归及当前 iOS generic 主包/扩展包构建。
- 主包 146 项报告：实际 144 项通过，普通 SwiftPM 的 Keychain/未配置回环 2 项按环境跳过；扩展 17 项实际通过。真正宿主在 iPhone Duo / iOS 27.1 运行 78 项，包含新增 23 项阶段 6 测试，0 失败/跳过/预期失败/运行警告。宿主 xcresult `.tools/keychain-host.TLRehu/Result.xcresult`；模拟器从 Shutdown 启动并已恢复 Shutdown。
- 136/136 项阶段声明映射闭合，累计 603/770；全部 46 个原 Go 测试条目及原声明身份保留。尚未以原节点型 Go 测试替代可控协议对照，也没有运行真实资产操作。
- Auth/Governance 新增 84 组公开 Go 构造器向量，Go 反验 180 个新增 Swift 签名。标准 Base64 19 组与 ProtectedKey JSON 12 组匹配，DDO 与密钥交换改用同一个格式校验器；完整密码学/钱包回归通过，之前待办关闭。
- 原生地址/版本/opcode 用不可变值公开，六类真实服务聚合完整。Go SetAuthKey 方法名及 RemoveKeyByController 索引遗漏等修正均保留原始错误字节和正确协议前像。
- 设备 UDID 不匹配的验收检查实际拒绝，未写出验收文件。持久源码 SHA256/实际结果见 `validation/stage6-local-acceptance.json`，审计矩阵见 STAGE6-AUDIT.md。日志中的 BigInt watchOS manifest 和 Xcode AppIntents metadata 提示不是自有 Swift 编译/并发警告。
- CI 改为完整阶段 0–6 门禁并归档新增输出，远端未执行。Swift 6.1 配套环境、iOS 16 实际运行、真机、真实节点/共识/资产仍作为最终发布检查，阶段 7–9 保留全部原定范围。


## 阶段 7 请求与传输增量（2026-10-27，未验收）

- `ONT_WEBSOCKET_TEST_FILTER='.' bash Tools/verify-websocket-requests.sh` 退出 0；日志 `.tools/stage7-request-full-root.log`、`.tools/websocket-requests.0ziyjr/`。主包报告 163 项，161 项实际通过，普通 SwiftPM Keychain 与未配置 HTTP 回环的 2 项按环境跳过；新增 17 项 WebSocket 全部实际通过，包含 2 项真实 Foundation/Go 回环测试。
- Go 重新采集并检查 42 个协议/事件常量、19 组响应、10 个过滤状态、27 类请求；当前 Swift 增量检查其中 38 个协议值。Swift 新生成的 19 组响应分类、10 个过滤状态及 27 类请求记录再由 Go 反验。其余 4 个事件标签与完整事件分发等待后续实现。
- `xcodebuild -scheme OntSDK -destination 'generic/platform=iOS Simulator' -derivedDataPath .tools/DerivedData CODE_SIGNING_ALLOWED=NO build` 成功，日志 `.tools/stage7-ios-build.log`；自有 Swift 编译/并发无警告，严格 Swift format lint 通过。此构建不代表模拟器 App 运行；未在本增量重跑扩展包或阶段 0–6 完整门禁。
- 清单由原 Go AST 重建，770 项身份及 46 个测试条目保留；累计 653 项映射，其中阶段 7 为 50/83。记录在 `validation/stage7-request-increment.json`，不作为完整阶段验收。
- 心跳、自动重连、在线订阅、过滤器事务更新、恢复与有界异步事件流仍待实现；阶段 8/9 尚未开始。真实节点、真机、iOS 16 实际运行、Swift 6.1 配套环境和最终发布检查仍未完成。


## 阶段 7 订阅与事件增量（2026-10-27，未验收）

- `ONT_WEBSOCKET_TEST_FILTER='.' bash Tools/verify-websocket-requests.sh` 退出 0，日志 `.tools/stage7-subscriptions-full-root.log`、`.tools/websocket-requests.CzD4Ok/`。报告 181 项，实际 179 项通过，普通 SwiftPM Keychain 与未配置 HTTP 回环 2 项按环境跳过；35 项 WebSocket 全部实际通过，含 3 项 Foundation 真连接测试。
- 新增 25 组冻结 Go 推送向量，复用 `core.json` 的原始 Go 测试数据，运行 WSClient 使用的四类真实 utils 解析器；Swift 解码后的字段摘要及无损 JSON 由 Go 反验。42 个协议/上层事件常量、既有 19 组响应、10 个过滤状态、27 类请求对照及反验继续通过。
- 并发订阅更新、失败回滚/顺序、排队及提交中取消、容量上限、模糊超时后断线、单快照恢复及恢复中关闭通过；真实服务确认重连后仅收到一次完整订阅快照，并支持五种推送。多观察者过滤、取消、单流溢出、生命周期和对象释放通过。
- iOS Simulator generic 构建成功，日志 `.tools/stage7-events-ios-build.log`；严格 Swift format lint 通过，自有 Swift 编译/并发无警告。本增量没有运行模拟器 App、真机、扩展包或阶段 0–6 全量 Go 互通门禁。
- 阶段 7 映射为 64/83，累计 667/770，46 个 Go 原测试条目保留；证据与 SHA256 见 `validation/stage7-subscription-increment.json`。心跳、自动重连调度、剩余公共类型/回调映射与完整阶段 7 验收仍待完成。阶段 8/9 和最终发布环境要求保持不变。


## 阶段 7 心跳与自动重连增量（2026-10-27，未验收）

- `ONT_WEBSOCKET_TEST_FILTER='.' bash Tools/verify-websocket-requests.sh` 退出 0；最终日志 `.tools/stage7-maintenance-full-root.log`、`.tools/websocket-requests.vxRxYV/`。主包报告 204 项，实际 202 项通过，普通 SwiftPM Keychain 和未配置 HTTP 回环 2 项按环境跳过。58 项 WebSocket 全部实际通过，其中 5 项 Foundation 真连接测试。
- 默认维护、心跳收发/流量重置、接收空闲超时、探针超时后重试、动态 setter、指数退避与上限、次数耗尽、自动恢复、恢复失败退避、策略停止/恢复、取消连接意图、关闭中断握手及对象释放均通过。无效时钟和 Duration 上界拒绝，避免维护忙循环；自动重连不重发中断交易。
- 新增 Go 实际 `SetHeartbeatInterval(1)` 定时器触发的心跳采样，冻结请求为 28 类；没有重新生成签名。Go 反验 Swift 的 19 组响应、10 组过滤状态、28 类请求和 25 组推送分类/字段结果继续通过；42 个 Go 协议与事件常量保持一致。
- iOS Simulator generic 构建成功，日志 `.tools/stage7-maintenance-ios-build.log`；严格 Swift format lint 通过，自有 Swift 编译/并发无警告。该构建不是 App 运行，尚未重跑阶段 0–6 完整 Go 门禁、iOS 宿主或扩展包验证。
- 新增 4 项心跳 getter/setter 映射，阶段 7 为 68/83，累计 671/770，46 个原 Go 测试条目保留。持久证据见 `validation/stage7-maintenance-increment.json`；剩余公共类型/回调映射、完整阶段 7 验收、阶段 8/9 和最终发布环境要求均保留。


## 阶段 7 当前工具链完整本机验收（2026-10-27）

- `bash Tools/verify-stage7.sh 04E8D21D-58EC-46F3-BA72-8E21F9369927` 退出 0，最终日志 `.tools/stage7-acceptance.log`、`.tools/stage7-gate.SejXIC/`。包含完整阶段 0–6 的 Go 双向互通、全部密码学/钱包/交易/合约回归、主包/扩展及 iOS 构建。
- WebSocket 主机 62 项实际通过，包含 7 项真实 Foundation 网络测试；Go 反验 19 组响应、10 组过滤状态、28 类请求及 25 组推送结果。旧签名 fixtures 未重生成。
- iPhone Duo / iOS 27.1 App 宿主实际 140 项通过（原有 78 + 本阶段 62），零失败/跳过/预期失败/运行警告。xcresult `.tools/keychain-host.eOqply/Result.xcresult`、实际 entitlements 与仅本机 ATS 再次核对通过；目标模拟器恢复 Shutdown，测试 peer 均退出。
- 阶段 7 声明 83/83 闭合，累计 686/770，原 46 个 Go 测试记录保留。开始/结束源码快照一致，错误 UDID 的检查实际拒绝且未写出通过文件。持久记录 `validation/stage7-local-acceptance.json`，逐项审计见 STAGE7-AUDIT.md。
- 第一轮因宿主生成器错误地要求至少 9 个阶段测试文件（实际必要文件为 8 个）在运行 App 前停止，未生成通过记录。修复为明确清单后完整重跑，未减少 62/140 项要求。
- 自有 Swift 编译/并发无警告。第三方 BigInt manifest 和 Xcode AppIntents metadata 提示保留为独立边界；CI 已切换至阶段 0–7 完整门禁，远端尚未运行。
- 允许进入阶段 8。Swift 6.1 配套环境、iOS 16 实际运行、真机、真实节点/资产/共识与最终发布检查继续待完成；凭证和 Layer2 保留全部原定范围，整体迁移尚未完成。

## 阶段 8 JSON/JWT 编码增量（2026-10-27）

- `bash Tools/verify-credential-codecs.sh` 退出 0；`.tools/stage8-codec-gate.log` 和 `.tools/credential-codecs.PGDWAq/` 保存本轮结果。8 项 Swift 编码测试实际通过，Go 反向验证 105 组新鲜 Swift JSON 模型/前像、67 组 JWT 模型及 21 个 compact token；Go 重新生成的固定结果与提交的 fixtures 一致。
- 主包完整回归 `.tools/stage8-codec-full-tests.log` 退出 0：报告 216 项，其中实际通过 207、条件跳过 9（1 项 Keychain、1 项 HTTP loopback、7 项 WebSocket Foundation loopback，因本次未启用各自测试宿主/peer）。不能将这些跳过算作本轮网络或 Keychain 通过；阶段 7 的历史完整门禁仍单独保留。
- `xcodebuild -scheme OntSDK -destination 'generic/platform=iOS Simulator' -derivedDataPath .tools/DerivedData CODE_SIGNING_ALLOWED=NO build` 退出 0；`.tools/stage8-codec-ios-build.log` 为 BUILD SUCCEEDED。新增模块在当前 Xcode 27.1 / Swift 6.4 下构建成功，自有代码无编译/并发警告；主机日志仅保留第三方 BigInt manifest 旧 watchOS 声明警告。
- 编码器复现 Go 已知字段顺序、omitempty、HTML/Unicode 转义、带填充标准 Base64 和 JSON/JWT 签名前像。修复 nil proof panic、输入 mutation 和动态数字 float64 精度损失，保留各自 Go 结果与差异证据。原始注释样例仅作为固定编码数据，不声明其已完成验签或当前身份可信。
- 新增 30 项阶段 8 声明映射，累计 716/770，原 46 个 Go 测试条目未变。持久证据 `validation/stage8-codecs.json`，范围、原始/派生/新增数据及接口说明见 STAGE8.md。
- 阶段 8 未验收：签发、验签、JSON/JWT 转换、时间/身份及状态生命周期仍待实现；本轮未运行凭证模拟器宿主、Swift 6.1 配套环境、iOS 16、真机、真实节点或远端 CI。阶段 9 与最终发布要求保持完整。

## 阶段 8 时间校验增量（2026-10-27）

- 编码增量已独立提交为 `96e7adb`；上节和 `validation/stage8-codecs.json` 是该提交的历史证据，不将其 207 项主包测试冒充后续源码的再次全量回归。
- `bash Tools/verify-credential-time.sh` 退出 0：2 项新增测试实际通过；101 组实际 Go 日期解析/Unix 秒结果、771 组固定时钟比较策略与新鲜 Swift 结果一致。固定时钟策略明确移写原四个方法的比较条件，未伪称冻结原 SDK 的 time.Now；另直接调用原 SDK 方法检查 5 个 JSON、4 个 JWT 稳定过去/未来/零值场景。
- 时间边界覆盖年 0、闰年、1582 年前后、负 Unix 时间、小数秒、单小时、非法日期、零字段、到期/生效秒及 Int64 极值；不依赖 Double、locale、MainActor 或共享可变时钟。时间校验成功不表示凭证可信。
- 编码增量门禁在新增时间方法后再次退出 0，8 项测试及 Go 105/67/21 反验再次通过；当前 Xcode 的 OntSDK iOS Simulator 目标重新构建成功，自有代码无编译/并发警告。日志 `.tools/stage8-time-gate.log`、`.tools/stage8-codec-after-time.log`、`.tools/stage8-time-ios-build.log`；持久证据 `validation/stage8-time.json`。
- 新增四项时间接口映射，阶段 8 为 34/63，累计 720/770；原 46 个 Go 测试条目保留。CI 配置追加 codec/time 两项增量及证据上传，YAML 语法检查通过；尚无远端执行结果。
- 阶段 8 尚未验收。转换、签发/验签、可信身份/密钥解析及状态生命周期继续待实现；阶段 0–8 完整门禁、凭证模拟器执行、最低工具链/运行时、真机、真实节点及阶段 9/最终发布要求均未被本增量替代。

## 阶段 8 JSON/JWT 转换增量（2026-10-27）

- 时间增量独立提交为 `bcf1fd4`；上节证据保留为该版本的历史记录。当前新增四类转换，`bash Tools/verify-credential-conversion.sh` 退出 0，4 项专项测试实际通过；Go 逐字节检查 95 组新鲜 Swift 转换与 83 组 UTC 格式化，并实际解析/重新编码 Swift 输出。
- 95 组包含 4 个上游注释静态样例，其余明确为新增边界；七类算法使用固定非真实 JWS 数据，不生成新签名、不调用节点。原 Go 输出、接受状态、7 组 panic、41 组输入修改与修正参考分别冻结；30 组有意差异和具体规则见 STAGE8.md，不宣称它们与错误的 Go 分支相同。
- 修复对象/nil 身份处理和 sub 丢失，不修改原 proof，保留动态数字及 proof 扩展（包括原 Go float64 解码会报错的 1e+1000）；非法算法/无法表示为四位 UTC 年份的值抛错。空 JSON 到期日可转为 exp=0；JWT exp=0 的回程仍保留 Go 的 1970 年输出。转换不重新签名，也不保证旧 JWS 在转换后仍有效。
- 编码 8 项与时间 2 项增量门禁再次退出 0，Go 105 组 JSON 前像、67 组 JWT 模型、21 token、101 日期解析及 771 固定时钟边界回归通过。主包全量报告 222 项：实际通过 213、条件跳过 9（同前宿主/loopback 环境未开启）；日志 `.tools/stage8-conversion-full-tests.log`。不能把跳过算作网络或 Keychain 通过。
- 当前 Xcode 的 OntSDK generic iOS Simulator 目标再次 BUILD SUCCEEDED，日志 `.tools/stage8-conversion-ios-build.log`；自有 Swift 无编译/并发警告，仅主机日志有第三方 BigInt manifest 旧 watchOS 提示。新增转换 CI 步骤及证据上传，YAML 语法检查通过，未运行远端 CI。
- 阶段 8 映射 38/63，累计 724/770，原 46 个 Go 测试条目保留；证据 `validation/stage8-conversion.json`，增量日志 `.tools/stage8-conversion-gate.log`，新鲜结果 `.tools/credential-conversion.cUqgjt/`。尚未运行阶段 0–8 完整门禁或凭证 iOS 宿主测试。
- 阶段 8 未验收：请求签名、VC/VP 签发与验签、可信身份/ONT ID 密钥、状态查询/提交/撤销/删除及 SDK 合约配置仍待完成；最低工具链/运行时、真机、真实节点、阶段 9 和最终发布验证保持待办。

## 阶段 8 ONT ID 密钥解析与白名单增量（2026-10-27）

- 转换增量独立提交为 `a583770`；当前新增可注入 Sendable resolver、不可变 CredentialKeyDirectory、类型化公钥/实际索引及 JSON/JWT issuer 白名单。默认解析器复用既有 ONT ID 预执行，不广播、不缓存结果；查询不是 state-root 认证。
- `bash Tools/verify-credential-keys.sh` 退出 0，主包 4 项、OpenSSL 扩展 1 项专项测试实际通过。Go 三项公开密钥查询接口实际运行于本地 HTTP 测试服务；Swift 的 46 组 native、7 组 extra 结果和全部 159 次查询的 nonce=77 规范化 unsigned bytes 再交给 Go 检查。9 组白名单同时调用原 Go 方法并记录对象/空 ID 的修正。
- 原 Go 将 signer 完整公钥与节点 raw hex 比较，并把部分 raw 公钥错误地当 P256 解码；Swift 依据 type 使用成熟后端解析七类标准公钥并验证完整头。采用 #keys-N 的实际正 UInt32，修复撤销过滤后数组位置错误。按公钥查找不解码无关坏点，按 ID 选中非法点仍拒绝；SM2 非默认曲线需要完整头，不猜测 raw 中已丢失的信息。
- 所有公开向量复用冻结 cryptography.json，不生成私钥或新签名；Go 原始成功/错误/索引/错误曲线结果与修正参考分别保留。白名单按 UTF-8 字节比较，拒绝空身份，支持对象 id；它不代替签名、日期或状态校验。详见 STAGE8.md。
- 最终源码主包完整回归报告 226 项：实际通过 217、条件跳过 9（1 项 Keychain、1 项 HTTP loopback、7 项 WebSocket Foundation loopback，本轮未启动相应宿主/peer）；扩展 18 项实际通过、零跳过。当前 Xcode 的 OntSDK generic iOS Simulator 目标 BUILD SUCCEEDED；自有代码无编译/并发警告，主机日志仅有第三方 BigInt manifest 旧 watchOS 提示。
- 日志 `.tools/stage8-keys-gate.log`、`.tools/stage8-keys-full-root.log`、`.tools/stage8-keys-full-extra.log`、`.tools/stage8-keys-ios-build.log`；新鲜结果 `.tools/credential-keys.dCTvaA/`，持久证据 `validation/stage8-keys.json`。本轮 Swift 查询使用可控 NodeQueryClient；没有将 Go 的实际本地 HTTP 运行冒充 Swift Foundation 端到端测试。
- 新增六项声明映射，阶段 8 为 44/63，累计 730/770，原 46 个 Go 测试条目保留；CI 加入密钥增量及证据上传，YAML 语法检查通过，远端未运行。扩展包只在 test target 增加 OntContracts/OntCredentials 依赖，生产依赖方向不变。
- 阶段 8 尚未验收：请求签名、VC/VP 签发与验签、状态查询/提交/撤销/删除、SDK 合约配置和完整阶段门禁仍待完成。凭证 iOS 宿主执行、Swift 6.1 配套环境、iOS 16、真机、真实节点及阶段 9/最终发布要求均保留。

## 阶段 8 请求/VC/VP 消息签发与签名验证增量（2026-10-27）

- 密钥增量提交为 `fe8c8d1`；当前新增 CredentialService、五种消息创建器和四项签名验证。TransactionSigner 无须导出私钥；时钟/UUID 生成器可注入。创建仅签消息，不广播；默认密钥查询仅 ONT ID 预执行。目录选中的公钥保留配置的 provider，补齐 opaque signer 暴露普通 P256 公钥但需要额外摘要验证的情况。
- `bash Tools/verify-credential-signing.sh` 退出 0：主包 6 项、扩展 2 项专项测试通过。固定文件含 286 份真实 Go 导出数据，覆盖七类标准 key 的 56 组已有签名方案与五种创建器；导出是显式一次操作，正常门禁不重新生成 Go 签名。subject 复用上游 RelationshipCredential，使用公开的固定测试私钥/公钥，不读取用户密钥或资产。
- Swift 对 286 份固定数据验证策略，并重放 Go 原始时间/UUID/字段产生 280 份新签名：Go 实际验证 165 native + 115 extra，新签前像逐字节一致（JWT subject ID/默认 VP 类型修正明确记录）。非多 proof VP 还调用原 SDK 验证；56 个多 proof VP 使用 Go 创建器的 singleton helper/crypto 核对，不谎称原坏 helper 接受。
- 固定负向数据证明 Go 忽略请求 verificationMethod、proof type、JWT alg/typ 时可接受已重签的不匹配标签，Swift 拒绝；多 proof VP 则修复 Go 原 helper 的错误拒绝。另覆盖已过期 JWT 的纯签名仍有效、创建时拒绝过期日期、输入篡改、未知字段不认证、错误 signer/scheme、取消、资源、结构化身份及嵌套 token 外层/内层验证边界。签名结果不代替日期、白名单、状态和共识。
- 修改目录 provider 传递后，53 组密钥/白名单增量及全部 159 次查询 bytes 再次通过 Go 反验。主包完整回归报告 232 项：实际通过 223、条件跳过 9（Keychain/HTTP/WebSocket 宿主或 peer 本轮未开启）；OpenSSL 扩展 20 项实际通过、零跳过。当前 Xcode OntSDK generic iOS Simulator 构建成功，自有代码无编译/并发警告，只有既有第三方 BigInt manifest 提示。
- 日志 `.tools/stage8-signing-gate.log`、`.tools/stage8-keys-after-signing.log`、`.tools/stage8-signing-full-root.log`、`.tools/stage8-signing-full-extra.log`、`.tools/stage8-signing-ios-build.log`；持久证据 `validation/stage8-signing.json`。Go 使用本地 HTTP peer，Swift 使用受控 resolver/NodeQueryClient；本轮没有真实链、Swift Foundation 节点端到端或凭证 iOS 宿主运行证明。
- 新增十项声明映射，阶段 8 为 54/63，累计 740/770，46 个原 Go 测试条目保留。CI 增加签名门禁及证据上传，YAML 语法检查通过，远端尚未运行。状态生命周期、SDK 配置、完整阶段门禁、最低工具链/系统、真机、真实节点和阶段 9/发布验证均待完成。

## 阶段 8 生命周期增量（2026-10-27）

已补齐状态查询、提交、撤销、删除和不可变 SDK 合约配置，63/63 项凭证声明有映射，累计 749/770。详细 API、Go 原行为与修正见 STAGE8.md 的“状态、提交、撤销与删除”。固定 48 组草稿、24 笔生命周期交易和 34 组状态决策由 Go 实际 API 本地服务导出；新鲜 Swift 交易经 Go 授权反验，另有 P224/SM2 各一笔代付交易。

生命周期与既有签名门禁均通过，日志分别为 `.tools/stage8-records-gate.log`（新鲜目录 `.tools/credential-records.XbNqlZ`）、`.tools/stage8-signing-after-records.log`。主包回归 236 项，实际通过 227、条件跳过 9；扩展 21 项实际通过、无跳过。当前 Xcode generic iOS Simulator 构建成功。精确状态比较、固定合约、实际 key 索引和 signer 快照差异均有测试。完整阶段 0–8 门禁、凭证宿主执行、Swift 6.1 配套环境、实际 iOS 16、真机、真实节点和远程 CI 仍未证明；不以接口映射闭合代替阶段验收。

## 阶段 8 完整本机验收（2026-10-27）

完整 `Tools/verify-stage8.sh` 退出 0，日志 `.tools/stage8-acceptance.log`，运行目录 `.tools/stage8-gate.ghJUHt`。阶段 0–7 全量 Go 双向回归、主包/扩展及 iOS 构建、78/140 项历史宿主测试通过；随后六个凭证门禁和最终 168 项宿主测试（含 28 项凭证）通过。实际 xcresult `.tools/keychain-host.UbFlSu/Result.xcresult` 二次读取确认零失败、跳过、预期失败、运行时警告；源码/工具/映射前后哈希一致。63 项声明和 62 个公开模型字段审计闭合，累计 749/770。

详细要求与证据见 STAGE8-AUDIT.md，持久记录为 `validation/stage8-local-acceptance.json`。允许进入阶段 9；Swift 6.1 配套环境、实际 iOS 16、真机、真实节点/凭证合约部署/资产/共识及远程 CI 仍待完成，不声称整体迁移已验收。

## 阶段 9 IAVL 证明增量（2026-10-27）

335 组固定 Go/IAVL v0.14.0 向量与新鲜 Swift 输出完成双向核对；3 项专项测试实际通过、无跳过。Go 有效 142，Swift 有效 140，差异仅为明确拒绝尾随字节和 Go 忽略的冗余 sibling。编码累计分配、截断、超长 count、非规范 VarBytes、错误根/值、单次信任状态及极值 Amino 编码均有测试。正式门禁 `.tools/stage9-proof-gate.log`，目录 `.tools/layer2-proof.Ddar0T`；当前 Xcode `ont-layer2` generic iOS Simulator 构建成功。四项证明接口映射闭合，累计 753/770。

详细实现和边界见 STAGE9.md；尚未完成本阶段区块/查询/SDK、完整 0–9 审计与最终发布环境验证。阶段 8 检查器允许累计映射增长，但历史验收记录保持原样，不声称修改后已重跑整个阶段 0–8。

## 阶段 9 区块、存储与 SDK 增量（2026-10-27）

Layer2 新增 17 项接口映射，21/21 本阶段声明和 18 个区块头/块/响应字段均有审计，累计 770/770。6 项数据/网络/SDK 测试和 3 项原 IAVL 测试通过；Go 核对 186 头、183 块、21 key、12 响应及 9 类 RPC/REST/WS 请求的共 411 组新鲜输出，335 组证明门禁另回归通过。支持有效 EIP155、显式 chain ID 检查、超过 1 MiB 的 hex 区块、取消、固定 Layer2 签名域、独立钱包所有者及仅一次显式广播。根信任仍由调用方提供。

主包完整回归报告 236 项，实际 227/跳过 9；OpenSSL 扩展 21 项实际通过无跳过。当前 Xcode Layer2 iOS Simulator 目标构建成功，自有 Swift 无编译/并发警告。Swift 请求重放使用注入 peer，Go 使用本地实际 HTTP/WS；新增 Swift 真回环和宿主执行仍待完成。完整阶段 0–9、最终 API/原 Go 测试场景及发布环境验收继续保留。实现与来源/差异见 STAGE9.md。

## 阶段 0–9 完整技术门禁（2026-10-27）

修正遗漏的原始 `TestOntologySdk_VerifyLayer2StoreProof` 后，以新快照运行 `verify-stage9.sh` 退出 0：339 组证明（143 Go 有效/141 Swift 有效）、411 组模型/请求、12 项 Layer2 实际测试、native 与 hosted 各 9 次真实回环请求、完整阶段 0–8 回归与最终 180 项宿主测试通过。原 Go 四个 hex 由 AST 原样提取，不执行读取 wallet.dat 的原测试包初始化。首次完整轮次主动停止而未验收，记录保留于 `.tools/stage9-gate.jTkLxV/stopped-for-provenance.json`。

有效轮次日志 `.tools/stage9-acceptance.log`，目录 `.tools/stage9-gate.ImuVIF`，实际 xcresult `.tools/keychain-host.oF913W/Result.xcresult`，持久记录 `validation/stage9-local-acceptance.json`。开始/结束源码摘要相同、Go 基准干净；180 项无失败、跳过、预期失败或运行时警告。当前 Xcode iOS 模拟器目标构建通过，自有 Swift 无编译/并发警告；模拟器恢复 Shutdown，peer 均退出。

最终一致性/原 Go 场景审计、可编译完整示例、分发、Swift 6.1 配套环境、实际 iOS 16、真机与其他发布验证仍未完成。环境只读检查仅发现 iOS 27.0/27.1 运行时和一台已连接的 iOS 18.6.2 开发者模式真机，不当作运行通过。远端 CI 尚无 Git remote 可执行，整体目标不标记完成。


## 最终审计准备与可编译示例（2026-10-27）

三个现有 Package 内各加入一个非发布示例 target，当前 Xcode 的 macOS 与 arm64-apple-ios16.0-simulator 共六次实际构建通过，格式及自有代码无警告。门禁 `.tools/final-examples-gate.log`，具体构建目录与源摘要在 `.tools/examples-verified.json`。没有执行示例网络、钱包或广播操作；不据此声称 iOS 16 运行/Swift 6.1/真机通过。

Go AST 审计列出 46 个原测试及 255 个公开/嵌入字段，docs/go-test-scenarios.json 对 46 项分别记录固定/派生数据、Swift 对应测试和未执行的链上、原钱包、随机循环边界。`verify-source-audit.sh` 校验这三份身份/源哈希/引用以及 770 项 API 均有真实 Swift 测试引用。此为追溯检查，不将字段清单当作 255 项语义已审核，也不声称原 Go 测试包执行。

补齐原 TrabsferFrom 的六个脚本后，87 个 payload/交易和 17 个事件 fixture 通过 3 项实际测试；80 个 payload 与 7 个事件新鲜 Swift 有效输出另由 Go 逐项反验。Go 两个 unexpected EOF 与 Swift 拒绝一致。冻结数据验证和 Swift 反验分别运行，工具已拒绝同时选择多种模式，拒绝反例记录 `.tools/final-native-payload-mode-rejection.log`。

当前新增 targets、共享数据和审计工具会改变源码快照；86d860e 的完整 0–9 通过记录仍只对应其原提交，不能算本次新源码已完整重跑。待 255 项字段/最终要求审计完成后，以最终源码重跑全量门禁。真机、实际 iOS 16、Swift 6.1 与其他发布环境保持未完成。
