# Miro 拼音本地重排组件

水杉 `metasequoiaime/chinese-ime-lm` 的 `rerank-v2`、`rerank-6x256.ort` 和配套词表，Apache-2.0。权重及训练语料署名见同目录 `rerank-6x256.model.json`。保留权重原始字节；Miro 使用独立 Rust 调用层。算法参考水杉 `msime` 的前缀缓存与增量打分设计。小狼毫的修改部分继续遵循 GPL-3.0。

ONNX Runtime CPU 1.32.0，Microsoft，MIT，许可证和第三方声明见 `LICENSE`、`ThirdPartyNotices.txt`。Rust 绑定 `ort` 2.0.0-rc.15 与 RustCrypto `sha2` 使用 Apache-2.0 许可选项。依赖版本锁定于 `work/miro/engine/Cargo.lock`。整句模型 `chinese-ime-lm` 仅用于离线对照。

模型来源：https://github.com/metasequoiaime/chinese-ime-lm/releases/tag/rerank-v2

评测语料：https://github.com/metasequoiaime/chinese-ime-lm/tree/0b36d3fcdf524fc3388e7713839ec4530ad1304e/eval/sentences-ctx-v1 。按测试脚本下载，不随安装包分发。
