# THIRD_PARTY_NOTICES

## AirSend（`macos/` 目录快照来源）

- 来源仓：<https://github.com/Avi7ii/AirSend>
- 快照 commit：`7af38d2c877d39f9dc3395165c3085fdb606d1b6`
- 许可证：MIT（Copyright (c) 2026 Thom Yorke & Contributors，全文见来源仓根目录 `LICENSE`）
- 取入/砍除范围：取来源仓 `AirSend-macOS/` 目录全量；砍除 `RELEASE_NOTES_v2.1.md`、`SPARKLE_RELEASE.md`、`.hidden_artifacts/`、`.codex/`，及 Sparkle 自更新链（条件编译死分支与其 CodexBar 来源声明一并不取，更新能力恒走 DisabledUpdaterController）
- 使用声明：本仓依 MIT 许可证取用上述快照，仅作自用开发基线，不对外分发；对外分发时须保留原作者版权与许可证声明，并标注相对快照的修改

## Tonarink（`windows/` 目录快照来源）

- 来源仓：<https://github.com/kusutori/Tonarink>
- 快照 commit：`8de1b9da3bcd5c695e2ada0aeb5a8d5335b463ea`
- 许可证：Apache-2.0（Copyright 2026 kusutori and contributors，全文与上游 NOTICE 原样归档于 `windows/LICENSE`、`windows/NOTICE`）
- 取入/砍除范围：取 `src/` 六项目（LocalSendDotNet.Core、Tonarink.App、Tonarink.Application、Tonarink.CommandLine、Tonarink.ExplorerCommand、LocalSendDotNet.Resources）、根级构建文件（两个 slnx、Directory.Build.props、Directory.Packages.props、NuGet.Config、global.json）、两测试项目（LocalSendDotNet.Core.Tests、Tonarink.App.WinUI.Tests）、其硬依赖的 TestSupport 支撑库（Tonarink.TestSupport）与 tests 级构建配置（tests/Directory.Build.props）；砍除 Web/Widget/Cli/Hybrid 等边角项目及根级文档、网站、商店、工具类杂物；tools/ 仅保留 LocalSendDotNet.ApiSurface/ApiSurface.cs（Core.Tests 编译依赖）
- 使用声明：本仓依 Apache-2.0 许可证取用上述快照，仅作自用开发基线，不对外分发；对外分发时须随附 LICENSE 与 NOTICE（含 NOTICE 内第三方声明保留），并标注相对快照的修改
