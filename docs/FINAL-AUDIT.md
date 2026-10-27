# 最终一致性审计（进行中）

目标仍是全部 Go SDK 能力迁移并核对一致性。770/770 声明映射和提交 86d860e 的阶段 0–9 技术门禁已经存在，但不能单独完成最终验收。

| 要求 | 当前证据 | 状态与缺口 |
| --- | --- | --- |
| 三个 Package、短名称与单向扩展依赖 | manifests、锁文件、check-package-locks.py | 已核对；示例仅添加非发布 targets |
| Swift tools 6.1 / Swift 6 / iOS 16 声明 | 三份 manifest 检查；当前 Swift 6.4 编译 | 实际 Swift 6.1 配套环境与 iOS 16 运行仍未通过验证 |
| 全部公开声明 | 固定 Go 7be3a87 AST 清单 770 项及覆盖引用 | 映射存在，最终行为/字段复核不能仅按名字推断 |
| 公开与嵌入字段 | go-source-audit.json：255 项、文件/行/类型/tag | 清单已完成，逐字段 Swift 表达与行为证据审核仍待完成；外部别名如 ProtectedKey/IAVL 还需结合既有专门审计 |
| 原 Go 测试数据/场景 | 46 项 AST 与 go-test-scenarios.json，对应 fixtures/真实测试名 | 已记录分类和边界；原测试包 init 打开 wallet.dat，未执行原完整套件；未冒充原链上结果或百万随机循环通过 |
| 固定原始数据复用 | Go 原证明四个 hex、HD 固定短语/私钥、凭证静态样例、原 native 与六个 Java 脚本 | 已进入共享 fixtures，新增脚本专项反验通过；继续按场景表核对，不以同名 API 代替数据 |
| 可编译 Swift 示例 | 三个 target、macOS 与 iOS16 simulator deployment 共六次编译 | 当前编译通过；未自动执行网络/钱包/广播 |
| 密钥/钱包/交易/网络/凭证/证明 | 各阶段 Go 双向向量及 86d860e 的全量技术记录 | 保留此前通过范围；新增源码后最终全量门禁仍要重跑 |
| 分发与来源许可 | LICENSE/NOTICE、依赖清单与局部第三方许可 | 最终可分发文件与二进制材料清单仍待审核 |
| 发布环境 | 当前 Xcode；仅 iOS27.0/27.1 simulator，已发现一台可用 iOS18.6.2 真机 | 真机实际 Keychain/签名/网络冒烟尚未运行，实际 iOS16 与 Swift6.1 环境仍未验证；无 Git remote，远端 CI 未运行 |

`Tools/verify-source-audit.sh` 是只读追溯门禁：重建原 AST、比较源哈希和 46 个身份、检查 fixture/测试引用以及六段原始脚本。它不会替代原节点测试、语义审计、发布验收或标记整体目标完成。

下一步逐项审核 255 个字段，处理发现的实现或证据缺口，核对分发与发布要求，再以最终快照运行完整门禁。当前目标保持 active。
