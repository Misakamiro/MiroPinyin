# Miro 拼音

Miro 拼音是基于 Rime 的 **Windows x64 中文输入法**。你可以打一个字、一个词或一小段就按空格确认。接着打下一段时，智能模式会结合刚才选中的文字调整候选顺序。

**[下载 Windows 安装包 · MiroPinyin-Setup.exe](https://github.com/Misakamiro/MiroPinyin/releases/latest/download/MiroPinyin-Setup.exe)** · [发布说明](https://github.com/Misakamiro/MiroPinyin/releases/latest) · [安装与恢复](docs/independent-preview.md#用户升级路径) · [文件校验](#下载校验) · [版本记录](CHANGELOG.md)

**v1.6.4 标准安装与平滑更新。** 新增中文 Setup 安装向导、开始菜单与正常卸载入口，升级不需要常规重启电脑；新版服务兼容经验证的旧输入组件，前台更新若需等待会显示明确状态和重试入口。[详细变更](docs/releases/v1.6.4.md)。

安装包自带输入引擎、单行候选框和 32 位、64 位输入组件。Windows 输入法列表里显示「Miro 拼音」，无需另装小狼毫。今后引擎和候选框随 Miro 一起更新。

## 安装与升级

| 你正在使用的版本 | 操作 |
| --- | --- |
| 首次安装 | 下载并打开 `MiroPinyin-Setup.exe`，按向导操作，选择是否启用智能模式，并按提示授予 Windows 管理员权限。设置中心需要 WebView2。 |
| v1.5.0 及更早的版本 | 保存设置和个人短语、完成正在输入的拼音，关闭旧设置中心，保留原小狼毫和用户目录，运行 Setup 完成迁移。 |
| v1.6.0 至 v1.6.3 正式版或测试版 | 建议运行一次最新 Setup，转换成带开始菜单和卸载入口的标准安装形式，保留原有配置与词库。之后可直接在「更新 → 软件更新 → 检查更新」操作。也可以先通过旧版的内置更新升级；旧版如出现 403，请直接下载 Setup。 |

**正常升级不需要重启电脑。** 保存工作、确认或取消正在输入的拼音即可。针对已验证的旧 IPC 组件，新版服务兼容普通输入；新客户端专有功能在这些应用自然重新打开时生效。若遇到正在组字或未知不兼容组件，设置中心会提示具体等待原因，保留已校验下载并开放重试入口，不会强制结束应用。

从历史版本的更新页升级仍由旧管理器负责退出。v1.6.0 的旧管理器退出问题已在在线复测中重现；若遇到临时文件提示，或旧设置中心未能退出，请先关闭旧设置中心、改用新版 Setup。v1.6.2 到 v1.6.4 的真实在线更新已完整通过。遇到签名或文件校验失败，不要继续安装，请重新下载并[核对文件](#下载校验)。

安装完成后按 **Win + 空格** 选择「Miro 拼音」。默认使用雾凇拼音，在记事本输入 `nihao`，按空格确认「你好」。设置中心可以关闭。

- **智能模式**会在本机分析读音和前文，启用后默认使用水杉重排。新安装可在 Setup 中选择，已有设置会保留。首次使用时可能需要下载约 366 MiB 的万象模型。已有模型通过校验后可以复用。
- **轻量模式**保留全拼、简拼和个人词库。在「概览」关闭「智能模式」即可使用。
- **软件更新**默认每天检查一次，电脑空闲时下载并校验，确认后安装。也可以打开「更新 → 软件更新 → 检查更新」。已打开的应用可继续使用兼容的旧输入组件，重新打开应用即可使用新版客户端功能。公共词库可单独设置更新周期。

### 卸载与数据保留

在 Windows「设置 → 应用 → 已安装的应用」卸载 Miro 拼音。卸载默认保留用户配置、个人词库和学习记录，并停用当前用户的输入法入口、启动与更新任务；其他账户或仍加载的共享组件不会被强行删除。重新安装可恢复保留的数据。

### 原来的小狼毫怎么办

迁移会保留旧版数据，在独立目录准备配置、词库、个人短语和学习记录。安装成功后默认停用当前用户的小狼毫入口和可识别的旧后台。全机启动项需要另行确认。

需要切回时，打开「备份与帮助 → 恢复小狼毫」。独立版新增的词频不会合回旧词库。若旧词库任务未能停用，可在「更新」中选择「修复更新任务」。[数据位置与中断恢复](docs/independent-preview.md#安装位置和恢复) · [v1.5.0 使用指南](docs/guide.md)

## 手动安装万象模型

万象的同名 LTS 文件发生过更新。**遇到「万象模型校验失败」时，请先升级到 v1.6.2 或更新版本**，在「概览」重新开启「雾凇拼音」和「智能模式」，再点「应用设置」。旧版可能已清理校验失败的下载，首次重试需要联网。已有有效模型无需更换。

如果自动下载不方便，可以按以下步骤手动安装。

1. 先用轻量模式安装 Miro 拼音。已安装的用户可直接从下一步开始。
2. 从[万象官方 LTS 发布页](https://github.com/amzxyz/rime-wanxiang-data/releases/tag/LTS)下载简体文件 [wanxiang-lts-zh-hans.gram](https://github.com/amzxyz/rime-wanxiang-data/releases/download/LTS/wanxiang-lts-zh-hans.gram)。请勿使用 `.dlm`、繁体版或压缩包。
3. 在下载目录打开 PowerShell，运行下方命令，核对文件的 SHA-256。
4. 按 **Win + R**，输入 `%APPDATA%\MiroPinyin\data` 并回车。将通过校验的文件按原名复制到这个目录。已有同名文件时请先核对它，符合下表就直接复用，避免覆盖。
5. 打开「概览」，开启「雾凇拼音」和「智能模式」并点击「应用设置」。程序会再次校验文件并部署。

```powershell
Get-FileHash -Algorithm SHA256 -LiteralPath .\wanxiang-lts-zh-hans.gram
```

| v1.6.2 及以上已核验的简体模型 | 字节数 | SHA-256 |
| --- | ---: | --- |
| 上游于 2026 年 12 月 22 日更新 | 383,997,996 | `f524299e34277883f36068ec2cd036bac91d16656c39f66279c91408aa0a742b` |
| 旧版可继续复用 | 383,924,268 | `8faf066988a00fdd31e0d80f231e0b8db8ea78f3412b3214c700fd3ebb53af0e` |

摘要不匹配时请勿安装该文件。可先使用轻量模式，检查是否有新版 Miro 拼音。如果官方文件已再次更新，可在 [GitHub Issues](https://github.com/Misakamiro/MiroPinyin/issues) 提供文件大小和 SHA-256，无需上传用户目录或词库。

## 试试分段输入

下表的 `｜` 表示已经按空格或数字确认了一段。相同的拼音接在不同的文字后面，候选顺序也会不同。

| 已经确认 | 接着输入 | 可以得到 |
| --- | --- | --- |
| 从｜备份 | `huifu` | 恢复 |
| 邮件｜请｜尽快 | `huifu` | 回复 |
| 附近｜有｜哪些 | `jing` | 「景」。按空格只上屏这一个字，接着可以打 `dian` |
| 拼音 | `shuru` | 输入法，同时保留「输入」 |
| 自己｜得了 | `tongfe` | 痛风，选中后用完整段拼音 |
| 请｜开窗 | `tongfe` | 通风，选中后用完整段拼音 |

**全拼中间也能夹简拼。** 连打 `zhaozhemchongzhixiaqu`，其中的 `m` 代替「么」。在「设备」之后更倾向「照这么重置下去」，在「余额」之后更倾向「照这么充值下去」。两个说法都可能出现在首页。实际排序还会受到词库、个人选择和应用支持情况影响。

- **纠错和省尾**会考虑漏键、重复键、邻键和换序。例如 `jiuddianma` 可以找到「酒店吗」。正常分段仍然有效，输入 `nihaoma` 选「你好」后可以接着选「吗」。[短词纠错](docs/independent-preview.md#短词纠错)
- **连续联想**会随下一段拼音筛选。确认「输入法」后再打 `s`、`sh`，首页仍有机会选「设置」。继续打到 `she`，证据充分时才会升到第一。[连续联想](docs/independent-preview.md#连续联想)
- **个人偏好**会影响排序。手动置顶和同一语境下的明确改选优先。开启「记住纠错选择」后，同一输入框里改选一次，再遇到相同前文和拼音就可以优先显示。普通收藏在语境明确时可以让位。[单字排序](docs/independent-preview.md#单字和跨段判断) · [混拼整句](docs/independent-preview.md#全拼和简拼混合输入)

## 设置与隐私

- 「候选窗口」可调整字体、颜色、布局和交互。横排保留单行候选、翻页和爱心收藏。开启中英文状态提示后，主动切换语言才显示「中／英」。
- 「词库管理」支持 TXT、CSV、TSV、Excel、Rime 和常见搜狗 SCEL 词库。预览后可以调整优先级、置顶词条，最后点击「应用设置」。[导入指南](docs/user-dictionaries.md) · [示例 CSV](docs/miro-example.csv)
- 「配置编辑器」可直接编辑 `weasel`、`default` 和 `rime_ice` 的自定义 YAML。个人短语需要单独保存。
- 「学习记录」可按拼音、词语或「前词 → 后词」搜索，支持单条忘记和全部清除。相邻两段各限 1～4 个汉字，累计确认至少三次且后词至少主动改选过一次，才会保存为长期搭配。[学习规则](docs/independent-preview.md#常用搭配)
- 解析、排序和个人学习在本机完成。只在可确认的普通输入框中临时核对光标前刚提交的文字。密码框、其他敏感字段和类型未知的输入框禁用这项核对。Miro 的额外语境学习在输入组件确认宿主实际写入后才发布；librime 自身的词频学习不属于该确认协议。个人词库、学习记录、索引和备份请留在本机。[前文核对与纠错学习](docs/independent-preview.md#分段输入)

## 下载校验

从[正式版发布页](https://github.com/Misakamiro/MiroPinyin/releases/latest)下载同一版本的 `MiroPinyin-Setup.exe` 与 [SHA256SUMS.txt](https://github.com/Misakamiro/MiroPinyin/releases/latest/download/SHA256SUMS.txt)。下载目录打开 PowerShell，执行以下命令并核对该版本摘要文件：

```powershell
Get-FileHash -Algorithm SHA256 .\MiroPinyin-Setup.exe
```

v1.6.4 正式发布文件：

| 文件 | 字节数 | SHA-256 |
| --- | ---: | --- |
| MiroPinyin-Setup.exe | 113,433,339 | `df16fc5c1fa5409f18a474cd584bf2e9c9a375ab501d4554cece92faf8a1ce30` |
| MiroPinyin.exe | 124,714,949 | `355c23bfea10f2d312ef965d208a227259c355b19263eb725cc76047fa5e6bc9` |

`MiroPinyin.exe` 是内置软件更新兼容附件，普通用户不需要另行下载。两个文件的 SHA-256 均收录在 `SHA256SUMS.txt`，大小与摘要同时记录在签名的 `release.json` 中。更新器使用 `release.sig` 验证 `release.json` 再核对更新程序。分支构建是测试版，摘要与正式版不同；更新清单签名不等同于 Windows Authenticode 文件签名。

## 开发与验证

Windows 输入组件基于[小狼毫 0.18.0 补丁](work/miro/ci/weasel-0.18.0.patch)和 librime 1.18.0。设置中心使用 Rust 和 Tauri，通过本机管道连接 .NET 管理器。

[构建与发布](docs/build.md) · [回归与性能测试](docs/tests.md) · [Setup 与平滑更新](docs/setup-and-update.md) · [模型评分时限](docs/independent-preview.md#水杉评分超时后如何恢复) · [模型和许可](docs/model-notice.md)

项目使用 [Rime](https://github.com/rime/librime)、[小狼毫](https://github.com/rime/weasel)、[雾凇拼音](https://github.com/iDvel/rime-ice)、[万象](https://github.com/amzxyz/rime-wanxiang-data)、[水杉](https://github.com/metasequoiaime/chinese-ime-lm) 和 Rose 拼音索引。小狼毫及其修改部分遵循 [GPL-3.0](work/miro/resources/COPYING)。
