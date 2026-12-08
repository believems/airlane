# M1 设计：双仓 fork 落地（vendored，自用版）

## 意图

把 AirSend（macOS 端）与 Tonarink（Windows 端）整体 fork 进 AirLane 仓库，
砍除无关部分，品牌化为 AirLane，双端编译运行，与手机 LocalSend 双向互传。

**定位**：个人自用工具，不分发。**原则：够用就行**——不深度重构、
不跟踪上游更新；品牌化第一版就做，彻底做（显示层 + 内部标识符）。

## 路线决策记录（已拍板）

三条路线对比后 BOSS 定档全 fork：

| 路线 | 结论 |
|---|---|
| 双端全自研 | 质量最可控但周期最长，放弃 |
| 借协议库 + 自研 UI | 折中，仍需写两端 UI，放弃 |
| **双仓全 fork（本稿）** | 现成双端原生 UI + 协议全套，最快可用 ✅ |

- **vendored 一次性 fork**：锁来源仓 2026-12-08 前后 HEAD，不建 upstream
  remote、不跟上游、不回流——当自己的代码用
- **个人自用**：不分发即不触发 MIT/Apache-2.0 的声明义务；将来若对外
  分发，须补两仓 LICENSE 保留与修改标注（仅备忘，M1 不做）
- **品牌化 M1 就做，彻底做**（BOSS 2026-12-09 定档）：显示层——App 显示名
  AirLane、App 图标与菜单栏/托盘图标、UI 文案换 AirLane；**内部标识符
  同步品牌化**——Bundle ID、MSIX 包身份与扩展点（protocol scheme →
  `airlane`、ExecutionAlias → `airlane.exe`、StartupTask TaskId →
  `AirLaneStartup`、右键菜单 Verb → `SendWithAirLane`、COM CLSID/AppId
  重新生成）、证书存储目录名（`~/Library/Application Support/` 下
  `AirSend-macOS` 目录——证书为 PEM/P12 文件存储，不经钥匙串）、应用工程
  命名空间（target / 模块 / csproj 名）全部 AirLane 系。连锁影响自用无碍：
  全新部署从第一天即 AirLane 品牌，证书首次运行生成后持续复用（与官方
  LocalSend 行为一致）；macOS Bundle ID 变更导致 TCC 权限缓存重置（首次
  运行重新授权）
- **协议库命名空间裁定**：`LocalSendDotNet.Core` 命名保留——它是
  「LocalSend 协议的 .NET 实现」这一技术语义，非来源品牌痕迹（自研也会
  这么命名）；若要求连它一起改，单列机械 rename 批处理

## 来源与砍除清单

| 来源仓 | 许可证 | 取入 | 砍除 |
|---|---|---|---|
| `Avi7ii/AirSend` | MIT | `AirSend-macOS/`（54 文件 / 2.1 万行 Swift：菜单栏 + DropZone 拖拽 + 组播发现 + 收发 + 自签证书 + 剪贴板 + Sparkle 自更新） | `Android/`、`magisk_module/`、`tools/`、仓根 `scripts/`（不含 `AirSend-macOS/script/`）、`docs/`、仓级杂物；Info.plist 的 `NSBonjourServices` 死配置（声明 `_localsend._tcp/_udp`，但协议实际走 UDP 组播且源码无 Bonjour 调用，删除后须回归发现功能）；macOS 特化件（CampusFallback 校园回退、ScreenshotWatcher 截图监听）首跑不碍事先留，后批再砍（引用断裂面预判见「留给实施计划核实」） |
| `kusutori/Tonarink` | Apache-2.0 | `src/LocalSendDotNet.Core`（协议库，28 文件 3891 行）、`src/Tonarink.App`（WinUI 3 主应用，188 文件 2.2 万行）、`src/Tonarink.Application`（11 文件 774 行）、`src/Tonarink.ExplorerCommand`（资源管理器右键，8 文件 1041 行）、`src/LocalSendDotNet.Resources`（3 文件 379 行）、`src/Tonarink.CommandLine`（命令行参数解析库，**被 App 启动路径直接依赖，必须保留**） | `website/`、`store-listing/`、`samples/`、`tools/`、`tests/` 中非核心 E2E、`src/` 内 `Web/WidgetProvider/Cli/Hybrid/Hybrid.ShareExtension/Blazor.Shared/FSharp/Mobile/LocalSend.Mobile/LocalSend` 边角（注：`Tonarink.Cli` 为独立命令行工具，App 不依赖，可砍；`Tonarink.LocalSend` 不被 App 引用，可砍；`Tonarink.CommandLine` 为 App 依赖库，保留） |

