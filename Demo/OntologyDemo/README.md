# Ontology iOS Demo

可直接用 Xcode 打开的 SwiftUI App，最低部署版本 **iOS16**，Swift6语言模式与完整并发检查。只链接根 Package 的 `OntSDK`，不新增第四个 Package；可选算法及Layer2的接入仍见 [SDK接入指南](../../docs/INTEGRATION.md)。本 Demo 演示 Ontology 主链 V1 单账户、自付手续费交易。

## 打开与构建

保留完整 SDK 目录，从 SDK 仓库根目录打开：

```sh
open Demo/OntologyDemo/OntologyDemo.xcodeproj
```

选择 `OntologyDemo` scheme 和 iOS Simulator，直接 Run。首次需要解析 SDK 锁定的依赖。项目已提交，不需要先运行生成器；代码编译不会请求节点或写钱包，启动 App 后会尝试只读恢复本 Demo 已有的钱包。

真机运行时，在 App target 的 Signing & Capabilities 中选择自己的开发团队和有效 Bundle ID。普通钱包使用 App 默认 Keychain 访问组；`Configuration/Simulator.entitlements` **仅用于模拟器**，不能作为真机签名配置。此次开发没有创建/更新真机签名资源或安装真机 App。

无签名设备构建可用于检查 iOS16 部署目标，不等于真机运行：

```sh
xcodebuild -project Demo/OntologyDemo/OntologyDemo.xcodeproj \
  -scheme OntologyDemo -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath .tools/OntologyDemoDeviceDerivedData CODE_SIGNING_ALLOWED=NO build
```

项目生成脚本依赖 Ruby `xcodeproj` 1.25.1，仅当需要重新生成项目时运行；该操作会替换项目文件及 scheme，请先保留自己的签名设置：

```sh
ruby Demo/OntologyDemo/generate-project.rb
```

## 演示流程

1. **钱包页：生成账户。** 点击“生成 P256 账户”，生成 12 词英文 BIP39 助记词，通过 Ontology P256 派生第 0 个账户并显示公开地址。P256 使用系统 CryptoKit。未保存账户只在当前进程中存在。
2. **设置密码并保存。** 输入钱包密码，点击“加密保存至 Keychain”。完整加密钱包准备成功后一次写入；失败不会覆盖已有钱包。密码输入随操作清空，不持久化、不日志输出。
3. **恢复。** 终止并重新启动 App，会从稳定 service / `primary` ID 自动恢复公开账户信息；也可点击“从 Keychain 恢复钱包”。恢复不需要密码，解密签名需要。已有钱包不会被重新生成或静默替换。
4. **节点页：配置 RPC。** 默认地址为空，不自动连接公网或主网。填入目标网络实际可用的 JSON-RPC 地址，再点击“检查节点”。节点返回的版本及 network ID 用于识别响应，不是共识认证。
5. **查询余额。** 回到钱包页点击“查询 ONT / ONG 余额”；通过对应 V1 合约查询余额与精度，以整数文本格式化，不经过 Double。多次查询不保证同一区块快照。
6. **转账页：构造并审阅。** 选择 ONT / ONG，填入 Base58 收款地址、最小单位整数金额和 Gas 参数。500 / 20000 是可编辑示例值，需要按目标网络调整。当前账户同时为转出方及付款人；没有额外 signer，V1金额限制为 UInt64 正整数。
7. **签名。** 审阅页显示节点、收款人、金额、Gas、Nonce及哈希。可选“预执行”仅模拟；输入钱包密码后“确认内容并签名”，此时仍未提交。密码即使错误也不会修改存储；成功后可查看已签名交易字节。
8. **显式广播。** 点击“广播交易”，再次确认所示节点及哈希后，才提交一次。相同哈希在该会话内不重复提交；最近一次提交记录保存公开哈希、原节点与结果，重启后仍可查询。

修改节点、资产、地址、金额或Gas会使已有草稿及签名失效。只有节点/账户变化才清除原余额，编辑金额不会丢掉同节点已查询的余额。每次重新构造使用新Nonce，需要重新审阅及签名。

广播返回哈希只表示节点接收，不代表执行成功。超时、取消或响应异常会保留哈希并标注结果不确定，不自动重试；“按哈希查询交易”始终使用该次提交的原节点，即使之后修改了节点设置。查询到交易也不等于合约执行成功；需要实际业务验证执行事件及确认状态。

新账户不会自动获得资产。此 App 不提供充值、领水、生产转账或链上状态的自动化验证。不提供明文私钥导出；不是面向生产资金的完整钱包产品。

## 删除钱包

钱包页底部点击“删除钱包及本地记录”，再在“确认删除钱包？”提示中点击“确认删除”才执行；点击“取消”保留钱包和记录。请先备份助记词，删除无法撤销，也不会删除链上资产或撤回已发送的交易。

