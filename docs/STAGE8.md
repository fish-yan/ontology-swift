# 阶段 8：凭证迁移（进行中）

当前完成 JSON/JWT 值模型、签名前像、compact 编码及时间校验增量，尚未验收阶段 8。完整范围仍包括请求签名、VC/VP 签发与验签、JSON/JWT 转换、可信身份校验、ONT ID 密钥解析，以及凭证状态查询、提交、撤销和删除。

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

34/63 项阶段 8 声明已有实现与测试映射；`PublicKeyList` 查询、Credential 服务及 SDK 合约配置仍 pending。全库累计 720/770，原 46 个 Go 测试记录保留。具体映射见 `credential-coverage.json` 和 `go-api.json`。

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

仍需在相应功能落地时补齐固定测试：getOntId 的 map/struct/nil 错误、密钥数组位置与 #keys 后缀的区别、JSON/JWT 转换对 proof 的别名修改、空到期时间及零 Unix 时间、JWT presentation 默认类型、算法标签与实际密钥绑定、状态合约信任范围。列出这些源代码问题不等于 Swift 已完成修复或验证。

当前工具链的主机测试、iOS 目标构建与最终发布验证分别记录于 `VALIDATION.md`。本增量尚无凭证 iOS 宿主测试、Swift 6.1 配套环境、iOS 16 实际运行、真机或真实节点证明。
