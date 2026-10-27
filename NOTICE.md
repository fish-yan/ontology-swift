# 来源与许可

本迁移工程对照 ontio/ontology-go-sdk 7be3a87 及锁定的 ontology/ontology-crypto。Go 源文件声明 LGPL-3.0-or-later；本仓库保留相应许可文本和原作者归属。来源记录在 fixtures 和 docs 中。

第三方依赖的完整 LICENSE/NOTICE 已按锁定版本保留于 `ThirdParty`，来源、用途与 SHA256 见 `ThirdParty/MATERIALS.json`；现有 RIPEMD160、BIP39 词表和 IAVL 文本随各自源码保留。根 `LICENSE` 是 LGPLv3，`COPYING-GPL-3.0.txt` 保留其引用的完整 GPLv3 文本。

This product includes software developed by the "Marcin Krzyzanowski" (http://krzyzanowskim.com/).

BigInt 的 MIT 文本、swift-secp256k1 及 vendor 文本、CryptoSwift 的上游署名条款均保持原文。当前主包仅链接 swift-secp256k1 的 `libsecp256k1` product；保留其 ZKP/SwiftCrypto 文本表示依赖仓库来源，不表示这些额外 products 已链接。OpenSSL-Package 3.6.5000 的二进制头报告 OpenSSL 3.6.5；两者的 Apache-2.0 文本分别保留。OpenSSL 二进制由 SwiftPM 按固定 URL/校验值获取，不复制进 SDK 源码归档。

用户提供的旧 OntSwift 参考仅复用测试向量并记录来源，没有复制其自定义曲线实现。

OntLayer2 的最小范围证明哈希/遍历适配 Tendermint IAVL v0.14.0（Copyright 2015 Tendermint，Apache-2.0），来源为 proof.go、proof_path.go、proof_range.go；仅移植验证逻辑，未包含数据库或可变树。许可原文位于 `Packages/ont-layer2/ThirdParty/IAVL/LICENSE`。
