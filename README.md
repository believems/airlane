# AirLane

原生（非跨平台框架）局域网文件互传工具，兼容 [LocalSend](https://github.com/localsend/localsend) v2.2 协议。

本项目为独立开发的非官方 LocalSend 协议兼容客户端，与 LocalSend 官方项目无关联、未获其背书；LocalSend 名称仅用于协议兼容与识别说明。

## 目标

- **兼容 LocalSend 协议 v2.2**：与现有 LocalSend 客户端（含手机端）直接互传
- **纯原生 UI**：Windows 走 WinUI 3，macOS 走 SwiftUI，无 Electron / Flutter / Qt
- **常驻后台**：Windows 系统托盘 / macOS 菜单栏，按需弹出主窗口

## 技术栈

| 端 | UI | 网络层 |
|---|---|---|
| Windows（Win10 1809+） | C# + WinUI 3 + H.NotifyIcon（托盘） | ASP.NET Core Kestrel + UDP 组播 |
| macOS（13+，Intel x86_64 / Apple Silicon universal 构建） | Swift + SwiftUI（NSStatusItem 菜单栏；SwiftUI 负责设置与主窗口） | Network.framework（NWListener）自实现 HTTP + UDP 组播 |

## 协议要点（LocalSend v2.2）

- 发现：UDP 组播 `224.0.0.167:53317`
- 传输：HTTPS（自签证书）REST API，端口 `53317`
- 端点：`/register`、`/prepare-upload`、`/upload`、`/cancel`、`/prepare-download`、`/download`
- fingerprint = 证书 SHA-256；浏览器下载接口走明文 HTTP
- 规范：https://github.com/localsend/protocol

## macOS 构建（vendored fork）

`macos/` 为 [AirSend](https://github.com/Avi7ii/AirSend) 的 vendored fork，品牌化为
AirLane：SwiftPM 包零外部依赖（六个库 target + AirLane 主 executable，
Network.framework 自实现 HTTP 层），日志写入
`~/Library/Application Support/AirLane/.logs/`。

```bash
cd macos
swift build                      # 编译
bash build.sh                    # 打包产出 dist/AirLane.app（签名身份：SIGNING_IDENTITY 变量 > 钥匙串自签证书 AirLane Development > ad-hoc 兜底）
swift run AirLaneRuntimeCoreSelfTests         # 自测，六组逐个实跑：
swift run AirLaneUpdaterSelfTests
swift run AirLaneDragHandoffSelfTests
swift run AirLaneAutomationSupportSelfTests
swift run AirLaneConsoleSupportSelfTests
swift run AirLaneDiscoverySupportSelfTests
```

运行 `dist/AirLane.app` 即以菜单栏常驻形态与局域网内 LocalSend 客户端
（含手机端）互发互收。

## 目录结构

```
airlane/
├── macos/      # Swift / SwiftUI（AirSend vendored fork）
├── windows/    # C# / WinUI 3（规划）
└── docs/       # 协议分析、设计文档
```

## 状态与版本规划

macOS 端可用：`bash build.sh` 打包出 `dist/AirLane.app`，与 LocalSend 客户端
互传。仓库：GitHub（私有）+ Gitee 双仓。

版本规划（当前 0.1）：

| 版本 | 内容 | 状态 |
|---|---|---|
| 0.1（M1） | 品牌化基线 + 双端同源图标资产 + macOS 系统通知 + 形态对齐（Windows 托盘优先） | 开发中 |
| 0.2（M2） | 双端功能对齐（台账：`docs/superpowers/specs/2026-12-09-ui-alignment-design.md` M2 节） | 规划 |
| 1.0 | 全部开发完毕（含双端打磨） | 规划 |

版本号落位：macOS `macos/Info.plist`（0.1.0 / build 100）；Windows
`Package.appxmanifest` 0.1.0.0（随开发分支落位）。
