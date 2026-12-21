# Miro 拼音

面向 Windows x64 的 Rime 拼音方案与设置工具。输入引擎是小狼毫；系统输入法列表中显示“小狼毫”。全拼、简拼、中英混输、候选排序和学习均在本机处理。

## 1.5.0 正式版

[下载 Windows x64 版 MiroPinyin.exe](https://github.com/Misakamiro/MiroPinyin/releases/latest/download/MiroPinyin.exe) · [发布说明](https://github.com/Misakamiro/MiroPinyin/releases/tag/v1.5.0)

新增[个人词库导入](docs/user-dictionaries.md)。在「词库管理」上方点击「导入词库」，预览后添加，最后应用设置。可用[示例 CSV](docs/miro-example.csv)试用。

逐词确认时，候选排序会参考刚打出的词。例如先打出「从」「备份」，再输入 `huifu`，优先考虑「恢复」；「邮件」「请」「尽快」后则优先考虑「回复」。开启「记住纠错选择」后，同一输入框可以记住不同的短词搭配。见[使用指南](docs/guide.md)和[测试对照](docs/tests.md)。

智能模式从启用的本地词库生成拼音索引，支持近音、漏键、相邻键和换序建议。增强候选窗可点按尚未确认的拼音，局部选字或重新输入，再确认整句。「更新」页分别管理程序和词库。首次使用请先应用设置；替换系统候选窗组件还需要重启。

水杉 8.2 MB 重排模型为可选实验功能，默认不启用。详见[智能输入](docs/smart-input.md)、[模型与许可](docs/model-notice.md)和[验证范围](docs/tests.md)。

统一发行文件为 `MiroPinyin.exe`。Rust/Tauri 设置窗口与 .NET 管理器通过本机管道交换设置。候选窗有固定预览和布局、字体、配色、交互四个标签，也可编辑三份 Rime 自定义 YAML。浏览器和单独运行的界面预览仅使用示例状态。正式版以 Releases 为准。

1. 已有小狼毫时直接管理；首次使用可保存内置官方安装程序，运行后点击重新检测。详见[使用说明](docs/guide.md)。
2. 选择输入方案、词库和候选窗口，应用设置。首次启用智能模式需要下载约 366 MiB 的万象语言模型。
3. 在 Windows 中切换到小狼毫，使用 F4 选择雾凇拼音。更换原生增强组件后重启电脑。

[版本记录](CHANGELOG.md) · [构建与发布](docs/build.md) · [验证记录](docs/tests.md) · [本地界面预览入口](desktop/ui/index.html)

本项目使用 [小狼毫](https://github.com/rime/weasel/tree/0.17.4)、[雾凇拼音](https://github.com/iDvel/rime-ice)、[万象模型](https://github.com/amzxyz/RIME-LMDG) 和 Rose 拼音索引。小狼毫及其修改部分见 [GPL-3.0 许可](work/miro/resources/COPYING)。模型由用户在本机按需下载。
