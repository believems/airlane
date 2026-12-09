# AirLane

原生（非跨平台框架）局域网文件互传工具，兼容 [LocalSend](https://github.com/localsend/localsend) v2.2 协议。

## 目标

- **兼容 LocalSend 协议 v2.2**：与现有 LocalSend 客户端（含手机端）直接互传
- **纯原生 UI**：Windows 走 WinUI 3，macOS 走 SwiftUI，无 Electron / Flutter / Qt
- **常驻后台**：Windows 系统托盘 / macOS 菜单栏，按需弹出主窗口

## 技术栈

| 端 | UI | 网络层 |
|---|---|---|
| Windows（Win10 1809+） | C# + WinUI 3 + H.NotifyIcon（托盘） | ASP.NET Core Kestrel + UDP 组播 |
| macOS（15+） | Swift + SwiftUI（NSStatusItem 菜单栏；SwiftUI 负责设置与主窗口） | Network.framework（NWListener）自实现 HTTP + UDP 组播 |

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
bash build.sh                    # 打包产出 dist/AirLane.app（默认 ad-hoc 签名）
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

## 状态

macOS 端可用：`bash build.sh` 打包出 `dist/AirLane.app`，与 LocalSend 客户端
互传。仓库：GitHub（私有）+ Gitee 双仓。
