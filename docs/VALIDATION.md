# 阶段 0 验证记录（2026-10-26）

状态：**基础实现和探针已落地，阶段 0 尚未验收；阶段 1–9 未开始。**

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
3. Swift 6.1 实际编译、iOS 16 模拟器运行与真机验证尚未执行。CI 已配置 Xcode 16.4 / 最新稳定 Xcode，但未在远端触发或声称通过。
4. 全部业务 API 尚未实现。阶段 0 通过后才进入阶段 1。

网络恢复后的正式门禁：

```sh
bash Tools/verify-stage0.sh
```

Go fixtures 显式重新导出：`bash Tools/export-fixtures.sh`。签名具有随机性，重新导出后须审阅差异，不在正常验证中重写 fixtures。
