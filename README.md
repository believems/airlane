# AirLane

原生（非跨平台框架）局域网文件互传工具，兼容 [LocalSend](https://github.com/localsend/localsend) v2.2 协议。macOS 与 Windows 双端均已实现并发布，当前版本 **1.1.0**。

开源许可 **Apache-2.0**，详见 [LICENSE](LICENSE) 与 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

本项目为独立开发的非官方 LocalSend 协议兼容客户端，与 LocalSend 官方项目无关联、未获其背书；LocalSend 名称仅用于协议兼容与识别说明。

## 目标

- **兼容 LocalSend 协议 v2.2**：与现有 LocalSend 客户端（含手机端）直接互传
- **纯原生 UI**：Windows 走 WinUI 3，macOS 走 SwiftUI，无 Electron / Flutter / Qt
- **常驻后台**：Windows 系统托盘 / macOS 菜单栏，按需弹出主窗口

## 技术栈

| 端 | UI | 网络层 |
|---|---|---|
| Windows（Win10 1809+） | C# + WinUI 3 + **Microsoft.UI.Reactor**（托盘/窗口框架） | ASP.NET Core Kestrel + UDP 组播 |
| macOS（13+，Intel x86_64 / Apple Silicon universal 构建） | Swift + SwiftUI（NSStatusItem 菜单栏；SwiftUI 负责设置与主窗口） | Network.framework（NWListener）自实现 HTTP + UDP 组播 |

## 协议要点（LocalSend v2.2）

- 发现：UDP 组播 `224.0.0.167:53317`
- 传输：HTTPS（自签证书）REST API，端口 **53318**——AirLane 双端同值，刻意偏离官方默认 53317，以便与官方客户端同机共存；设备发现以 announce 的 advertised 端口为权威，辅以候选端口探测兜底互发现
- Web 分享：明文 HTTP 端口 **53319**（浏览器下载/口令页）
- 端点：`/register`、`/prepare-upload`、`/upload`、`/cancel`、`/prepare-download`、`/download`；PIN 校验走查询参数 `?pin=`
- fingerprint = 证书 SHA-256
- 零私有扩展，完全落在 LocalSend v2.2 规范内；规范：https://github.com/localsend/protocol

## 功能特性（1.1.0）

- 双端互传：Windows / macOS 均可收可发，与局域网内 LocalSend 客户端（含手机端）互发互收；HTTPS 加密传输 + PIN 访问保护
- 多选群发增强：批次失败全清单 + 逐台重试
- 传输历史检索（双端）
- 设备别名管理（指纹级组键）
- 截图同步范围过滤（Mac glob）
- Web 分享口令化：持久口令 + `/t/` token + 3 次试错锁定
- 发送进度可见化：Mac HUD 胶囊 + 角标扩出站，Windows flyout 行内真进度
- 信任入口：Windows 详情页信任开关 + 仅信任拒收气泡
- 剪贴板完成文案分口径
- 托盘两缺陷根治：Explorer 重启后托盘重挂、裸二次启动还原主窗

## 构建与测试

### macOS

`macos/` 为 [AirSend](https://github.com/Avi7ii/AirSend) 的 vendored fork，品牌化为
AirLane：SwiftPM 包零外部依赖（六个库 target + AirLane 主 executable，
Network.framework 自实现 HTTP 层），日志写入
`~/Library/Application Support/AirLane/.logs/`。

```bash
cd macos
swift build                      # 编译
bash build.sh                    # 打包产出 dist/AirLane.app
```

六个 SelfTests 均为 executableTarget，逐个实跑（`swift test` 对
executableTarget 报 no tests found，不作验证口径）：

```bash
swift run AirLaneRuntimeCoreSelfTests
swift run AirLaneUpdaterSelfTests
swift run AirLaneDragHandoffSelfTests
swift run AirLaneAutomationSupportSelfTests
swift run AirLaneConsoleSupportSelfTests
swift run AirLaneDiscoverySupportSelfTests
```

运行 `dist/AirLane.app` 即以菜单栏常驻形态与局域网内 LocalSend 客户端
（含手机端）互发互收。

### Windows

`windows/` 为 [Tonarink](https://github.com/kusutori/Tonarink) 的 vendored fork
（Apache-2.0），品牌化为 AirLane。以下命令需在 Windows 环境执行（macOS 侧
无法本机验证）：

```powershell
cd windows
dotnet build AirLane.slnx        # 编译（解决方案 AirLane.slnx）
dotnet test                      # 测试（tests/AirLane.App.WinUI.Tests 等）
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\publish-dist.ps1 -Rid win-x64   # 出包
```

出包产物：`windows/dist/AirLane-win-x64-<版本>.zip`。

## 上游项目与许可

本仓自身许可 **Apache-2.0**（根级 [LICENSE](LICENSE)，Copyright 2026
AirLane Contributors）。

致谢上游项目：

| 项目 | 作者 | 许可证 | 用途 |
|---|---|---|---|
| [LocalSend](https://github.com/localsend/localsend) | Tien Do Nam 及贡献者 | Apache-2.0 | 协议参照，本仓兼容其 v2.2 协议 |
| [AirSend](https://github.com/Avi7ii/AirSend) | Thom Yorke 及贡献者 | MIT | macOS 端 vendored fork 基线 |
| [Tonarink](https://github.com/kusutori/Tonarink) | kusutori 及贡献者 | Apache-2.0 | Windows 端 vendored fork 基线 |

本仓为独立开发的非官方 LocalSend 协议兼容客户端，与
LocalSend/AirSend/Tonarink 官方项目无关联、未获其背书；名称仅用于协议
兼容与来源识别。上游许可与修改声明详见
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

## 分发与签名

- **macOS**：`dist/AirLane.app`。签名身份优先级（`build.sh` 实核）：
  `SIGNING_IDENTITY` 环境变量 > 钥匙串 `Apple Development`（真实团队身份）>
  自签证书 `AirLane Development` > ad-hoc 兜底。自用/小范围分发免公证；
  Developer ID 公证分发流程见 [docs/DISTRIBUTION.md](docs/DISTRIBUTION.md)。
- **Windows**：win-x64 Native AOT 便携形态，裸 exe + zip（`publish-dist.ps1`
  打包），免安装。发布面收敛 x64，Windows on ARM 不在支持面。
- **Release**：v1.1.0 起 GitHub 与 Gitee 双仓 release 各带双平台附件。

## 目录结构

```
airlane/
├── macos/      # Swift / SwiftUI（AirSend vendored fork，品牌化为 AirLane）
│   └── Sources/     # AirLane 主程序 + 六个库 target（RuntimeCore / Updater /
│                    #   DragHandoff / AutomationSupport / ConsoleSupport / DiscoverySupport）
├── windows/    # C# / WinUI 3 + Microsoft.UI.Reactor（已实现）
│   ├── src/         # AirLane.App（主程序）/ AirLane.Application / AirLane.CommandLine /
│   │                #   AirLane.ExplorerCommand / LocalSendDotNet.Core（协议核心）/ LocalSendDotNet.Resources
│   ├── tests/       # AirLane.App.WinUI.Tests / LocalSendDotNet.Core.Tests / AirLane.TestSupport
│   └── scripts/     # publish-dist.ps1 出包脚本
├── ai-spec/    # LocalSend v2.2 协议核实要点
├── docs/       # 设计稿、实施计划、命名宪章、分发指南
└── design-assets/
```

## 状态与版本

**1.1.0 已发版**（tag `v1.1.0`，GitHub + Gitee 双仓 release 双附件），双端均
已实现并发布。

版本号落位：

| 端 | 文件 | 值 |
|---|---|---|
| macOS | `macos/Info.plist` | 1.1.0 / build 1010 |
| Windows | `windows/src/AirLane.App/Package.appxmanifest` | 1.1.0.0 |
| Windows | `windows/src/AirLane.App/AirLane.App.csproj` | Version 1.1.0 |

鸿蒙客户端：HarmonyOS 7 基线，5 阶段路线推进中（PoC ✅ → 协议引擎 ✅ →
核心收发批 MVP 施工中 → 功能补齐 → 联调终验），设计稿见
`docs/superpowers/specs/2026-12-20-harmonyos-*`，开发总纲见 GitHub issue #14。

仓库：GitHub + Gitee 双仓。

## 文档指针

- [ai-spec/protocol.md](ai-spec/protocol.md)：LocalSend v2.2 协议核实要点，实现任何协议面前必读
- `docs/superpowers/specs/`：设计稿（含鸿蒙客户端 UI 设计 / 核心逻辑 / PoC 任务书三件）
- `docs/superpowers/plans/`：实施计划
- [docs/NAMING.md](docs/NAMING.md)：命名宪章（品牌层 AirLane，组件航空系隐喻）
- [docs/DISTRIBUTION.md](docs/DISTRIBUTION.md)：分发与签名指南
- [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)：第三方声明