删除仅针对当前 Demo 的稳定 service / `primary` 钱包，包含加密私钥及助记词；同时移除本 Demo 的 `rpc`、`broadcast` 配置键，并清空账户、余额、节点结果、交易草稿、签名、收款人和提交状态。不会删除其他 App 的 Keychain、其他 wallet ID 或无关偏好项。未保存账户和损坏的快照也可清理；已不存在视为删除成功。

Keychain 删除成功后才清理设置与界面；删除失败会保留钱包及公开记录并显示错误，不会显示删除成功。进行签名、广播或其他操作时删除入口禁用。删除后可重新生成或导入助记词，不再使用旧仓库缓存。

## 助记词导入与导出

- **导入：** 钱包页点击“导入助记词”，输入 12/15/18/21/24 个英文 BIP39 单词，点击“验证并导入账户”。校验单词和校验和，将连续空白、换行转换为空格；不自动纠正大小写或错误单词。完成后关闭页面，核对地址，输入钱包密码并保存至 Keychain。导入只替换尚未保存的临时账户，已有 Keychain 钱包不能覆盖。
- **派生：** 固定使用 Ontology **P256**、`m/44'/1024'/0'/0/0`、空 BIP39 passphrase；钱包加密密码不是 BIP39 passphrase。其他曲线、路径、索引或非空 passphrase 对应的账户不能用本入口恢复，请先核对原钱包配置。
- **导出：** 已保存钱包点击“导出助记词”，输入钱包密码后点击“验证密码并显示助记词”。显示内容可离线抄录；主动点击复制时使用仅本机、两分钟过期的剪贴板，不自动复制或写明文文件。关闭页面或失去前台时清空密码、输入及显示，异步返回也不会重新显示已关闭页面的内容。系统不能阻止截图或保证所有内存副本清零。
- **保存格式：** 助记词用 CryptoKit AES-256-GCM 随机 nonce 加密，密钥由已受密码保护的账户私钥通过 HKDF-SHA256 按 Demo 专用域分离派生，账户地址作为认证附加数据。密文、版本及路径保存在同一个 Keychain 钱包快照的 `demoMnemonic` 扩展中；原有 SDK 密码加密账户保持不变。解密后再次派生并比对账户地址。此扩展为 Demo 自用格式，不承诺其他钱包保留或支持它。
- **旧账户：** 初版 Demo 用随机私钥创建的账户没有助记词，无法反推。仍可恢复、签名和查询，导出时会明确提示；不会伪造助记词、修改原账户或覆盖已有钱包。

## 存储与并发

- 钱包：`Bundle ID + .wallets.v1` 对应的独立 Keychain service，稳定 wallet ID `primary`；Generic Password、WhenUnlockedThisDeviceOnly、同步关闭，无磁盘回退。使用 SDK 默认 scrypt 参数，不为正常 App 降低成本。
- 公开配置：UserDefaults 保存 RPC 地址与最近提交的哈希/节点/结果；请勿把私有凭证放入 RPC URL。没有保存密码、私钥或完整签名交易。
- 生成后的未保存账户由服务 actor 显式持有，保存成功后释放；签名时临时解密的账户不会进入 actor 或 UI 的持久状态。Swift内存副本不承诺绝对清零。
- UI状态在 `@MainActor DemoModel`；Keychain和密码派生由 `DemoWalletService` / SDK工作队列处理。没有使用不安全 Sendable 标注或把整个SDK绑到主线程。
- 每次审阅固定同一个草稿；模型用配置版本拒绝迟到的异步结果，广播动作在提交前记录哈希。密码输入在操作开始和App进入后台时清空。
- 局域网节点需要相应网络权限；Info.plist只允许本地网络例外，没有全局放开ATS。公网使用HTTPS。SDK不修改系统网络权限。

## 测试

安装脚本依赖的 Ruby `xcodeproj` 1.25.1，并准备 SDK 已锁定的同级 Go 源码及 Go 环境后，在 SDK 根目录运行：

```sh
xcrun simctl list devices available
bash Demo/OntologyDemo/verify.sh SIMULATOR_UDID
```

验证内容：

- 10项业务测试：内存测试存储中的保存/恢复和错误密码原子性；六类字段改动使签名失效；显式一次广播及原节点查询；响应丢失时保存哈希且不重试；异步预执行结果不恢复已失效草稿；助记词生成/导入/导出往返、无效输入不破坏临时账户、错误密码不改数据、旧钱包与篡改密文拒绝导出；删除后清空状态且可重新创建、删除失败保留数据、损坏快照及临时账户可清理、其他钱包/偏好不受影响。业务测试使用小成本公开测试KDF参数，不冒充真实Keychain测试。
- 1项原生UI流程：App生成账户并以默认KDF保存真实模拟器Keychain，导入固定 Go 助记词后终止并恢复同一地址，验证错误/正确密码导出与关闭后清空，查询余额，预执行，错误/正确密码签名，确认广播及重启后保留提交记录；取消删除并重启后数据仍在，确认删除再重启后钱包、节点配置及提交记录为空。
- 回环Go测试节点：只监听127.0.0.1；余额/精度脚本与Go构造比较；提交前必须由UI测试显式解锁一次提交窗口，否则记为提前广播并失败。用固定Go依赖解析和验签实际Swift交易，返回本地测试结果，**永不向区块链转发**。
- 独立UUID测试namespace只在Debug模拟器且明确带测试参数时启用；清理入口再次校验精确service后缀，只删除该测试钱包。脚本结束时恢复测试前模拟器状态，并保存 `.tools/demo-run.*/Result.xcresult`、请求计数、清理及构建证据。

