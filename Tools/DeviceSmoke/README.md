# 独立真机冒烟工具

此工具不属于第四个发布 Package。App 通过根目录的 `OntSDK` product 测试真实 Keychain、三种原生签名和受控 HTTP 请求，只使用既有 Go fixtures 的公开测试密钥。当前交付是工具准备；未取得真实设备报告前，不计入真机通过。

生成器需要 Ruby `xcodeproj` 1.25.1，使用当前 Xcode 自带工具链，Swift 6 完整并发检查，App deployment target iOS16：

```sh
ruby Tools/DeviceSmoke/generate.rb .tools/DeviceSmokeProject
xcodebuild -project .tools/DeviceSmokeProject/DeviceSmoke.xcodeproj \
  -scheme DeviceSmoke -configuration Debug -destination generic/platform=iOS \
  -derivedDataPath .tools/DeviceSmokeDerivedData CODE_SIGNING_ALLOWED=NO build
```

生成目录必须不存在。默认仅生成和构建无签名 App，不连接设备或修改开发者账户。真机执行需先为独立随机 Bundle ID 配置有效签名，不可复用现有钱包的 Bundle ID。创建或更新开发者账户签名资源需要用户明确授权；本工具不自动执行该操作。

每次运行生成全新的 32 位小写十六进制 `runID`，对应 Keychain service `org.ontsdk.device-smoke.<runID>`。用相同 runID 分两次独立启动 App，先 `create`，终止进程，再 `verify`。通过启动环境传入：

| 环境变量 | 值 |
|---|---|
| `ONT_SMOKE_RUN_ID` | 本次唯一 runID |
| `ONT_SMOKE_PHASE` | `create` 或 `verify` |
| `ONT_SMOKE_ENDPOINT` | verify 阶段使用 peer 返回的 URL |

`create` 验证错误密码及超大快照写入失败不改变数据，修改密码和元数据后保存 revision 2。`verify` 在新进程读取相同快照，检查 `WhenUnlockedThisDeviceOnly` 和关闭同步，验证 P256、secp256k1、Ed25519 签名，执行一次 `getversion`，删除本次测试钱包并确认不存在。报告保存于本 App 的 Documents/create.json 和 verify.json。失败报告也必须保留。若创建后未完成 verify，只清理该 runID 对应的测试条目；不重置设备或删除其他 App。

固定响应 peer 只接受一个正确路径的 `getversion`，不转发到任何链上节点。显式绑定 Mac 的私有局域网 IPv4 地址；loopback 仅可用于工具自检。目录必须不存在，180 秒无请求自动失败退出：

```sh
python3 Tools/DeviceSmoke/peer.py --bind PRIVATE_LAN_IPV4 \
  --run-id RUN_ID --output .tools/device-peer-RUN_ID
```

endpoint.json 提供 URL，request.json 保存实际接受的请求。App 的 HTTP 及本地网络权限仅用于本测试宿主，生产 SDK 配置不变。

从 App container 导出两份报告并保留真实设备 OS/UDID、签名、两次启动/终止和复制命令的原始记录后，使用独立 Go 工具反验：

```sh
Tools/go-env.sh -C Tools/GoFixtures test -mod=readonly -v ./devicesmoke
Tools/go-env.sh -C Tools/GoFixtures run -mod=readonly ./devicesmoke \
  -create /absolute/path/create.json -verify /absolute/path/verify.json \
  -peer /absolute/path/request.json
```

Go 反验绑定 runID、两阶段、快照、固定公钥、签名方案、消息和 peer 请求，并按 Go 钱包格式解密后核对地址及私钥。其单元测试使用合成报告，不能证明 App 在真机执行；即使反验成功也仍需独立核对设备执行来源。公开测试口令与低成本 scrypt 参数仅限本工具，不能用于实际钱包。

可先进行模拟器预演，使用本机 ad-hoc 签名和专用访问组，无需开发者账户：

```sh
xcodebuild -project .tools/DeviceSmokeProject/DeviceSmoke.xcodeproj \
  -scheme DeviceSmoke -configuration Debug -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath .tools/DeviceSmokeSimDerivedData \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- \
  CODE_SIGN_ENTITLEMENTS="$PWD/Tools/DeviceSmoke/Simulator.entitlements" build
```

`Simulator.entitlements` 只供模拟器；真机需有效开发 profile 和实际 App ID 对应的访问组。预演同样分两次启动，用 `simctl launch` 的 `SIMCTL_CHILD_` 环境变量传递上述配置，peer 绑定 127.0.0.1。导出两份原始报告后调用相同 Go 反验器，保留模拟器身份并明确标注“模拟器”，不得算作真机。完成后清理本次测试 App，并恢复由测试启动的模拟器状态。

Keychain 原始常量 `aku` 对应 `WhenUnlockedThisDeviceOnly`；`akpu` 是不同的 passcode-only 策略。App 使用 Security 常量检查，Go 反验器核对 `aku`。真机本地网络权限被系统拒绝时，整轮报告失败；允许该测试 App 的本地网络访问后，使用新 runID 重跑，不覆盖失败记录，也不跳过网络断言。