**基线**：macOS 15+（AirSend 原基线，本机 macOS 27 无碍）/ Windows 10
2004+（`TargetPlatformMinVersion=10.0.19041`）/.NET 11 RC（`11.0.100-rc.3`，
`global.json` 锁定 `allowPrerelease: true`，Windows 回执环境须装 RC 版 SDK）/
Windows App SDK 2.6.6-experimental（实验版，遇 SDK 问题可评估降稳定版）。

## 落地目录结构

```
airlane/
├── macos/                    # AirSend fork（砍后）
├── windows/                  # Tonarink fork（砍后）
├── THIRD_PARTY_NOTICES.md    # 来源仓、快照 commit、许可证归档说明
├── ai-spec/                  # protocol.md 保留（联调对拍用）
├── docs/                     # 原有文档体系
└── AGENTS.md / README.md     # 验证命令与平台说明同步更新
```

## 验收标准（M1 完成定义）

1. `macos/` 本机编译运行：菜单栏常驻，与手机 LocalSend **双向互传**（发+收
   实测各过一次）
2. `windows/` 在 Windows 环境编译运行回执（由 BOSS 的 Windows 电脑承担）：
   回执含 `dotnet build` 输出摘要（警告/错误计数）、运行截图（托盘 +
   主窗口 + 传输结果）、互传实测详情（方向 / 文件大小 / 耗时）
3. **品牌化落地**：显示层（App 名 / 图标 / 菜单栏与托盘图标 / UI 文案）
   与内部标识符（Bundle ID / MSIX 包身份与扩展点 / 证书存储目录名 /
   工程命名空间）全部 AirLane 化；来源项目名残留 grep 清零（代码与
   标识符层实证，`LocalSendDotNet` 协议语义名除外）
4. `THIRD_PARTY_NOTICES.md` 就位（记录两来源仓 URL、快照 commit、许可证）
5. `AGENTS.md` 验证命令更新为 fork 实际构建命令（macos 域 / windows 域）

## 非目标（M1 不做）

- 上游跟踪与回流
- 深度重构 / 统一双端架构（两语言两仓天然并存，自用不追求统一）
- `LocalSendDotNet` 协议语义命名的更换（技术语义非品牌痕迹）
- License 全面合规动作（不分发不触发）

## 留给实施计划核实

- AirSend-macOS 工程形态（Xcode 工程还是 SPM）与实际构建命令
- Tonarink 构建依赖链（.NET 11 RC SDK、Windows App SDK
  2.6.6-experimental、Reactor 库还原方式）与 MSIX/便携两种产出；解决方案
  为 .slnx 格式（.NET 11 新格式），构建命令 `dotnet build Tonarink.slnx`
- 砍除后残余引用（项目引用/资源引用断裂点）的修复序；已探明断裂面：
  CampusFallback 被 5 文件引用（main.swift / FileSender.swift /
  UDPDiscoveryService.swift / RuntimeCapabilities.swift 等）、
  ScreenshotWatcher 被 9 文件引用（main.swift / TransferDomain.swift /
  RuntimeCapabilities.swift / RuntimeConfiguration.swift /
  AirSendSettingsView.swift / AirSendSettingsWindowController.swift /
  AirSendLocalization.swift / AutomationPolicies.swift 等）——后批砍除时
  按此清单逐处修复
- 品牌化资源落点：两端显示名定义处（Info.plist / 包清单 / AssemblyInfo）、
  App 图标与菜单栏/托盘图标资源文件、UI 文案字符串位置（本地化文件 or
  硬编码）；AirLane 图标素材来源（自绘 or 素材库，M1 可先占位后换）
- 内部标识符品牌化清单：macOS Bundle ID 与 target 名、证书存储目录名
  （CertificateManager 内硬编码的 `AirSend-macOS`）、Windows
  csproj/AssemblyName/MSIX 包身份与扩展点、应用命名空间 rename 的工具链
  与修复序（rename 后引用断裂点排查）
- Sparkle 自更新全链路清理（防自更新覆盖 fork 版本）：① Package.swift
  移除 Sparkle 依赖与 `ENABLE_SPARKLE` define；② Info.plist 删除
  SUFeedURL / SUPublicEDKey / SUEnableAutomaticChecks；③ build.sh 移除
  Sparkle.framework 打包逻辑；④ 核实 UpdateService 无 Sparkle 时走
  DisabledUpdaterController 降级路径（代码已有此 fallback，核实即可）
