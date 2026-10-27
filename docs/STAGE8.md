# 阶段 8：凭证迁移（进行中）

当前完成 JSON/JWT 值模型、签名前像、compact 编码、时间、双向转换、ONT ID 密钥解析及 issuer 白名单增量，尚未验收阶段 8。完整范围仍包括请求签名、VC/VP 签发与验签，以及凭证状态查询、提交、撤销和删除。白名单、密钥查询与时间检查都不等同于凭证验签。

## 已实现 API

`OntSDK` 已导出 `OntCredentials`。模型为不可变、Sendable 值；编码与前像构造为同步 throws，不读取 Keychain、不请求节点。

| Go 类型 | Swift 类型 |
| --- | --- |
| Request / Proof | CredentialSigningRequest / CredentialProof |
| CredentialStatus | CredentialStatus |
| VerifiableCredential / VerifiablePresentation | 同名 Swift 类型 |
| PublicKey / OntIdObject | CredentialVerificationKey / CredentialIdentity |
| Header / VC / VP / Payload | CredentialJWTHeader / CredentialJWTVC / CredentialJWTVP / CredentialJWTClaims |
| JWTCredential / VerifiableCredentialJWT | CredentialJWT / CredentialJWTComponents |

`jsonValue` 和 `encoded()` 保留原始无损 JSON，包括未知扩展字段；`protocolJSONValue` 和 `protocolEncoded()` 按 Go 已知字段投影及结构体声明顺序编码。两者用途不同：扩展字段可往返，并不表示它们被 Go 凭证签名认证。

凭证编码器复现 Go 的字段省略规则、map UTF-8 键顺序、HTML/U+2028/U+2029 转义、null 与空值、Int64 时间字段及 []byte 的标准 Base64。动态 JSON 数字始终保留原文，不经 Double。

```swift
import Foundation
import OntSDK

let credential = try VerifiableCredential(json: credentialData)
let originalJSON = try credential.encoded()
let goProtocolJSON = try credential.protocolEncoded()
let message = try credential.signingData()

let jwt = try CredentialJWT(compact: compactToken)
let jwtMessage = try jwt.signingData()
let normalizedToken = try jwt.compactEncoded()
```

示例中的输入由调用方提供。以上只解析和构造消息，不验证签名、身份、有效期或链上状态。

Ontology 的旧 compact 格式使用**带填充的标准 Base64**，不能用通用 JWT 库的 Base64URL 编码替代。`CredentialJWTHeader(proofType:verificationMethod:)` 严格要求已知的七类 proof type；原始模型允许保存未知算法标签，供交换与诊断使用。`signatureBytes()` 显式解码签名段，结构解析本身不假定签名有效。

## 签名前像差异

JSON request/credential 前像只移除 proof.hex，保留 jws，与 Go 一致。所有 Swift 方法不修改原始模型；Go 暂时改写输入 proof 的方式不适合照搬。

Go `GenPresentationMsg` 清空所有 proof.hex，而 `CreatePresentation` 每次只放一个 proof 进行签名。多 proof 时二者前像不同。Swift 同时提供 `signingData()` 对应原 helper，以及 `signingData(forProofAt:)` 对应创建器的单 proof 前像。两类数据分别由 Go 实际生成，后续验签服务必须明确选择；不能把 helper 测试通过当成多 proof 验签通过。

缺少 proof、nil proof 数组成员、越界索引明确抛错，修复 Go 的 panic。歧义的大小写 schema 别名拒绝解析，避免 Go 最后字段覆盖导致验证歧义。单一别名按 Go ASCII/long-s/Kelvin 折叠匹配。

Go `DeserializeJWT` 把动态字段数字解码为 float64，可能改变大整数及数字拼写。fixture 同时冻结该真实输出和 Go `UseNumber` 的无损输出。Swift 对应后者，保留精度；其他合法样例逐字节与实际 Go 相同。规范化 codec 不承诺解决 Go 重新编码验签的所有歧义，签名验证策略仍属下一增量。

## Fixture 来源与验证

