# 阶段 2 Crypto API 状态

状态：阶段 2 当前 Xcode 本机验收通过。账户、加密账户交换模型及 native / OpenSSL 原语已实现；钱包和交易 API 尚未完成。

## 已实现与互通证据

`PrivateKey` / `PublicKey` 保存明确的 KeyDescriptor；SignatureScheme 与 Go 0–11 编号相同，goName 使用原名称。密钥导入通过成熟后端校验实际曲线点、scalar 与公私钥一致性。编码、原语计算同步 throws；TransactionSigner 为 async throws，允许硬件或远程 signer 实现且不要求私钥 getter。

CryptoContext 为 Sendable 不可变 provider 列表。内置 provider 优先处理可支持的 ECDSA/Ed25519 操作；其他方案由显式注入的扩展处理，不使用全局注册或不安全并发标注。默认 P256 运算使用 CryptoKit。

固定数据位于 `Tests/OntMigrationTests/Fixtures/cryptography.json`：10 个密钥记录，82 个 Go 签名样本，12 个方案名称和 4 个 Go 拒绝签名场景。固定 scalar/seed 是公开测试数据。只有显式运行 Go 导出器才更新随机签名样本；正常验证只核对规格和验证已有样本。

```sh
bash Tools/verify-crypto-native.sh
```

目前 45 组 native 和 37 组生产扩展签名双向验证通过。Go 验证工具要求完整分组、无重复、所有元数据与冻结规格一致，并实际验证 Swift 输出。它同时比较确定性密钥编码及签名规格，不能用修改分组/删除场景制造通过。

## OpenSSL 扩展

```swift
import OntCrypto
import OntCryptoExtra

let context = CryptoContext(additionalProviders: [OpenSSLProvider()])
let key = try PrivateKey.generate(descriptor: .sm2, context: context)
let signature = try key.sign(.message(Data("message".utf8)))
```

`OpenSSLProvider` 使用锁定的正式 OpenSSL 3.6.5000 XCFramework。P224/SM2 曲线点、密钥生成、RIPEMD160 和 SM3 均调用 OpenSSL。ECDSA 接受已计算的摘要，SM2 接受原消息，并由 EVP 计算身份绑定摘要；不会重复计算 ECDSA 摘要。空 SM2 ID 使用 Go 相同的默认 ID，序列化仍保留空 ID。自定义 ID 不允许 NUL，最长 8191 字节。

