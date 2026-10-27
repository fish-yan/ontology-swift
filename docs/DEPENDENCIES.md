# 依赖与原语来源

所有包保持 Swift tools 6.1、Swift 6 语言模式、iOS 16 最低声明。完整版本、Git revision 和二进制校验值见 `baseline.json`；每个包的 `Package.resolved` 均由 `check-package-locks.py` 检查。

| 来源 | 固定版本 | 用途 |
|---|---|---|
| [attaswift/BigInt](https://github.com/attaswift/BigInt) | 6.0.1 | 协议大整数、无损数值与 Base58 |
| [CryptoSwift](https://github.com/krzyzanowskim/CryptoSwift) | 1.10.0 | SHA224、SHA3、Keccak、scrypt/PBKDF2 原语 |
| [swift-secp256k1](https://github.com/21-DOT-DEV/swift-secp256k1) | 0.23.2 | secp256k1 与 Ethereum；生产桥接使用同一版本公开 `libsecp256k1` product |
| CryptoKit | 系统框架 | P256/P384/P521、Ed25519 和 SHA2；最低系统保持 iOS 16 |
| [OpenSSL-Package](https://github.com/krzyzanowskim/OpenSSL-Package) | 3.6.5000 | 可选 `OntCryptoExtra`，P224/SM2、SM3、摘要互验及 P256 公开 HD 点运算 |
| [Bitcoin Core](https://github.com/bitcoin/bitcoin/tree/v28.0/src/crypto) | v28.0，`110183746150428e6385880c79f8c5733b1361ba` | 主包 RIPEMD160 的最小源码子集 |
| [go-bip39 英语词表](https://github.com/tyler-smith/go-bip39/tree/dbb3b84ba2ef) | SDK 锁定的 `v1.0.1-0.20181017060643-dbb3b84ba2ef` | 仅提取英语词表数据及 MIT 许可证；不移植 Go 加密实现 |
| [Tendermint IAVL](https://github.com/tendermint/iavl/tree/v0.14.0) | v0.14.0 | 可选 OntLayer2 的最小证明验证逻辑适配；不引入数据库或 Go 运行时，SHA256 复用主包 |

## RIPEMD160 子集

CryptoKit 与目前锁定的 CryptoSwift 不提供 RIPEMD160。主包的普通/多签地址需要该原语，因此选择复用 Bitcoin Core 发布源码，而不让主包反向依赖 OpenSSL 扩展，也不引入另一套 secp256k1 或完整 Bitcoin SDK。

`Sources/CRIPEMD160/vendor` 只包含六个原始文件：RIPEMD160 `.cpp`/`.h`、`crypto/common.h`、`compat/endian.h`、`compat/byteswap.h` 和 MIT `COPYING`。算法与这些头文件均未修改。`UPSTREAM.json` 及 `baseline.json` 固定每个文件 SHA256；`Tools/check-vendored.py` 检查来源、完整文件集合和校验值，阶段 0 回归与 CI 自动运行。将来更新应作为独立依赖变更复核。

自有 `hash.cpp` 仅桥接输入/输出缓冲区并调用上游 hasher，局部栈对象按调用创建。目标使用 C++20，编译时将上游类名映射为 `OntBitcoinRIPEMD160`，避免与宿主其他 Bitcoin Core 子集的符号重名；该映射不改动算法源文件。Swift API 与并发边界不暴露 C++ 类型，不需要 Swift C++ interoperability。通过 Go 的块边界、百万字节及地址向量验证；当前 Xcode 的两种 iOS Simulator 架构构建另见 `VALIDATION.md`。

许可证以各上游仓库和随包文件为准；不以本文件替代第三方许可证。

`Sources/OntCrypto/Wordlist` 固定英语词表数据和许可证的 SHA256，同样由 `check-vendored.py` 验证。SwiftPM 只将 `english.txt` 作为 OntCrypto 资源；首次载入时再次验证摘要、2048 个唯一单词及索引。BIP39/HD 的摘要、HMAC、PBKDF2 和公钥运算使用上表成熟原语，未新增浮动分支或加密依赖。

## 仅开发测试使用

Keychain 测试宿主项目由本机已安装的 CocoaPods `xcodeproj` 1.25.1 生成（Ruby gem，SDK 不链接该依赖）。版本在生成脚本和 CI 安装步骤中固定。生成的 Xcode 项目、ad-hoc 签名 App、xcresult 仅位于忽略目录 `.tools`。宿主 App 和 SDK 维持 iOS 16，测试 bundle 的最低版本匹配当前 Xcode 自带 XCTest/Testing（本机为 17）；这不替代 SDK 的 iOS 16 运行验收。

IAVL 来源文件 SHA256 与 Apache-2.0 全文位于 `Packages/ont-layer2/ThirdParty/IAVL`。`verify-layer2-proof.sh` 以锁定 Go 模块核对来源，测试树仅存在于 Go 向量导出器中；Swift 只解析、重编码及验证证明。
