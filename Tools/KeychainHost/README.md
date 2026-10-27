# Keychain 测试宿主

使用正常 iOS App 上下文运行真实 Keychain 测试。生产代码仍从根 Package 的 `OntSDK` product 链接；宿主复用 `Tests/OntMigrationTests/WalletStorageTests.swift`，并运行 `HostedWalletTests.swift` 的完整钱包生命周期。

当前已验证的开发工具是 Xcode 27.1 / Swift 6.4、Ruby `xcodeproj` 1.25.1。SDK 和宿主 App 声明 iOS 16 / Swift 6；测试 bundle 按当前 Xcode 自带 XCTest/Testing 的 MinimumOSVersion（当前为 17）配置，避免与工具链框架不匹配的链接警告。最低工具链和 iOS 16 运行结果仍需另行验收，测试 bundle 的工具版本不能替代 SDK 的最低系统验收。xcodeproj 仅用于生成测试项目，不属于 SDK Package 的生产依赖。

```sh
gem install xcodeproj --version 1.25.1 --user-install --no-document
xcrun simctl list devices available
bash Tools/verify-keychain-host.sh SIMULATOR_UDID
# 包括既有阶段、Go 双向互通和同一真实宿主的统一门禁：
bash Tools/verify-stage3.sh SIMULATOR_UDID
```

脚本会检查 UDID 属于可用 iOS Simulator，必要时启动，并在退出时关闭由脚本启动的设备。不重置模拟器或用户应用。测试使用独立随机 service / wallet ID、公开测试密钥和非敏感数据，不连接节点。测试条目在正常和失败路径清理。

生成项目与构建产物位于忽略目录 `.tools/KeychainHostProject`、`.tools/KeychainHostDerivedData`；每次运行创建独立的 `.tools/keychain-host.*/Result.xcresult`。不修改用户 Xcode 的开发团队或证书。ad-hoc 签名与 `org.ont-sdk.tests.KeychainHost` 访问组只用于模拟器，不能据此声明真机 provisioning 已通过。

`check-keychain-result.py` 验证 xcresult 成功计数、零失败/跳过、8 个必需测试名称和 iOS Simulator 设备身份，并读取实际可执行文件的 `__TEXT,__entitlements`。模拟器权限存放在该 Mach-O section，`codesign --entitlements` 可能只显示空字典；不能单凭后者判断宿主是否有模拟权限。

只有所有检查通过才更新 `.tools/keychain-host-verified.json`。普通 `swift test` 的默认跳过和没有测试目标的产品 scheme 构建，均不能替代真实 Keychain 结果。

阶段 4 统一门禁使用 `ONT_STAGE4_HOSTED=1`。生成器额外复用八个交易测试/适配器源文件和原 Fixtures 文件夹，在同一 iOS App 宿主运行 20 个交易测试；`Stage4Bundle.swift` 仅为这个独立测试 bundle 提供资源查找，普通 SwiftPM 测试仍使用其自动生成的 Bundle.module。校验器在原 8 个测试之外强制检查全部 20 项成功和零跳过。扩展 OpenSSL 仍由主机测试及 iOS generic 构建验证，不把这些原生宿主测试算作扩展算法的模拟器运行证据。

```sh
bash Tools/verify-stage4.sh SIMULATOR_UDID
```

阶段 5 使用 `ONT_STAGE5_HOSTED=1`，同时包含阶段 4。生成器复用十个阶段 5 测试源、WalletTestStorage helper 和相同 fixtures，新增 27 个测试（合计 55）。脚本启动独立回环服务并将地址注入测试 scheme；只有这个测试宿主使用 HTTPTestHost-Info.plist 的 NSAllowsLocalNetworking，SDK 与用户应用的 Info.plist 不变，NSAllowsArbitraryLoads 未开启。校验器强制实际 URLSession 测试成功、零跳过，并核对宿主 ATS 与原 entitlement。

```sh
bash Tools/verify-stage5.sh SIMULATOR_UDID
```

此命令完整运行阶段 0–5，并只启动/停止自己的回环服务与本次启动的模拟器；不复制或销毁用户应用。结果与已验收范围见 docs/STAGE5-AUDIT.md。


阶段 6 完整门禁设置 `ONT_STAGE6_HOSTED=1` 并包含阶段 4/5。生成器额外复制八个独立测试源文件：ONTIDQueryTests、ONTIDOperationTests、ONTIDGroupTests、ONTIDServiceTests、ONTIDDocumentTests、GlobalParametersTests、NativeAdministrationTests、Base64Tests。继续使用原 Fixtures 目录，不复制测试期待到新实现。结果检查器强制新增 23 项及原 55 项全部实际通过，要求总计 78、零失败/跳过/预期失败/运行警告，并关联真实 UDID、签名权限和仅本地 ATS 配置。扩展 P224/SM2 由完整扩展包主机回归和 iOS generic 构建验证，不把该宿主当作扩展算法的真机运行证据。
