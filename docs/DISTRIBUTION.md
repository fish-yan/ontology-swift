# 源码分发与复现

交付单位是保留目录布局的一份源码树：根 `ont-sdk`，以及 `Packages/ont-crypto-extra`、`Packages/ont-layer2`。两个扩展的 `../..` 本地依赖指向根包；不要只复制某个扩展目录，也不要把仓库子目录当作独立 Git URL。当前没有配置远端或创建发布 tag，以下归档只用于本地审阅和复现。

应用可添加本地依赖，路径按自己的工程位置调整：

```swift
dependencies: [
    .package(path: "../ont-sdk"),
    .package(path: "../ont-sdk/Packages/ont-crypto-extra"),
    .package(path: "../ont-sdk/Packages/ont-layer2"),
]
```

常规只依赖根包的 `OntSDK` product；按需增加扩展包的 `OntCryptoExtra`、`OntLayer2` products。源码里分别 `import OntSDK`、`import OntCryptoExtra`、`import OntLayer2`。三份 Package.resolved 保持固定版本，首次解析需要联网或已有 SwiftPM 依赖缓存；OpenSSL XCFramework 不包含在源码归档中，由 SwiftPM 按固定校验值获取。

## 归档与检查

```sh
# 归档只收录 Git 索引中的路径，内容取当前工作树；先将新增交付文件加入索引。
python3 Tools/create-source-archive.py --output .tools/ont-sdk-source.tar.gz
bash Tools/verify-distribution.sh
```

归档顶层为 `ont-sdk/`，包含三个 Package、源码、词表资源、共享 fixtures、Go 导出/反验工具、Swift 示例、覆盖表、兼容差异、CI 配置和许可材料。排除 Git 元数据、.build/.tools/.swiftpm、生成的测试 App/结果、已下载依赖二进制及用户钱包。公开测试私钥属于固定互通向量，不可用于资产。

`SOURCE-MANIFEST.json` 记录每个交付文件的 SHA256、大小和权限，以及创建时 Git 基准提交；文件内容哈希表示实际快照，不把未提交工作树冒充发布 tag。压缩时间戳/归属归零，相同输入产生相同字节归档。校验脚本比较两次归档，安全解包后核对全部文件和权限，解析三份 manifest，并在独立 scratch 目录编译三个示例 target；仅复用依赖缓存，不复用原工程编译产物。示例只编译，不访问钱包或广播。

归档中的 Go 反验工具仍要求同级存在固定的 `ontology-go-sdk` 源码（7be3a87f67896f1f18a0c404107896d244d00f4a）和 Go 1.23+。运行完整 iOS 门禁还需本机 Xcode、可用模拟器、固定 xcodeproj 1.25.1 与测试宿主权限；源码解包构建本身不等于模拟器、iOS16 或真机验收。

## 来源与二进制材料

`ThirdParty/MATERIALS.json` 索引 16 份原始许可/署名材料及 SHA256，包括根 LGPL/GPL 文本引用、Go 对照来源、BigInt、CryptoSwift、swift-secp256k1/vendor、OpenSSL-Package/OpenSSL、RIPEMD160、BIP39 词表和 IAVL。CryptoSwift 要求的 acknowledgment 保留于根 NOTICE；原文不改写。Go SDK 固定提交没有独立 LICENSE 文件，保留其 account.go 的完整开头许可注释，完整 LGPL 文本另存根目录。

```sh
python3 Tools/check-distribution-materials.py
# 材料整理环境中，MATERIALS.json 各 upstreamLocalPath 均存在时逐份比较；不自动下载：
python3 Tools/check-distribution-materials.py --upstreams
# 对本地官方 OpenSSL ZIP 核对校验值、iOS 切片、上游版本及声明的资源元数据：
python3 Tools/check-distribution-materials.py --openssl-zip PATH_TO_ZIP
```

OpenSSL-Package 版本为 3.6.5000，框架头报告上游 OpenSSL 3.6.5，两者不是相同版本字段。ZIP 校验固定为 `f50188506490c643715489217d32e458d06cee5579399ff616f0ce2038169fea`。二进制 iOS device/simulator 切片的 MinimumOSVersion 与 PrivacyInfo.xcprivacy 是上游声明，本检查记录其内容，不从声明推断实际 iOS16 运行或应用级隐私验收。系统 CryptoKit/Foundation/Security 不被复制进归档。源码材料、编译、设备运行及最终发布是分别记录的证据。
