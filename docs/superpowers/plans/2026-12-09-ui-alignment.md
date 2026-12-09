# 界面对齐开发批 实施计划（M1=0.1）

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 双端形态对齐级落地：macOS 通知模块（含 ask 策略修复）+ 图标资产工厂；Windows 托盘优先形态调整+视觉资产/文案/版本落位。版本 0.1。

**Architecture:** macOS 域在本机施工（feature/m1-fork-adoption 分支延续，含图标资产工厂产出推 Gitee）；Windows 域在 Windows 侧执行（feature/m1-windows 分支延续，Gitee 取码，编码+构建+验证闭环回执）。形态对齐（BOSS 二次拍板）：Windows 默认启动托盘+flyout 日常主界面+主窗口管理台化（spec F 节）。

**Tech Stack:** macOS——Swift（UserNotifications / NSAlert 决策通道）、iconutil 资产链；Windows——Reactor C#、MSIX 资产、dotnet。

**Spec:** `docs/superpowers/specs/2026-12-09-ui-alignment-design.md`（本计划从 spec 论证，执行者两份都读）

## Global Constraints

- 两分支延续：macOS 域 `feature/m1-fork-adoption`（HEAD ad18009）；Windows 域 `feature/m1-windows`（HEAD d75d050，**编码前先 `git pull origin feature/m1-fork-adoption:tmp-merge && git merge`？不——Windows 域只消费 design-assets 产物包，不合并 macOS 分支**；图标资产包经协调席导出推 Gitee 后 Windows `git pull` 取得）
- macOS 实测实例保护令：Task 4 手机实测未完成前禁 pkill/常规 build.sh（通知批的 build.sh 重打在实测完成后或经 BOSS 豁免）
- 版本落位：macOS 0.1.0/100 + bundle id `com.airlane.mac`（定稿先于通知模块合入）；Windows 0.1.0.0/0.1.0
- 图标源唯一：`design-assets/airlane-app-icon.svg`（主仓）；Windows 资产由源导出，产物差异允许、源唯一
- 品牌残留口径：`LocalSendDotNet` 协议语义名保留；airsend 豁免 6 处活链；Windows 域 grep Tonarink 资产名为辅助判据（内容级判据为准）

## Review Focus（易错面与归属验证）

1. **通知动作与 NSAlert 双入口死锁**（C1 裁定实现错）→ Task A2 验收含双入口互斥实测（通知 Accept 后弹窗必须消解）
2. **ask 策略修复不完整**（归一化仍吞 ask）→ Task A2 验收含重启后 ask 保持实测
3. **图标源分叉**（Windows 侧自造源）→ Task W1 只准消费 design-assets 导出包（hash 对拍）
4. **通知开关迁移炸旧配置** → Task A2 含旧配置文件（无 notificationsEnabled 字段）加载实测
5. **Windows 版本字段漏改**（csproj 与 appxmanifest 不一致）→ Task W3 验收双字段对拍

---

### Task A1: 图标资产工厂（macOS 域，施工会话）

**Files:**
- Create: `design-assets/airlane-app-icon.svg`（占位升级版：延续航空蓝纸飞机视觉）
- Create: `design-assets/exports/`（icns + Windows 全套：ico、Square44/71/150/310 含 scale-*/targetsize/altform 变体、StoreLogo、Wide310x150、SplashScreen）+ `design-assets/exports/MANIFEST.md`（生成命令+产物 hash 清单）
- Replace: `macos/AppIcon.icns`（同源替换）

**Interfaces:**
- Produces: `design-assets/exports/` 完整资产包（Windows 域 Task W1 唯一消费源）+ MANIFEST（hash 对拍依据）；推 Gitee 由协调席在 BOSS 授权后执行

- [ ] Step 1: 制作/升级 SVG 源（占位升级版，航空蓝主视觉）
- [ ] Step 2: 导出链（SVG→PNG 各尺寸→iconutil 成 icns；SVG→ico；磁贴变体批量生成）——工具链脚本化（`design-assets/build-assets.sh`，可重跑）
- [ ] Step 3: 替换 macos/AppIcon.icns；MANIFEST 写生成命令+全产物 hash
- [ ] Step 4: 门禁：`swift build` 过 + icns 资源被 Info.plist 引用关系不变
- [ ] Step 5: Commit `feat(macos): 图标资产工厂（同源 SVG+双端导出链+icns 替换）`

### Task A2: macOS 通知模块（含 ask 修复，施工会话）

**Files:**
- Modify: `macos/Sources/AirLane/main.swift`（通知接入：事件泵挂 UNUserNotificationCenterDelegate + category 注册 + 场景投递点）
- Modify: `macos/Sources/AirLaneRuntimeCore/RuntimeConfiguration.swift`（ask 归一化修复：GUI 持久化保留原值，仅无头/CLI 降级；notificationsEnabled 字段迁移）
- Create: `macos/Sources/AirLane/Service/NotificationService.swift`（通知三场景 + 决策通道）
- Modify: `macos/Sources/AirLane/UI/AirLaneSettingsView.swift`（通知开关设置项）
- Modify: `macos/Info.plist`（bundle id `com.airlane.mac`——若本任务内落位）