OpenSSL 3 的 EC key manager 明确拒绝导入 SM2 命名曲线，而 Go 支持在 SM2 曲线上使用普通 ECDSA。仅这一组合调用 OpenSSL 保留的 `EC_KEY` / `ECDSA_do_sign` / `ECDSA_do_verify` 兼容 API；该 helper 局部关闭弃用诊断并有固定 Go 矩阵保护。其余签名走 EVP，不更改曲线参数，也不实现自己的椭圆曲线或 ECDSA。这一兼容路径需要在升级 OpenSSL 时持续回归；不能改为 SM2 签名来替代其协议行为。依据：[OpenSSL 3.6 EC key manager](https://github.com/openssl/openssl/blob/openssl-3.6.0/providers/implementations/keymgmt/ec_kmgmt.c) 的 `common_check_sm2` / `common_import`。

```sh
bash Tools/verify-crypto-extra.sh
```

该门禁比较两个包的共享 fixture、验证全部 Go 样本、测试正式 Swift provider，再由 Go 验证完整 37 组扩展签名。额外覆盖密钥生成、非法 scalar/曲线点、ID 篡改、摘要固定向量以及 32 个并发签名任务。每次操作使用独立 C handle；未运行 Thread Sanitizer。

## secp256k1 桥接

继续使用 `21-DOT-DEV/swift-secp256k1` 0.23.2，新增依赖其同版本公开 product `libsecp256k1`，没有引入另一种曲线库。

该版本 Swift recovery 初始化器在底层恢复失败时调用 fatalError（Shared/Keys/PublicKeyImplementation.swift）。生产代码需要处理不可信签名，因此 CSecpBridge 调用同一库的 C API，检查每一步返回码，将无效恢复转为 false。没有实现自己的曲线、ECDSA 或 RFC6979。

私钥操作为每次调用创建/销毁 context，并用 Security 的系统随机源进行 blinding randomization；公钥解析/验签使用库提供的只读 static context。没有跨任务共享可变 C handle。Swift 对所有跨界数据和缓冲区长度进行检查，C 层也检查可变长参数与返回值。并发测试覆盖同一 Sendable 私钥值的并行调用；这不等于已运行 Thread Sanitizer 或真机测试。

PrivateKey 的描述、调试描述及 Mirror 均不包含 scalar；PublicKey 的 Mirror 不暴露 context/provider。导出必须显式调用 exportRawRepresentation / exportSerialized。不承诺 Swift 内存副本物理清零，也没有默认持久化或访问 Keychain。

## 剩余范围

- 最低 Swift 6.1 配套环境、iOS 16 运行及真机验证仍是发布条件。

当前仅按用户要求使用当前 Xcode 工具链验证；不提前开始阶段 3。

## WIF

`PrivateKey(wif:)` 导入 Ontology 的 ECDSA P256 WIF；`exportWIF()` 显式导出。它使用 `0x80 || scalar32 || 0x01` 的 Base58Check 编码；字符串本身没有曲线标识。secp256k1、Ethereum、Ed25519 和其他 descriptor 均不能调用此导出接口。钱包的密码加密和持久化入口仍留在阶段 3。

`wif.json` 直接复用 ontology-crypto v1.2.2 `keypair/wif_test.go` 的原始标量和字符串，同时加入固定 scalar 1 / P256 阶减 1，由锁定 Go 导出。每条记录保留数据来源；`Tools/verify-wif.sh` 验证全部字段与完整集合，并让 Go 的 `WIF2Key`、`GetP256KeyPairFromWIF` 验证互通。正常验证不更新 fixture。

Swift 拒绝截断、无效字符、空白、超长输入、错误校验和、错误版本字节/压缩标记，以及零或越界 scalar。非法 scalar 统一报告 `invalidPrivateKey`，格式问题报告 `invalidWIF`。这修复了 Go 中遗漏的头部校验与短输入可能 panic 的问题，差异记录见 `COMPATIBILITY.md`。测试和工具仅含公开测试私钥。

## 地址与公钥排序

`PublicKey.address()` 计算单钥地址。普通密钥使用 `VerificationScript(publicKey:)` 的 `PUSH key; CHECKSIG`，再计算 SHA256 / RIPEMD160。Ethereum descriptor 直接使用未压缩点的 X/Y 的 Keccak 末 20 字节，Go Address 的 wire 字节不反转；显示 hex 仍遵循统一 Address 规则。`Address(contractCodeHex:maximumBytes:)` 与 `Address(vmCode:)` 提供合约代码地址，hex 输入严格且大小上限可配置。

`VerificationScript(publicKeys:threshold:)`、`Address(publicKeys:threshold:)` 支持 Go 的 `1 <= m <= n`、`2 <= n <= 16`。排序先比较算法编号、EC 曲线编号，再按 X 和完整 Y 的数值顺序比较；不能直接比较压缩编码或奇偶前缀。`PublicKey.uncompressedRepresentation()` 通过各成熟后端导出坐标。自定义 provider 可以实现该方法，默认抛出 unsupportedOperation，不影响仅签名的 provider。输入数组不被修改。与 Go 一样，重复公钥会保留并参与脚本；调用者应按实际权限模型选择密钥。

`Address(bookkeepers:)` 对单个密钥采用单钥地址，对多个密钥采用 `n - (n - 1) / 3` 门限。空集合和超限集合抛错。

默认 HASH160 使用固定 Bitcoin Core RIPEMD160 子集，详情见 `DEPENDENCIES.md`。默认 context 也能计算 RIPEMD160 摘要并在 native 曲线上执行相应 ECDSA；已有 45/37 签名分组保持原冻结规格，37 组中包含的 RIPEMD160 native 曲线现在无需扩展也可计算。

`Tools/verify-addresses.sh` 比较两个包的共享 fixture 与测试适配器，再由 Go 核对 Swift 导出的全部 16 个公钥/地址、6 个多签场景、12 个 RIPEMD160 输入和 4 个合约代码地址。另直接复用 `keypair/publist_test.go` 的原始 `TestSort` 七个公钥与期待顺序。场景包含反向点相同 X、混合算法/曲线、16 钥边界、重复密钥、输入排列变化与 Ethereum 特殊地址，不接触节点或资产。

## 助记词与 P256 HD

`Mnemonic` 提供 English BIP39 熵/词组互转、校验、系统随机生成和显式种子导出。支持 128/160/192/224/256 位熵，默认 128 位与 Go SDK 相同。词组输入要求小写英语单词、单空格分隔、12/15/18/21/24 词并通过校验和；不静默修改词组。词表从锁定的 Go 依赖提取，保留 MIT 许可证和校验值，并在载入时验证 SHA256。状态为不可变 Sendable 值，描述和 Mirror 不暴露词组/熵。

```swift
let mnemonic = try Mnemonic.generate()
let key = try HDPrivateKey.ontology(mnemonic: mnemonic, index: 0)
let privateKey = try key.exportPrivateKey()
let address = try privateKey.publicKey.address()
```

`HDPrivateKey` 使用 CryptoKit HMAC-SHA512、CryptoSwift PBKDF2、BigInt 的 scalar 相加/模运算和 CryptoKit P256 公钥原语。主密钥 HMAC 标签是 `Nist256p1 seed`。`HDPath.ontology(index:)` 为 `m/44'/1024'/0'/0/index`，SDK 兼容入口固定空 passphrase；UInt32 index 的高位与 Go 一样可以指定 hardened 地址。`.bip44(coin:account:chain:address:)` 接收含 hardened 位的原始 Go 索引。`derived(at:)` 相对于当前父节点应用这些索引，与 Go 的 master-key 方法一致。

Go fork 对 IL 先与父 scalar 相加取模，再校验结果；IL >= N 不触发 BIP32 标准的跳过/重试，零结果仍抛错。Swift 保留此规则。深度最多 255，溢出会抛错，修复 Go 深度字节回绕问题。扩展私钥可导入/导出；公钥、chain code、父指纹、深度、child index 与公有 xpub 序列化可用。xprv/xpub 使用 Go 的版本前缀，但节点属于 P256，调用方不能只凭前缀推断曲线。公开 HD 父节点的子派生通过下述可选后端提供。

Go SDK `GetPrivateKeyFromMnemonicCodesStrBip44` 对任何非空原字符串调用未经校验的 `NewSeed`。`HDPrivateKey.ontology(goMnemonic:index:)` 显式保留这个恢复入口：不自动去空白，不检查 BIP39 校验和，空 passphrase。标准使用应传入已验证的 `Mnemonic`。Go 的 passphrase PBKDF2 使用原始 UTF-8，不做 NFKD，Swift 种子导出也保留此行为，组合/分解 Unicode 的差异已有固定向量。

`HDPrivateKey` 描述/Mirror 隐藏 scalar 和 chain code。私钥、xprv、chain code 和种子均通过显式 export 返回；这些值只在内存中使用，不自动写文件或加入钱包。不承诺 Swift 内存副本绝对清零，也不宣称 BigInt 的 HD scalar 运算恒定时间。当前同步原语供构造使用；阶段 3 的钱包和签名服务仍须通过受控工作队列处理高开销派生。

`Tools/verify-hd.sh` 检查完整 12 组 phrase/entropy/seed 和 108 个 HD 节点，包括原始 Go `TestGenerateMemory` 的四个私钥、不同熵长度、Unicode passphrase、普通/hardened child、UInt32 最大索引、元数据、xprv/xpub 与地址；Go 核对实际 Swift 输出。测试另覆盖 checksum、路径、depth 255、无效扩展格式、IL=N、零子密钥和显示脱敏。正常验证不会重写 fixture。

## 受保护密钥交换格式

`ProtectedKey` / `ScryptParameters` 实现 Go keypair 的加密数据格式、GCM 解密、密码与参数修改，以及旧 CTR 导入。接口同步 throws，返回不可变 Sendable 值；没有文件、Keychain 或密码缓存操作。阶段 3 钱包必须用受控工作队列承接高开销 scrypt。

```swift
let parameters = try ScryptParameters() // N=16384, r=8, p=8, dkLen=64
let protected = try ProtectedKey.encrypt(privateKey, password: passwordData, parameters: parameters)
let json = try protected.encoded()
let restored = try ProtectedKey(json: json).decrypt(password: passwordData, parameters: parameters)
```

新加密始终产生随机 16 字节 salt，使用 scrypt 前 12 字节作 nonce，末 32 字节作 AES-256-GCM key。JSON `key` 是 ciphertext || 16 字节 tag；address 的原 UTF-8 为 AAD。EC plaintext 为 scalar 的最短大端编码，Ed25519 为 seed32 || public32；解密校验实际 scalar/公钥一致性。兼容 Go 的 DKLen=32 及 EC 算法标签/曲线组合。Ethereum wrapper 在 Go 中不支持此保护格式，Swift 返回 unsupportedKey。

`ProtectedKey(json:)` / `jsonValue` 保留未知扩展字段及无损数字。密码修改返回新值，随机生成 salt，并保留未知顶层/parameters 字段；失败不修改源对象。识别 Go 的字段大小写与旧空曲线名 secp256k1，拒绝歧义的重复字段别名。known 字段类型、Base64、长度和算法均先校验。scrypt 参数存放在钱包根对象，调用方应将对应参数显式传入；未提供则使用 Go 默认参数。JSON 参数省略 dkLen 会被拒绝，与 Go 零值不足 32 的失败规则一致。

`ScryptLimits` 在调用 CryptoSwift 前检查整数溢出、估算工作缓冲、N*r*p 工作量及派生长度。默认预算为 256 MiB 估算缓冲、2^24 工作单位和 1024 字节派生输出；可由调用方明确调整。该估算不等于进程峰值 RSS 或执行时间保证。仅支持非空 salt，符合 Go 自带加密生成的 GCM salt 和旧 CTR 地址 salt；不将不支持的输入转成另一套派生参数。新加密拒绝空密码，避免 Go 能写入却无法解密的文件。

旧 CTR 没有认证标签。解密后会验证计算地址与保存地址一致，拒绝解出不同密钥的错误密码；改密时自动输出 GCM。短 plaintext 仍可能发生错误密码恰好解出相同密钥：公开 scalar-1 测试数据只有 1 字节 plaintext，密码 `[1]` 与原测试密码碰巧得到同一字节，已用 Go 独立确认并保留边界测试。地址核对不能为 CTR 提供完整密码认证。GCM 按 Go 允许任意 address AAD 标识；完整 Account/钱包层仍需校验账户公钥和地址元数据。

`Tools/verify-protection.sh` 使用 20 组 Go 数据，包含原始 `keypair/encrypt_test.go TestDecrypt` 默认参数记录、全部支持的密钥曲线/标签、GCM/CTR、最短 scalar、Ed25519 64 字节和 DKLen=32。Go 导出器仅在离线测试进程替换随机源以固定 salt，并确认实际 salt；不修改 Go 对照库。Swift 固定 salt 入口为 internal，仅供测试使用。正式 API 的盐来自 Security 系统随机源。Go 会解析并解密实际 Swift 输出，按完整集合核对所有元数据和加密字节。

## Account / AccountData

`Account` 是显式持有软件密钥的不可变 TransactionSigner，提供 typed publicKey、address、scheme，同步 `signature(for:)` 与 async throws `sign(_:)`。`exportPrivateKey()` 仅属于这个软件账户类型，TransactionSigner 协议保持不要求私钥 getter。硬件/外部 signer 可独立实现该协议。Account 与 AccountData 的 Mirror 隐藏私钥和 provider context。

```swift
let account = try Account.generate() // ECDSA P256 / SHA256
let signature = try await account.sign(.message(message))
let parameters = try ScryptParameters()
let data = try AccountData(protecting: account, password: passwordData, parameters: parameters)
let restored = try data.account(password: passwordData)
```

`Account.generate(scheme:context:)` 保留 Go NewAccount 的方案到默认曲线映射；Go 工厂不支持的 Keccak/Ethereum 方案抛错。显式导入的 typed Ethereum 私钥仍能构造软件 Account，SigningInput 的原消息/已算摘要区分保持不变。`init(privateKeyBytes:scheme:)` 对应 Go 的 32 字节 P256 入口，并提前拒绝实际无法签名的方案/曲线组合。

`AccountData` 保留原始 Go JSON 及未知字段，公开加密数据、公钥、地址、方案、标签、默认/锁定标记和 scrypt 参数。导入时校验 publicKey/descriptor/address/方案；解密后再次校验私钥实际公钥和地址，避免 Go GetAccount 忽略公钥/地址元数据的遗漏。参数在钱包根对象关联，调用方可显式指定；`withScryptParameters` 返回新值，和原数据不共享可变参数。

创建使用 Go CheckKeyTypeCurve / CheckSigScheme 的约束；导入可恢复 Go 创建接口以外的合法加密组合，例如 ECDSA secp256k1、SM2 标签 P256 上的 ECDSA 签名。创建和导入不采用同一个白名单来删减恢复能力。锁定/默认标记作为数据保留，GetAccount 与 Go 一样不把 lock 标记当作密码认证。钱包的锁定及默认选择策略将在阶段 3 单独实现。

`updating(...)`、`replacingProtectedKey(...)`、`withScryptParameters(...)` 使用 Swift 值语义替代 Go setter/Clone。更换加密数据不会让其未知字段覆盖账户公钥、方案或标签；未知顶层和 parameters 元数据仍保留。`reencrypted(...)` 先解密并绑定账户身份，再生成新密文和参数关联，失败保留原对象。没有保存文件或隐式访问 Keychain。

`KeyAlgorithm.accountTypeName`、`KeyDescriptor.supportsAccountCreation`、`SignatureScheme.supportsAccountCreation` 和 `KeyCurve.legacyName(inPublicKeyEncoding:)` 映射 Go helper。修复 Go CheckKeyTypeCurve 对未知类型/不支持的 Ethereum 类型默认返回 true 的遗漏；具名 fixture 保留 Go 原结果和明确修正期待。legacyName 保留 Go 仅检查编码前缀的行为，包括 headerless P256 返回 nil；调用方需要真实曲线名时使用已验证 publicKey.descriptor.curve.name。

`Tools/verify-accounts.sh` 检查完整 19 组加密账户、179 个 helper 案例及全部 11 个工厂方案；Go 解析/解密 Swift 输出，并验证工厂账户签名。另对 82 个既有签名场景调用账户接口，复核 Go 冻结签名并生成服务签名。Account.Sign 与 Go 一样使用默认 SM2 ID，这些输出显式标记空 ID，Go 验证器的 `-account-defaults` 模式只调整这个期待；底层自定义 ID 矩阵保持独立且完整。验证器现在同时检查实际签名内 ID 与 metadata，避免只核对标签而遗漏身份字段。

## P256 公开 HD 子派生

`HDPublicKey` 导入/导出 xpub、链码和元数据，支持相对普通 child/path 派生，拒绝 hardened 公开派生和 depth 溢出。`HDPrivateKey.publicNode(context:)` 生成对应的公开节点。该节点不持有私钥，描述与 Mirror 隐藏链码和 provider context。

CryptoKit 提供 P256 点校验、密钥和签名，但没有用于公开 HD 的点加法接口。`P256PublicKeyTweakProvider` 是明确的可选能力；`OpenSSLProvider` 使用上游 EC_POINT_mul / EC_POINT_add 完成所有曲线运算。普通 P256 key/signature 的 provider 选择没有改变，继续优先使用 CryptoKit；主包没有反向依赖扩展。仅导入/查看 xpub 可使用主包，普通 child 派生需要显式注入该能力，未提供时抛 unsupportedOperation。

```swift
let context = CryptoContext(additionalProviders: [OpenSSLProvider()])
let publicNode = try HDPublicKey(extendedPublicKey: xpub, context: context)
let child = try publicNode.child(at: 0)
```

锁定 Go fork 的 `expandPublicKey` 使用 `x^3 + B` 恢复 Y，遗漏 P256 方程中的 `-3x`，之后又把错误点传给 P256 Add。Swift 不复制这段错误公式；使用成熟后端完成正确 P256 公开派生，并与 Go **私钥 CKD 后 PublicKey()** 的结果逐字节核对。零/N tweak 按已有 Go 私有派生的模规则处理，最终无穷远/零子密钥抛错，不偷偷跳到其他索引。

`Tools/verify-hd-public.sh` 覆盖 24 个节点，包括 root/已 hardened 父节点、最大普通索引和多层普通路径。Go 验证实际 Swift xpub 与正确私有路径，另独立探测其旧公开分支；当前 24 个案例均未与私有路径相符。原始错误分支只作为差异证据保存，不用于制造错误期待值。测试另覆盖后端缺失、hardened、depth 255、格式、zero/N/N+1 tweak、无穷远和 16 个并发公开派生。每次点运算独立分配释放 C context，不实现 Swift 椭圆曲线。

## Coin 目录与签名集合

`HDCoinType` 固定 Go SDK 原有 94 个 hardened coin 值，不据此声明为当前 SLIP44 目录，也不让 coin 名称选择曲线；Ontology HD 始终采用 Go 的 P256。`coinIndex` 返回未 hardened 数值，`rawValue` 保留原始高位，HDPath 的 typed / UInt32 两种入口均可用。

`PublicKey.sameMultiset` 忽略顺序但保留重复次数，匹配 Go PubKeysEqual 的序列化语义。`hasValidSignature(for:among:)` 跳过错误签名框架和不匹配方案，找到有效项才返回 true；缺少加密后端仍抛错。Ethereum 输入仍显式区分原消息/已算摘要；fixture 将 Go Verify 的 32 字节直接摘要规则转换成明确的 SigningInput。

SM2 新生成密钥排除 N-1，SM2 签名前通过成熟 BN 范围检查验证 d<=N-2；Swift 和 C 都在后端前拦截，以避免 `(1+d)` 无逆元时的签名停滞。既有 N-1 点保留 ECDSA-on-SM2 的合法导入/签名能力。阶段 2 完整验收和发布边界见 `STAGE2.md`。