- `credential-models.json`：105 组记录。直接提取上游注释中的 `TestVerifyJSONCred` 两个静态 JSON 样例；复用 `TestCredential`/`TestJWTCredential` 的 RelationshipCredential 数据，并以固定元数据生成派生场景；其余为零值、省略、转义、非法类型、nil proof、签名前像和资源边界数据。
- `credential-jwt.json`：67 组模型、21 个 compact token。直接提取上游注释中的 `TestVerifyStringJWT` 两个旧 token；其余为 Go 模型、Base64、Int64/动态数字及非法输入边界。旧 token 只验证编码，不声称其已过期身份或签名当前可信。
- 每组包含来源提交、输入及 Go 结果；Go 接受与 Swift 接受分别记录，不隐藏拒绝歧义输入或修复 panic 的差异。
- 导出工具不调用原测试 Init()、不读取 wallet.dat、不连接节点、不生成新签名。重新导出必须显式使用 `-output`；正常验证使用 `-verify`，不能通过覆盖 fixture 消除失败。

```sh
bash Tools/verify-credential-codecs.sh
```

门禁重新调用固定 Go 模型/前像生成器比对已提交 fixtures，运行 8 项 Swift 编码测试到独立临时目录，再让 Go 实际解析并核对新鲜 Swift 输出；格式检查及 AST 清单再生成必须通过。该命令是阶段 8 增量，不替代阶段 0–7 完整回归或最终阶段 8 验收。

44/63 项阶段 8 声明已有实现与测试映射；密钥集合、三个查询及两个白名单方法已映射，Credential 签发/验签服务、状态生命周期及 SDK 合约配置仍 pending。全库累计 730/770，原 46 个 Go 测试记录保留。具体映射见 `credential-coverage.json` 和 `go-api.json`。

## 时间校验

JSON VC、JWT 及 JWT claims 提供 `validateExpiration(at:)` 和 `validateIssuance(at:)`，调用方显式传入 Int64 Unix 秒数，无共享时钟状态。Go 按整秒比较：到期秒仍有效；JSON 空 expirationDate 不设期限，空 issuanceDate 抛错；JWT 的零 exp/nbf/iat 各表示不检查该字段，nbf 与 iat 都非零时必须同时满足。负时间及 Int64 极值不经浮点转换。

JSON 时间严格复现 Go 固定 UTC layout，不扩大为任意 ISO8601：四位年份、两位月日/分秒、字面量 T/Z；小时允许一位或两位，秒后可带点或逗号及非空小数部分。整数公历运算保持年 0、闰年、1582 年前后及 1970 年前日期行为，避免依赖系统 locale 或日历切换。和 Go Unix() 一样，比较使用小数部分所在的整秒。

```swift
try credential.validateExpiration(at: nowUnixSeconds)
try credential.validateIssuance(at: nowUnixSeconds)
try jwt.validateExpiration(at: nowUnixSeconds)
try jwt.validateIssuance(at: nowUnixSeconds)
```

时间有效不代表签名或身份可信。typed JWT 缺少 payload 时抛错；compact 解析 null payload 后按 Go 得到非空零值 claims，遵循既有 codec 语义。

`bash Tools/verify-credential-time.sh` 运行 2 项时间测试，并让 Go 核对新鲜 Swift 输出。`credential-time.json` 含 101 组实际 Go time.Parse/Unix 结果与 771 组固定时钟策略；后者明确移写四项 Go 方法的比较逻辑以注入时间，并非声称修改或冻结了原 SDK 的 time.Now。工具另实际调用原 Go SDK 的四项校验方法，覆盖 5 个 JSON、4 个 JWT 稳定的过去/未来/零值场景。此数据属于新增边界，不冒充原 Go 测试样例。

## 待实现的 Go 差异审计

转换中的 getOntId 对象/nil、proof 别名修改及空到期时间已按下节处理；密钥头/实际索引及白名单差异见末节。仍需在相应功能落地时补齐固定测试：JWT presentation 创建器默认类型、签名方案与 proof/JWT 标签和实际密钥的完整绑定、状态合约信任范围。密钥解码的 type 检查不等于已完成凭证验签。

当前工具链的主机测试、iOS 目标构建与最终发布验证分别记录于 `VALIDATION.md`。本增量尚无凭证 iOS 宿主测试、Swift 6.1 配套环境、iOS 16 实际运行、真机或真实节点证明。

## JSON/JWT 双向转换

```swift
let jwtCredential = try credential.convertedToJWT()
let jsonCredential = try jwtCredential.convertedToJSONCredential()
let jwtPresentation = try presentation.convertedToJWT(using: selectedProof)
let jsonPresentation = try jwtPresentation.convertedToJSONPresentation()
```