**Interfaces:**
- Consumes: Task A1 无依赖（并行可行）
- Produces: 通知三场景（到达含 Accept/Decline 快捷裁决、完成含 Show in Finder、失败摘要）；决策通道协议（通知动作与 NSAlert 同通道、先到先得、程序化终止 runModal）

- [ ] Step 1: ask 归一化修复 + 配置迁移（notificationsEnabled 缺省 true；旧配置文件加载实测）
- [ ] Step 2: NotificationService（三场景 + category + 决策通道）
- [ ] Step 3: main.swift 接线（delegate、投递点、NSAlert 决策通道改造：`alert.window.close()` 终止模态）
- [ ] Step 4: 设置页通知开关
- [ ] Step 5: 门禁：`swift build` + 六 SelfTests 全绿；无头模式下通知模块静默降级不崩
- [ ] Step 6: Commit `feat(macos): 系统通知三场景（含 ask 策略修复与双入口裁决通道）`

### Task A3: macOS 版本与收口（施工会话）

**Files:**
- Modify: `macos/Info.plist`（CFBundleShortVersionString=0.1.0、CFBundleVersion=100、bundle id `com.airlane.mac` 若 A2 未落）
- Modify: `README.md`（版本规划 0.1/0.2/1.0 状态节）

- [ ] Step 1: 版本三键落位；bundle id 定稿实证（PlistBuddy 读回）
- [ ] Step 2: 门禁全跑（build+SelfTests+残留 grep）
- [ ] Step 3: Commit `chore(macos): 0.1 版本落位（版本三键+bundle id 定稿）`
- [ ] Step 4: 协调席验收（回执后 git show 核验）→ 通知三场景实测留给 BOSS（GUI 配合项，用 build.sh 产物）

### Task W0: Windows 形态对齐——托盘优先管理台化（Windows 侧，BOSS 手动）

**Files:**
- Modify: 启动行为（AppShell.cs 启动路径 / AppSettingsService 默认值——「最小化到托盘」升级为默认，启动不弹主窗口；偏好可逆）
- Modify: 托盘 flyout 强化确认（TrayFlyoutPanel 设备行/拖拽直发/传输卡为日常主界面；视觉语言与 macOS 菜单设备项同构微调——可选）
- Verify: 主窗口保留全部页面（管理台可达性不减）

- [ ] Step 1: 启动默认到托盘（设置默认值调整；启动路径不弹 AppShell 主窗）
- [ ] Step 2: flyout 视觉与设备行样式对齐（紧凑行：图标+名称+状态点——与 macOS 菜单栏设备项同构）
- [ ] Step 3: `dotnet build AirLane.slnx` 零 error + 运行验证（启动仅托盘图标，flyout 可用，主窗口可从托盘菜单打开）
- [ ] Step 4: Commit `feat(windows): 托盘优先形态（默认启动托盘+flyout 主界面+主窗口管理台化）`
- [ ] Step 5: 推 Gitee + 回执（含启动行为截图：无主窗弹出+托盘 flyout 展开）

### Task W1: Windows 视觉资产替换（Windows 侧，BOSS 手动）

**分支:** feature/m1-windows（延续）；取码 `git pull` 后从 Gitee 取 design-assets 导出包（或协调席将 exports 包推至 Windows 分支可见处）

- [ ] Step 1: `git clone git@gitee.com:folowind/airlane.git && git checkout feature/m1-windows && git pull`（图标资产包由协调席推入后可取）
- [ ] Step 2: 用 `design-assets/exports/` 产物替换 `src/AirLane.App/Assets/` 全套（AppIcon.ico/磁贴含变体/StoreLogo/Wide310x150/SplashScreen）——hash 与 MANIFEST 对拍
- [ ] Step 3: `cd windows && dotnet build AirLane.slnx`（预期零 error）
- [ ] Step 4: Commit `feat(windows): 同源视觉资产全套替换（design-assets 导出包）`
- [ ] Step 5: 推 Gitee（开发席位推分支）+ 回执

### Task W2: Windows 文案复核与版本落位（Windows 侧）

- [ ] Step 1: 品牌口径与空态语气复核（resw 六语言抽查关键页：空态/确认/错误；品牌词 AirLane 一致）
- [ ] Step 2: 版本落位：`Package.appxmanifest` Identity Version=0.1.0.0、`AirLane.App.csproj` `<Version>`=0.1.0（双字段对拍）
- [ ] Step 3: `dotnet build AirLane.slnx && dotnet test`（测试工程绿）
- [ ] Step 4: Commit `chore(windows): 0.1 版本落位与文案口径复核`
- [ ] Step 5: 回执（含截图：托盘+主窗口+磁贴视觉含 AirLane）

## 执行方式（既定）

- macOS 域（Task A1–A3）：协调席经 SendToSession 派施工会话 A（sess_65e7e53f…），任务书尾部嵌通道段；完工回执直传触发验收
- Windows 域（Task W1–W2）：协调席出代码块任务书交 BOSS 手动执行（Windows 侧自闭环：编码+构建+验证+推 Gitee+回执）
- 合流：双分支各自验收后统一提请 BOSS 授权合流（0.1）

## 留给实施时核实（计划内已列设计稿核实项，不重复展开）

- Windows 强调色消费路径实证；托盘 ico 接线（AppPlatform.AppWindowIcon 消费点）；csproj 版本字段全落点；图标导出链工具（rsvg-convert/ImageMagick 可用性）
