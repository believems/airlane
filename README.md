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
| macOS（13+） | Swift + SwiftUI（MenuBarExtra + 主窗口） | Hummingbird + UDP 组播 |

## 协议要点（LocalSend v2.2）

- 发现：UDP 组播 `224.0.0.167:53317`
- 传输：HTTPS（自签证书）REST API，端口 `53317`
- 端点：`/register`、`/prepare-upload`、`/upload`、`/cancel`、`/prepare-download`、`/download`
- fingerprint = 证书 SHA-256；浏览器下载接口走明文 HTTP
- 规范：https://github.com/localsend/protocol

## 目录结构（规划）

```
airlane/
├── macos/      # Swift / SwiftUI
├── windows/    # C# / WinUI 3
└── docs/       # 协议分析、设计文档
```

## 状态

立项中。仓库：GitHub（私有）+ Gitee 双仓。
