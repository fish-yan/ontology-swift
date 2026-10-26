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
