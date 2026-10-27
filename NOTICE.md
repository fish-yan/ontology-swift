# 来源与许可

本迁移工程对照 ontio/ontology-go-sdk 7be3a87 及锁定的 ontology/ontology-crypto。Go 源文件声明 LGPL-3.0-or-later；本仓库保留相应许可文本和原作者归属。来源记录在 fixtures 和 docs 中。

第三方依赖保留各自 LICENSE/NOTICE：BigInt、CryptoSwift、swift-secp256k1、OpenSSL。发布前按实际锁定版本整理分发材料。

用户提供的旧 OntSwift 参考仅复用测试向量并记录来源，没有复制其自定义曲线实现。

OntLayer2 的最小范围证明哈希/遍历适配 Tendermint IAVL v0.14.0（Copyright 2015 Tendermint，Apache-2.0），来源为 proof.go、proof_path.go、proof_range.go；仅移植验证逻辑，未包含数据库或可变树。许可原文位于 `Packages/ont-layer2/ThirdParty/IAVL/LICENSE`。