App最低版本仍为iOS16。测试bundle遵循当前Xcode自带Testing/XCTest框架的最低版本；当前实际测试运行在已安装的较新iOS模拟器，不把部署目标编译或较新运行结果称为iOS16实测。iOS16实际运行按既有决定暂缓；Demo本轮不声明新增真机或公网资产操作结果。

## 文件

- `Sources/DemoWalletService.swift`：账户、Keychain仓库及SDK调用。
- `Sources/DemoModel.swift`：UI状态、草稿失效、签名与提交结果管理。
- `Sources/Demo*View.swift`：钱包、节点、转账及审阅页面。
- `Tests/` / `UITests/`：业务及原生交互测试。
- `../../Tools/GoFixtures/demorpc/`：本机专用Go测试peer。

设计和接口来源：[接入指南](../../docs/INTEGRATION.md)。SDK此前验收与明确缺口见 [最终审计](../../docs/FINAL-AUDIT.md)，不与新增Demo的测试结果混为一轮。

## 本次验证（2026-10-27）

当前 Xcode27.1 / Swift6.4，iPhone18Pro / iOS27.0模拟器：5项业务测试及1项完整UI流程实际通过，零失败/跳过/预期失败/运行警告。Go peer计数：余额2、精度2、预执行1、明确确认后的有效提交1、提前提交0、按哈希查询1；不是链上资产操作。本轮测试Keychain已清理，模拟器恢复原Shutdown状态。

最终设备Release无签名构建通过，实际App Info.plist的MinimumOSVersion为16.0；没有更新开发者账户、安装真机或执行实际iOS16运行。Swift源码无编译/并发警告；Xcode仍输出无AppIntents依赖的元数据提取跳过提示，不因此添加无关框架。

开发过程中曾修正UI测试对TabBar层级的假设，并补上长审阅页的返回入口；早期版本保存时捕获的布局运行警告也保留在历史结果中。最终改用导航栏收起键盘及滚动收起，完整流程未再出现原警告。所有失败运行不计为通过证据。当前完整证据及源码范围见 [demo-app.json](../../docs/validation/demo-app.json)。

Xcode直接Test不会自动启动Go peer；完整UI验证请用上面的verify.sh脚本。截图来自本机受控测试，显示金额及节点不是生产网络结果。

| 钱包与余额 | 签名后尚未广播 |
| --- | --- |
| ![余额演示](Screenshots/balances.png) | ![签名演示](Screenshots/signed.png) |

## 助记词增量验收（2026-10-28）

7项业务测试与1项完整UI流程全部通过，零失败/跳过/运行警告；当前iPhone18Pro / iOS27.0模拟器实际验证真实Keychain保存、冷启动恢复、密码导出及后续签名/显式广播。导入向量复用 `Tests/OntMigrationTests/Fixtures/hd.json` 的首条Go数据，固定路径地址为 `AKnpoVophSQuTrnmS6Rr7Kdz3vGxCrDGSK`；这是公开测试向量，禁止用于真实资产。

设备Release无签名构建通过，App实际最低版本16.0，自有Swift无编译/并发警告；Xcode仍有AppIntents元数据提取跳过提示。测试Keychain已清理，模拟器状态已恢复。未新增实际iOS16运行、真机或公网资产验证。初次增量测试因嵌套Testing宏编译失败，已拆分修正后完整重跑通过，不将失败运行计入通过结果。

当前增量源码与证据见 [demo-mnemonic.json](../../docs/validation/demo-mnemonic.json)；上面的2026-10-27记录及截图保留为初版历史，不代表助记词页面截图。

## 删除钱包增量验收（2026-10-28）

10项业务测试及1项原生UI完整流程通过，零失败/跳过/运行警告。iPhone18Pro / iOS27.0模拟器实际验证取消与确认两条路径，使用独立测试Keychain钱包；未删除正常使用的Demo钱包。测试结束已清理测试namespace并恢复模拟器原Booted状态。Go仍只验证1次明确确认后的测试广播，提前广播为零。

设备Release无签名构建通过，App实际最低版本16.0，自有Swift无编译/并发警告；AppIntents元数据提取跳过提示仍在。不新增实际iOS16、真机或真实资产验证。当前增量源码与证据见 [demo-delete-wallet.json](../../docs/validation/demo-delete-wallet.json)，前两轮记录保留为历史。
