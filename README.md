# Miro 拼音

面向 Windows x64 的 Rime 拼音方案与设置工具。输入引擎是小狼毫；系统输入法列表中显示“小狼毫”。全拼、简拼、中英混输、候选排序和学习均在本机处理。

## 1.4 开发版

统一发行文件为 `MiroPinyin.exe`。当前可用的管理器采用 WPF；Rust/Tauri 设置窗口处于预览阶段，预览只使用示例状态。正式版以 Releases 为准。

1. 已安装小狼毫时直接启动管理器。首次安装和升级请查看[使用说明](docs/guide.md)。
2. 选择输入方案、词库和候选窗口，应用设置。首次启用智能模式需要下载约 366 MiB 的万象语言模型。
3. 在 Windows 中切换到小狼毫，使用 F4 选择雾凇拼音。更换原生增强组件后重启电脑。

[版本记录](CHANGELOG.md) · [构建与发布](docs/build.md) · [验证记录](docs/tests.md) · [本地界面预览入口](desktop/ui/index.html)

本项目使用 [小狼毫](https://github.com/rime/weasel/tree/0.17.4)、[雾凇拼音](https://github.com/iDvel/rime-ice)、[万象模型](https://github.com/amzxyz/RIME-LMDG) 和 Rose 拼音索引。小狼毫及其修改部分见 [GPL-3.0 许可](work/miro/resources/COPYING)。模型由用户在本机按需下载。