对应 Go 四个 JsonCred2JWT / JsonPresentation2JWT / JWTCred2Json / JWTPresentation2Json 方法。全部为同步 throws，不修改原对象，不调用 signer。JSON→JWT 要求已有非空 jws，沿用 Go 的交换约束；普通只有 hex 的 JSON 签名不能凭空变成 JWS。保留下来的 JWS 只是数据，转换可能改变前像，**不能将转换成功视为签名仍有效**；签发/验签服务仍待实现。

| 行为 | Swift 规则及 Go 差异 |
| --- | --- |
| 结构投影 | JSON 字段移入 vc/vp，id→jti，issuer/holder→iss，subject→sub，证明类型/密钥移入 alg/kid；已知字段顺序与 Go 一致。新容器仅映射已知 schema，不把任意 JWT payload/header 扩展塞进自定义 JSON 字段 |
| 身份对象 | 字符串身份拆为 claim；对象的字面量 `id` 拆为 claim，其余 metadata 保留。修复 Go map 不提取 id 及 nil panic；Swift 用 JSONValue 表达身份，避免 Go struct 反射分支的错误；非法非字符串 id 明确拒绝 |
| subject 回程 | 非空 sub 与 subject metadata 合并，修复 Go 忽略 sub 导致字符串 subject 丢失；不能把 claim ID 合并到标量/数组时抛错，不静默覆盖 |
| proof | 复制后清除/恢复 type、verificationMethod，原 hex/jws 和 proof 扩展可保留；大小写别名替换不会形成双字段。修复 Go 在成功甚至错误路径修改输入 proof 的行为 |
| nonce/aud | VP 按 Go 映射到 challenge/domain；JWT→JSON 的 nonce/aud 覆盖 proof 对应字段。JSON VC→JWT 保留 Go 不提升 challenge/domain 为 claims 的规则，不承诺任意字段交换完全可逆 |
| 日期 | iat 优先、零值退回 nbf；秒级规范化，丢弃小数与单小时拼写。空 JSON expirationDate 转为 exp=0，修复 Go 对可选日期报错；JWT exp=0 回程仍按 Go 输出 1970-01-01T00:00:00Z，保留此歧义 |
| 年份边界 | JSON UTC 固定四位年仅能表示年 0000–9999。转换拒绝超出该范围的 iat/nbf/exp；Go 会输出自身 time.Parse 也无法接受的日期。JWT 模型与独立时间比较仍支持完整 Int64，没有截断数字 |
| 非法输入 | nil proof、nil 嵌套 VC、缺失 vc/vp、未知算法等抛错，不沿用 Go panic 或生成空 proof type。原始 codec 仍允许保存未知算法供诊断，转换不会宣称该算法受支持 |
| 数字/资源 | 动态数字沿用原始 JSONNumber；输入、proof、嵌套 token 和最终结果均执行 JSONLimits。不会经 Go 的 float64 JSON 往返损失 metadata 精度；超出 float64 范围的合法 JSON 数字（如 1e+1000）也能转换 |

`credential-conversion.json` 冻结 95 组转换与 83 组 UTC 格式化：四个原注释样例直接来自前两份 fixture；其他均明确标注为新增边界。七类算法使用固定 `AQ==` 作为**非真实签名**数据，不新生成签名。原 Go 的 accepted/panicked/output/input mutation 与 Swift 预期分别保存，30 组存在有意差异，41 组记录到原 Go 输入修改。

Go 修正参考不是将 Swift 结果写回 fixture：它最小适配身份提取/空日期输入后调用真实 Go 转换方法，原始动态值在适配调用中使用占位值以绕过 float64 舍入/溢出，随后恢复无损 metadata/sub；UTC 输出原文直接调用 Go time.Unix.Format。原 Go 输出始终保留，Swift 结果必须逐字节匹配相应原始或修正参考。Go 另解析新鲜 Swift 输出并重新编码，检查投影/compact 一致；这些检查均不验签。

```sh
bash Tools/verify-credential-conversion.sh
```

该增量实际运行 4 项转换测试，包括嵌套 VP、明确选取一个 proof、输入不变、扩展字段、大整数、可选日期、错误类型与资源限制。门禁不是阶段 8 完整验收，凭证 iOS 宿主执行、签发/验签和状态生命周期仍待完成。

## ONT ID 密钥解析与 issuer 白名单

