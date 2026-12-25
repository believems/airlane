# THIRD_PARTY_NOTICES

## AirSend（`macos/` 目录快照来源）

- 来源仓：<https://github.com/Avi7ii/AirSend>
- 快照 commit：`7af38d2c877d39f9dc3395165c3085fdb606d1b6`
- 许可证：MIT（Copyright (c) 2026 Thom Yorke & Contributors，全文归档于本仓 `macos/LICENSE`，锁上游 7af38d2 原文）
- 取入/砍除范围：取来源仓 `AirSend-macOS/` 目录全量；砍除 `RELEASE_NOTES_v2.1.md`、`SPARKLE_RELEASE.md`、`.hidden_artifacts/`、`.codex/`，及 Sparkle 自更新链（条件编译死分支与其 CodexBar 来源声明一并不取，更新能力恒走 DisabledUpdaterController）
- 使用声明：本仓依 MIT 许可证取用上述快照并公开分发，保留原作者版权与许可声明，标注相对快照的修改（以快照 commit 锚定+仓库 git 历史为完整修改记录）。义务口径分两层：
  - 法定义务（MIT 条款，仅两项）：保留原作者版权声明、随附许可全文（MIT 条款无 modification notice 义务）
  - 项目自设（保守口径）：「标注相对快照的修改」为本仓自设承诺，非 MIT 法定义务；实务以快照 commit 锚定（见上）加分发物内修改声明（指向仓库 git 历史为完整修改记录）落实，不逐文件罗列

## Tonarink（`windows/` 目录快照来源）

- 来源仓：<https://github.com/kusutori/Tonarink>
- 快照 commit：`8de1b9da3bcd5c695e2ada0aeb5a8d5335b463ea`
- 许可证：Apache-2.0（Copyright 2026 kusutori and contributors，全文与上游 NOTICE 原样归档于 `windows/LICENSE`、`windows/NOTICE`）
- 取入/砍除范围：取 `src/` 六项目（LocalSendDotNet.Core、Tonarink.App、Tonarink.Application、Tonarink.CommandLine、Tonarink.ExplorerCommand、LocalSendDotNet.Resources）、根级构建文件（两个 slnx、Directory.Build.props、Directory.Packages.props、NuGet.Config、global.json）、两测试项目（LocalSendDotNet.Core.Tests、Tonarink.App.WinUI.Tests）、其硬依赖的 TestSupport 支撑库（Tonarink.TestSupport）与 tests 级构建配置（tests/Directory.Build.props）；砍除 Web/Widget/Cli/Hybrid 等边角项目及根级文档、网站、商店、工具类杂物；tools/ 仅保留 LocalSendDotNet.ApiSurface/ApiSurface.cs（Core.Tests 编译依赖）
- 使用声明：本仓依 Apache-2.0 许可证取用上述快照并公开分发，保留原作者版权与许可声明（随附 LICENSE 与 NOTICE，含 NOTICE 内第三方声明保留），标注相对快照的修改——随附 LICENSE＝§4(a)、随附 NOTICE＝§4(d)、标注修改＝§4(b)，均为 Apache-2.0 §4 法定义务（与 AirSend 节「项目自设」口径形成对照）；实务以快照 commit 锚定加分发物内修改声明（指向仓库 git 历史为完整修改记录）落实，不逐文件罗列

## OpenSSL（`harmonyos/` NDK 签发单点来源）

- 来源：OpenSSL 官方源码包（openssl-library.org/source/），版本 3.5.10（3.5 LTS 线，支持至 2030-04）；下载 URL、源码包 sha256、双 abi 交叉编译 Configure 命令全文与构建环境要点见 `harmonyos/entry/src/main/cpp/third_party/openssl/README.md`（可复现归档锚）
- 许可证：Apache-2.0（全文原样归档于 `harmonyos/entry/src/main/cpp/third_party/openssl/LICENSE`，与源码包 `LICENSE.txt` 一致）
- 取入形态：源码包交叉编译产物 libcrypto.a 静态链入 `libairlanecert.so`（arm64-v8a+x86_64 双 abi）+头文件随仓；Configure 裁剪构建参数（`no-shared no-tests no-apps no-docs no-comp no-zlib`）属构建配置非源码修改——上游源码零修改（`include/openssl/configuration.h` 为 Configure 生成的构建产物，双 abi `RC4_INT` 条件式记录见 README）
- 义务口径：Apache-2.0 §4(a) 随附许可全文（LICENSE 归档+本清单随分发物）；§4(d) NOTICE 归属——上游 3.5.10 源码包不含 NOTICE 文件，无随附对象（如实声明）；零源码修改，无 §4(b) 修改标注义务
- 分发物形态：HAP 内 `libairlanecert.so` 静态链 libcrypto（自包含，零运行时外部 .so 依赖）；许可全文随 THIRD_PARTY_NOTICES 分发，开源声明弹窗既有承载面零改动

## 仓内许可归档索引

本仓自身许可定档 **Apache-2.0**（根级 LICENSE，Copyright 2026 AirLane Contributors），对齐上游 LocalSend/Tonarink 的 Apache-2.0；AirSend MIT 部分依 MIT 许可并入 Apache-2.0 作品，保留原作者版权声明与许可全文（`macos/LICENSE`）。根级 LICENSE 为本仓整体授权，本文件为上游义务声明清单与归档索引。仓内许可归档件：

- `LICENSE`（根级）：本仓 Apache-2.0 许可全文（Copyright 2026 AirLane Contributors，本仓整体授权）
- `macos/LICENSE`：AirSend MIT 许可原文（锁上游 `7af38d2` 字节形态；macOS 分发物合规件来源）
- `windows/LICENSE`：Tonarink Apache-2.0 许可原文（Windows 分发物合规件来源）
- `windows/NOTICE`：Tonarink 上游 NOTICE 原文（内含 Material Icons、PowerToys、QuickLook 随附声明与 LocalSend 非关联非背书声明；Windows 分发物合规件来源）
- `harmonyos/entry/src/main/cpp/third_party/openssl/LICENSE`：OpenSSL Apache-2.0 许可原文（鸿蒙 NDK 签发单点合规件来源；上游源码包无 NOTICE 文件）

分发物内合规件的组装指引见 `docs/DISTRIBUTION.md`（职责分离：本文件为义务声明清单与归档索引，`docs/DISTRIBUTION.md` 为分发操作手册）。
