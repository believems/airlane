# M2-0.2a 功能对齐 实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 六项功能双端语义对齐：macOS 补 PIN（双侧）/收藏/菜单栏角标；Windows 补广播/诊断三件套/接收访问控制四档。

**Architecture:** 延续双分支 commit 线（0.2a 提交在 0.1 之后，同分支不换线：macOS 域 feature/m1-fork-adoption、Windows 域 feature/m1-windows——0.1 实测修复与 0.2a 开发同线推进，合流时序由 BOSS 控制）。macOS 经通道派施工会话；Windows 出代码块任务书由 BOSS 转交执行。

**Tech Stack:** macOS——Swift（HTTPTransferServer/FileSender/RuntimeConfiguration/main.swift）；Windows——Reactor C#（IncomingTransferCoordinator/ReceivePage/SendPage/AppSettingsStore）。

**Spec:** `docs/superpowers/specs/2026-12-09-m2a-feature-parity-design.md`（含评审裁定的实码术语与语义口径，执行者两份都读）

## Global Constraints

- 术语口径（设计稿评审修正）：macOS 无 SessionStore/DeviceStore——计数源=TransferCoordinator+main.swift activeTransfers；设备=main.swift devices 字典；收藏落 RuntimeConfiguration 字段
- RuntimeConfiguration 新字段一律 decodeIfPresent+默认值（notificationsEnabled 先例），版本号不升（否则旧配置整体丢弃）
- PIN 校验插入位置不得短路 ask 档通知链路（组合场景=验收硬项）
- 角标/角标口径统一：进行中接收（含等待确认）文件数、文本不计、9+ 封顶
- 版本号保持 0.1.0 不动（M2 全完统一升 0.2.0）
- 品牌残留词表沿用 0.1 稿口径；LocalSendDotNet 协议语义名保留

## Review Focus（易错面与归属验证）

1. **PIN 短路 ask 通知链路**（校验插错位置）→ MA1 验收含组合场景双断言
2. **新字段炸旧配置**（decode 严格）→ MA2 含旧配置文件加载实测
3. **AutoSave 与访问控制混轴**（MW1 最大坑，评审 I1）→ MW1 验收含两组控件独立操作实测
4. **角标做了未读数**（越出统一语义）→ MA3 验收对齐实码语义
5. **Windows 零新增测试**（验收不对称）→ 各 MW 任务含对应测试

---

### Task MA1: macOS PIN 双侧（通道施工会话）

**Files:**
- Modify: `macos/Sources/AirLane/Service/HTTPTransferServer.swift`（handlePrepareUpload 决策前校验 `?pin=`，错/缺 401）
- Modify: `macos/Sources/AirLane/Service/FileSender.swift`（prepareURL 遇 401 → 弹 PIN 输入 → 带 pin 重试）
- Modify: `macos/Sources/AirLaneRuntimeCore/RuntimeConfiguration.swift`（pinEnabled/pinCode 字段，decodeIfPresent）
- Modify: `macos/Sources/AirLane/UI/AirLaneSettingsView.swift`（settingsReceiving 小节 PIN 开关与码设置）

- [ ] Step 1: 配置字段+设置 UI（decode 兼容实测）
- [ ] Step 2: 接收侧 401 校验（插入点在决策前、通知链路后验组合场景）
- [ ] Step 3: 发送侧 401 输入重试（NSAlert 输入框）
- [ ] Step 4: 自测 case（runCase 扩展：PIN 正确/错误/组合 ask）
- [ ] Step 5: 门禁+Commit `feat(macos): PIN 双向支持（接收校验+发送重试）`

### Task MA2: macOS 收藏设备（通道施工会话）

**Files:**
- Modify: `macos/Sources/AirLaneRuntimeCore/RuntimeConfiguration.swift`（favoriteDevices 字段）
- Modify: `macos/Sources/AirLane/main.swift`（菜单 KNOWN DEVICES 之上 Favorites 分组；设备行收藏入口）

- [ ] Step 1: 配置字段（键粒度裁定：fingerprint——设计稿留计划核实项，MA2 自行核 devices 组合并逻辑后定）
- [ ] Step 2: 菜单分组+收藏入口
- [ ] Step 3: 旧配置兼容实测+自测 case
- [ ] Step 4: 门禁+Commit `feat(macos): 收藏设备（配置持久化+菜单置顶分组）`

### Task MA3: macOS 菜单栏角标（通道施工会话）

**Files:**
- Modify: `macos/Sources/AirLane/main.swift`（statusItem button 角标叠加；计数源=activeTransfers 进行中接收文件数）

- [ ] Step 1: 角标 view（subview 叠加实现）
- [ ] Step 2: 计数绑定（进行中含等待确认、文本不计、9+ 封顶、零隐藏）
- [ ] Step 3: 自测 case+门禁+Commit `feat(macos): 菜单栏角标（进行中接收计数）`

### Task MW1: Windows 接收访问控制四档（Windows 侧）

**Files:**
- Create/Modify: `windows/src/AirLane.App/Services/Settings/AppSettingsStore.cs`（访问控制四档独立字段，与 AutoSave 并存）
- Modify: `windows/src/AirLane.App/Services/Transfers/IncomingTransferCoordinator.cs`（四档驱动+确认环节「信任此设备」勾选）
- Modify: `windows/src/AirLane.App/Pages/Receive/ReceivePage.cs`（两组控件独立呈现）
- Modify: 设置页信任列表管理（新建 Devices 分区或并入——执行时裁定）+ resw 六语言新键

- [ ] Step 1: 独立访问控制字段+四档 UI（与 AutoSave 三档并存不互替）
- [ ] Step 2: Coordinator 四档驱动+信任勾选+信任列表持久化
- [ ] Step 3: 对应测试（四档行为+信任联动）+ `dotnet build/test`
- [ ] Step 4: Commit `feat(windows): 接收访问控制四档（与 AutoSave 并存+信任列表）`

### Task MW2: Windows 广播发送（Windows 侧）

**Files:**
- Modify: `windows/src/AirLane.App/Pages/Send/SendDevicesCard.cs`（「发送到全部」入口+逐台循环+allSuccessful 汇总）
- Modify: resw 六语言（广播入口/结果文案）

- [ ] Step 1: 广播入口+逐台 prepare-upload 循环（参照 macOS main.swift:2668 语义）+确认提示（Windows 形态自加）
- [ ] Step 2: 对应测试+build/test
- [ ] Step 3: Commit `feat(windows): 广播发送（逐台循环+结果汇总）`

### Task MW3: Windows 诊断三件套（Windows 侧）

**Files:**
- Modify: `windows/src/AirLane.App/Pages/Settings/SettingsPage.cs`（About 区或新建诊断区：Run Diagnostics/Export Logs/Clear Logs）
- Create: 诊断服务（7 项摘要对应：Network path/Receiver/TLS identity/Storage/Automation/Runtime/Capabilities——按 Windows 可探测项实现）
- Modify: resw 六语言

- [ ] Step 1: 诊断服务+三动作 UI
- [ ] Step 2: 对应测试+build/test
- [ ] Step 3: Commit `feat(windows): 诊断三件套（健康检查+日志导出清理）`

## 执行方式（既定）

- macOS 域（MA1–MA3）：SendToSession 派施工会话（sess_4c91fc33，唤醒续作——0.1 已完工待命，0.2a 接力）
- Windows 域（MW1–MW3）：代码块任务书交 BOSS 手动流转
- 双域合流时序由 BOSS 控制（0.1 实测窗今晚，0.2a 完工后统一提请）