```swift
let resolver = ONTIDCredentialKeyResolver(contract: sdk.ontID)
let directory = try CredentialKeyDirectory(resolver: resolver)
let records = try await directory.records(for: issuerID)
let resolved = try await directory.key(for: issuerID, verificationMethod: keyID)
let signingKey = try await directory.key(for: issuerID, publicKey: account.publicKey)
let keyIndex = signingKey.index
try credential.validateIssuer(allowed: [issuerID])
try jwt.validateIssuer(allowed: [issuerID])
```

P224/SM2 查询后解码时向 directory 显式传入 `CryptoContext(additionalProviders: [OpenSSLProvider()])`；主包不依赖扩展。仅查询其他曲线的 metadata，或在同一身份中选择 P256 key 时，不要求加载无关曲线 provider。resolver 可注入其他 Sendable 实现；目录不缓存结果，每次调用查询当前 resolver。

默认 resolver 调用既有 ONT ID `getPublicKeysJson`，只做 native 预执行，不广播；VM fault 和缺失结果沿用阶段 6 的严格错误处理。结果受所选节点影响，不是 state-root 或共识证明。节点的 `getAllPkJson` 过滤已撤销 key，因此记录数组位置可能与实际 key index 不同；目录使用字面量 `${identity}#keys-N` 中的规范正 UInt32，拒绝跨身份、重复 ID、0、前导零、符号及溢出。多个 ID 绑定相同 key 时，按公钥选择明确报 ambiguousPublicKey，按准确 verificationMethod 仍可选择单条记录。

当前固定 Go core `owner.go:keyType` 在 JSON 中去掉非默认算法/曲线头。Swift 按记录 type 解释七类标准 raw 公钥，兼容压缩、未压缩及 legacy 完整 serialized 编码；完整头与 type 冲突时拒绝。按受信公钥查找时，比较该 key 的规范/完整头/未压缩表示，不解码无关记录；同曲线坏点也不会挡住其他有效绑定，按 ID 选择坏点仍拒绝。Go 凭证代码直接比较 signer 完整编码或直接 DeserializePublicKey(raw)，会找不到部分 key，某些 raw 数据还会被错误地当 P256 解码。本增量冻结原 Go 接受状态、material 是否解码成错误 key、数组索引，并由 Go 成熟 keypair 原语生成修正参考，不自行实现曲线运算。

SM2 raw 节点格式只给出 SM2 标签，不能表达非默认曲线的全部信息；它按标准 SM2 曲线解释，不猜测其他曲线。已有完整算法/曲线头的 legacy resolver 仍能保留非默认曲线，例如 fixture 中的 SM2-P256；这不限制 OntCrypto 已有的完整算法矩阵。

`records` 返回普通 Swift 数组，Go null/nil 集合表示为空数组；nil 数组成员明确报错。需要查看原始 null 或非法记录时可使用 `ONTIDContract.queryJSON`，无需把原始响应冒充有效密钥目录。record 保留 controller、未来扩展字段和原始 hex；`protocolEncoded()` 仍投影 Go PublicKey 的三个已知字段。解码后的 key 为带原 provider context 的类型，后续无需强制导出私钥。

白名单检查只接受非空 issuer：支持字符串及对象 id，修复 Go 对对象 issuer 不匹配的遗漏和空 ID 可白名单化的问题。按 UTF-8 字节比较，不用 Swift String 的 Unicode 规范等价把未列出的身份判为可信。JWT 校验 payload.iss；缺少 typed payload 抛错。白名单不校验签名、有效期或状态。

```sh
bash Tools/verify-credential-keys.sh
```

`credential-keys.json` 含 53 组查询及 9 组白名单：复用冻结 cryptography.json 的公开公钥数据，附加节点 raw 形状、间断索引、未知/冲突类型、非法列表、UTF-8、资源与取消边界；没有新签名或私钥生成。Go 三项公开密钥接口实际连接本地 httptest，捕获预执行交易并仅将随机 nonce 规范化为 77。原 Go 与修正结果分别保存。46 组 native、7 组 OpenSSL 结果由 Swift 生成后交给 Go 实际检查，包括全部 159 次查询的交易字节；2 个包的 fixture 必须逐字节一致。

主包新增 4 项测试，扩展包新增 1 项；其中 9 组白名单原 Go 方法也被直接调用，Swift 检查对象/空 ID 的明确修正。全部数据均非真实链上身份或认证证明。阶段 8 完整签发/验签、状态流程和模拟器宿主执行仍 pending。
