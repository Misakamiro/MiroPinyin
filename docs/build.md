# 构建与发布

Windows x64 安装 .NET 10 SDK、Python 3.12。根目录执行：

```powershell
python -m pip install pypinyin==0.55.0
./work/miro/build.ps1
```

`package.py` 校验固定的雾凇资源与原生组件，生成排序索引和内嵌资源。`build.ps1` 发布单文件并运行隔离配置、备份和恢复测试，输出 `dist/MiroPinyin.exe` 与 `dist/SHA256SUMS.txt`。构建不读取开发者个人输入法目录。

在具备 MSVC、Rust、WebView2 的 Windows 环境执行 `cargo run --manifest-path desktop/Cargo.toml --locked` 查看只读预览。也可在浏览器打开 `desktop/ui/index.html`。

推送分支或发起 PR 时 Actions 构建并上传 Windows x64 产物。仅推送 `v` 开头的版本标签时，发布作业下载同一产物、校验摘要并创建 Release。不要用开发构建覆盖已发布版本。

增强窗口源代码位于 `work/weasel-0.17.4`，管理器构建使用已校验的 1.3 原生组件。重编原生组件需准备对应小狼毫上游工程、v143、ATL、Boost 1.86、librime 头文件与导入库，参考 `work/miro/build-window.ps1`。更新组件时需重新验证升级和恢复，再更新校验值。
