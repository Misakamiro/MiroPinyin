# Miro 拼音本地重排组件

## 分发与启用

从 1.5.0 正式版起，Windows x64 发行包内的增强组件包含水杉按键重排模型及 CPU 运行库。本说明随构建复制为 `NOTICE.md`，以下同目录文件名均相对于 `miro-lm` 目录。

1.5.0 的组件位于小狼毫程序目录下，水杉重排默认关闭。1.6.0 独立版的组件位于 Miro 拼音程序目录的 `miro-lm` 下，智能模式默认启用本地重排，保留配置中明确设置的 `"miro/neural": false`。轻量模式不加载模型。模型文件缺失或校验失败时沿用原候选顺序。

万象 `wanxiang-lts-zh-hans.gram` 是智能模式按需下载的基础语言模型，来自[万象数据仓库的 LTS 发布页](https://github.com/amzxyz/rime-wanxiang-data/releases/tag/LTS)。v1.6.2 校验简体 `.gram` 文件的大小和 SHA-256，兼容已核验的两个版本。已有可用模型会继续使用。请勿将 `.dlm` 或繁体模型改名使用。

## 模型与运行库

水杉 `metasequoiaime/chinese-ime-lm` 的 `rerank-v2`、`rerank-6x256.ort` 和配套词表，Apache-2.0。权重及训练语料署名见同目录 `rerank-6x256.model.json`。保留权重原始字节；Miro 使用独立 Rust 调用层。算法参考水杉 `msime` 的前缀缓存与增量打分设计。小狼毫的修改部分继续遵循 GPL-3.0。

ONNX Runtime CPU 1.32.0，Microsoft，MIT，许可证和第三方声明见 `LICENSE`、`ThirdPartyNotices.txt`。Rust 绑定 `ort` 2.0.0-rc.15 与 RustCrypto `sha2` 使用 Apache-2.0 许可选项。依赖版本锁定于 `work/miro/engine/Cargo.lock`。整句模型 `chinese-ime-lm` 仅用于离线对照。

模型来源：[水杉 rerank-v2 发布页](https://github.com/metasequoiaime/chinese-ime-lm/releases/tag/rerank-v2)。随包提供 `rerank-6x256.ort`（8,220,336 字节）、`rerank-6x256.vocab.json`、`rerank-6x256.model.json` 和 `Apache-2.0.txt`。权重 SHA-256 为 `e036febfb8f7bdf941f1637be127ff539ea95b937a4c2a27f4c6ab897138fc6c`。构建脚本同时核对词表、模型元数据和 CPU 运行库的摘要。

评测语料：[固定版本的 sentences-ctx-v1](https://github.com/metasequoiaime/chinese-ime-lm/tree/0b36d3fcdf524fc3388e7713839ec4530ad1304e/eval/sentences-ctx-v1)。按测试脚本下载，不随安装包分发。独立候选池打分结果不代表启用后的实际首选率。
