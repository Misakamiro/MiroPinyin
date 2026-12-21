# 构建与发布

Windows x64 安装 .NET 10 SDK、Python 3.12、Rust stable MSVC、VS C++ 工具和 WebView2。根目录执行：

```powershell
python -m pip install pypinyin==0.55.0
./work/miro/ci/native.ps1 # 只用于干净的 VS 2022 x64 + ATL 构建环境
./work/miro/build.ps1 -RebuildWindow
```

`package.py` 校验固定的雾凇资源与原生组件，生成排序索引和内嵌资源。`build.ps1` 发布单文件并运行隔离配置、备份和恢复测试，输出 `dist/MiroPinyin.exe` 与 `dist/SHA256SUMS.txt`。构建不读取开发者个人输入法目录。

构建下载并校验小狼毫 0.17.4 官方安装包，再编译 Rust 窗口并嵌入统一 EXE。独立目录自检会测试中文管道传输、安装资源、设置写入和重读。执行 `cargo run --manifest-path desktop/Cargo.toml --locked` 查看只读预览，也可直接打开 `desktop/ui/index.html`。浏览器测试需要 Edge 和 playwright-core，执行 `node desktop/test-ui.cjs`。预览使用 YAML 2.9.1 的浏览器构建，许可随文件分发。

推送分支或发起 PR 时 Actions 构建并上传 Windows x64 产物。仅推送 `v` 开头的版本标签时，发布作业下载同一产物、校验摘要并创建 Release。不要用开发构建覆盖已发布版本。

正式构建使用 `-RebuildWindow`，同时生成增强组件、Rust 重排 DLL 和校验过的本地权重。省略此参数仅为兼容旧组件的开发构建。编译前安装 Rust stable MSVC，VS 2022 v143、ATL 和 Windows SDK。CI 使用 `ci/native.ps1` 准备 Boost、librime 头文件和导入库，已有本机依赖无需重建。

仓库签名使用 P-256。首次配置用 `ci/setup-signing.ps1`，已有任一项时拒绝覆盖。`MIRO_UPDATE_PUBLIC_KEY` 是仓库变量，`MIRO_UPDATE_SIGNING_KEY` 是只交给发布作业的 Actions secret。开发端可用 `-UseReleaseKey` 从仓库读取公钥。未绑定公钥时程序拒绝安装在线更新。

先验证分支构建，再推与 EXE 版本匹配的 `v主.次.修订` 标签。正式发布前启用不可变 Release。发布作业在草稿阶段上传 `release.json`、`release.sig`、`MiroPinyin.exe` 和 `SHA256SUMS.txt`，逐一下载比较后才发布。不要覆盖已发布版本或直接替换密钥。`tests/manifest.ps1` 只使用临时密钥。

## 隔离测试

设置 `MIRO_TEST_MODEL` 指向干净的 `wanxiang-lts-zh-hans.gram`，`IME_BIN` 指向官方小狼毫 0.17.4 安装目录。安装 Edge、playwright-core 1.56.1 和 GitHub CLI 后，在项目根目录运行 `./work/miro/tests/verify.ps1 -Destination dist/test-build`。生成独立的 `Miro-Test-*/data` 配置。不要把测试脚本指向真实 Rime 用户目录。外部语料通过固定 Git 提交和 SHA-256 校验获取。首次复测旧版本时，先在旧版的干净测试配置上执行 `python work/miro/tests/holdout.py dist/miro15-models/holdout.json dist/miro15-models/control.json`。不存在历史对照时仅报告新版绝对命中数。
