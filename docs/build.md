# 构建与发布

[v1.6.4](releases/v1.6.4.md)使用同名标签构建。复现某个版本时请检出对应标签，包括 [v1.6.3](releases/v1.6.3.md)、 [v1.6.2](releases/v1.6.2.md)、[v1.6.1](releases/v1.6.1.md)、[v1.6.0](releases/v1.6.0.md) 和 [v1.5.0](releases/v1.5.0.md)。下列本地命令和分支构建均生成测试版，只有正式标签会触发签名与发布。请使用单独的输出目录，保留已核验的正式包。

## 测试版本与主分支

每个通过本地验收的测试版本各用一条独立分支，例如 `test/1.6.0-candidate-latency-01`。验收后及时推送源码、测试和文档，在提交说明中记录测试包标识、验证结果和已知限制。后续版本从已验证的提交继续，保留旧分支供对照。安装包、个人词库、学习记录和本机交接文件留在本地。

核对远端提交和 Windows 构建结果。阶段完成后再将通过验证的版本合入 `main`。正式发布和客户端正式更新另行确认，测试版本不推送 `v*` 标签。

## 本地构建

准备 Windows x64、PowerShell 7、.NET 10 SDK、Python 3.12、Rust stable MSVC、VS 2022 v143、x86 和 x64 的 ATL、Windows SDK、WebView2 和 [Inno Setup 6](https://jrsoftware.org/)。依赖准备优先使用 PATH 中的 `7z`，也可使用支持 LZMA 的 `tar`。在 Windows Server 2022 上请准备 7-Zip。干净环境从仓库根目录执行下列命令。

```powershell
python -m pip install pypinyin==0.55.0
./work/miro/ci/native.ps1
./work/miro/build.ps1 -RebuildWindow -Destination dist/local-preview
```

`package.py` 校验固定的雾凇资源与原生组件，生成排序索引和内嵌资源。`build.ps1` 在指定目录输出 `MiroPinyin.exe`、标准安装包 `MiroPinyin-Setup.exe` 和 `SHA256SUMS.txt`，并先在临时目录执行 `--test`。这一步检查配置、导入词库、备份恢复和设置管道，不部署到日常输入法。已有完整依赖的本机不必重跑 `ci/native.ps1`。

构建脚本校验固定版本的[小狼毫 0.18.0、librime 1.18.0 和共享方案](../work/miro/ci/runtime.py)，在构建目录应用[原生补丁](../work/miro/ci/weasel-0.18.0.patch)。程序包含 x64 服务及部署工具、两种位数的输入组件、设置窗口和水杉重排组件。构建不依赖本机已安装的小狼毫。

执行 `cargo run --manifest-path desktop/Cargo.toml --locked` 查看只读预览，也可直接打开 `desktop/ui/index.html`。浏览器测试需要 Edge 和 playwright-core，执行 `node desktop/test-ui.cjs`。预览使用 YAML 2.9.1 的浏览器构建，许可随文件分发。

## Actions 与超时排查

[Windows x64 工作流](../.github/workflows/build.yml)在推送分支、发起 PR 或手动运行时生成测试产物。推送正式标签会重新构建对应提交，将正式通道标记和发布公钥写入程序。发布作业只使用这一轮的产物。

| 步骤 | 超时 | 排查入口 |
|---|---:|---|
| 下载并校验依赖、生成导入库及解压 Boost | 8 分钟 | [native.ps1](../work/miro/ci/native.ps1) 的 `-PrepareOnly`、[extract-boost.py](../work/miro/ci/extract-boost.py) 的文件计数 |
| 编译静态 Boost | 15 分钟 | `-BuildOnly`，仅缓存未命中时执行。缓存键含两个脚本的摘要 |
| Windows 组件打包与安装自检 | 30 分钟 | [build.ps1](../work/miro/build.ps1)、[build-window.ps1](../work/miro/build-window.ps1)、[model.ps1](../work/miro/ci/model.ps1) |
| 更新清单自测与上传 | 构建作业总限时 60 分钟 | [manifest.ps1](../work/miro/tests/manifest.ps1)、Actions 产物 `MiroPinyin-win-x64` |

旧作业最后输出为生成 `WinSparkle.lib`，随后没有出现 Boost 启动提示，直至整小时取消。日志只能定位到该区间。修复后按需解压并缓存静态库，下载遇到短暂错误会重试；librime 头文件还可从 GitHub Contents API 获取，两种来源都必须匹配固定摘要。不要用放宽摘要或单纯延长总超时处理失败。

检查最近一次实际失败的步骤：

```powershell
gh run list -R Misakamiro/MiroPinyin --workflow build.yml --limit 5
# 将下面的编号换成需要排查的运行 ID
gh run view 50855519763 -R Misakamiro/MiroPinyin --log-failed
```

## 正式发布检查

1. 仅在明确要求发布时操作。先核对分支、工作区、远端标签与 Releases，排除个人词库、配置、备份、录屏、本机路径和任何密钥。不要直接提交 `dist/`。
2. 对齐 `work/miro/MiroPinyin.csproj`、`desktop/tauri.conf.json`、`desktop/Cargo.toml`、`work/miro/engine/Cargo.toml` 和对应锁文件。新增 `docs/releases/vX.Y.Z.md`，发布作业优先读取该文件作为应用内更新说明。没有对应文件才使用自动说明。
3. 等待目标分支同一提交的构建成功。正式构建使用 `-RebuildWindow`，包含增强组件、Rust 重排 DLL 和校验过的模型文件。省略该参数仅为兼容旧组件的开发构建。
4. 核对发布签名配置与不可变 Release 保护，使用未占用的 `vX.Y.Z` 标签。不得移动已发布标签、用测试版覆盖正式附件或把测试密钥作为正式密钥。
5. 在 `release` 作业成功后，再检查公开 `releases/latest` 的版本、非草稿、非预发布和不可变状态。匿名下载四个附件，按原始字节验签、核对版本、文件大小与摘要。详见[本次验收记录](tests.md)。新 Setup 流程还要求托管 Windows 安装、卸载、重安装及旧 TIP 存活时升级验收通过；发布后分开验证真实签名的在线更新。见 [Setup 与平滑更新](setup-and-update.md)。

仓库签名使用 P-256。首次配置用 `ci/setup-signing.ps1`，已有任一项时拒绝覆盖。`MIRO_UPDATE_PUBLIC_KEY` 是仓库变量，`MIRO_UPDATE_SIGNING_KEY` 是只交给发布作业的 Actions secret。开发端可用 `-UseReleaseKey` 从仓库读取公钥。未绑定公钥时程序拒绝安装在线更新。

正式签名针对 `release.json` 原始字节，生成 `release.sig`，不代表 EXE 具有 Windows Authenticode 签名。发布作业先建立草稿，上传这两个文件、`MiroPinyin.exe`、`MiroPinyin-Setup.exe` 和 `SHA256SUMS.txt`，重新下载逐一比对后才发布。签名清单保留原更新字段，并绑定 Setup 文件的大小和 SHA-256。`tests/manifest.ps1` 只使用临时密钥。

## 隔离测试

需要 Edge、Node.js、GitHub CLI 和已准备的本地构建环境。将已校验的万象模型放在 `work/full/wx/wanxiang-lts-zh-hans.gram`，或用 `MIRO_TEST_MODEL` 指定文件。模型来源、兼容的两个 SHA-256 和版本说明见[手动安装万象模型](../README.md#手动安装万象模型)。发布前请对照上游最新附件，验证没有预装模型时的真实下载。脚本使用 `--test` 生成的 `Miro-Test-*/data` 和同级 `runtime`，逐项核对运行时、Lua 脚本和模型摘要。不要指向日常输入法目录。

```powershell
npm install --prefix dist/ui-test --no-save --ignore-scripts playwright-core@1.56.1
$out = "dist/check-$(Get-Date -Format yyyyMMdd-HHmmss)"
./work/miro/tests/verify.ps1 -Destination $out
```

完整脚本包括安装与恢复、界面、词库实际编译和上屏、653 条回归、3,000 条外部样本、连续短词和清单自测。外部语料由固定提交与摘要校验。若选择 `-NoBenchmark`，不运行 3,000 条评估；只有本地已经存在 `dist/miro15-models/holdout.json` 时才会附加 `phrases` 回放。CI 不等于完整隔离套件。

需要对照时使用相同语料及干净测试状态，用 `python work/miro/tests/holdout.py compare <旧版结果路径> <新版结果路径>` 比较两份 `measured.json`。不要覆盖历史对照或把 `control.json` 默认视为上一正式版。
