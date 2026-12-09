# 界面对齐设计（品牌统一级，M1=0.1 Windows 开发批）

## 意图

双端界面品牌统一级对齐：macOS 与 Windows 保持各自平台原生形态，统一
品牌视觉、文案口径与体验语言；macOS 补齐系统通知断层。本批为 Windows
端首个开发批（小T 开发席位），macOS 侧含通知模块。

**Why**：AirLane 纯原生初衷下，各平台惯例形态（macOS 菜单栏 agent /
Windows 主窗口+托盘）是原生的应有之义；「对齐」统一的是品牌与体验，
不是把两端做成同一个壳。

## 决策记录（BOSS 2026-12-09 拍板）

| 决策 | 结论 |
|---|---|
| 对齐程度 | **品牌统一级**（结构级/换皮级否决） |
| 功能缺口 | M1 **只补 macOS 通知**；其余功能差异进 M2 功能对齐批（台账见下） |
| 图标策略 | 界面图标各用平台体系（SF Symbols / Segoe Fluent）+ 统一样式规则；**App 图标双端同源** |
| 版本规划 | **M1=0.1 → M2=0.2 → 全部开发完毕发 1.0** |

## 对齐基准（可执行规范）

### A. App 图标同源

- 单一品牌源：`design-assets/airlane-app-icon.svg`（航空系主视觉，风格
  与 macOS 现占位「航空蓝纸飞机」一脉相承，正式稿由 BOSS 后续定稿或
  沿用升级）
- macOS 导出：`AppIcon.icns` 全尺寸
- Windows 导出：`AppIcon.ico` + Square44/71/150/310 + StoreLogo +
  Wide310x150 + SplashScreen 全套（覆盖备料分支现有 Tonarink 遗留资产）
- 菜单栏/托盘图标：macOS 用模板图（SF Symbol 系）；Windows 托盘用
  同源 ico 单色版

### B. 色彩与主题

- 强调色：双端均用**系统强调色**（现状已一致，固化为规范）
- 深浅色：双端跟随系统（macOS NSAppearance / Windows ElementTheme
  Default 档），不引入自定义品牌色板

### C. 文案口径

- 品牌词：UI 文案中产品名统一 `AirLane`（备料分支已达成，复核固化）
- 语气：简明友好、直陈功能；空态文案给下一步指引（对照双端现有空态
  逐一复核语气一致性）
- 语言集合维持现状：macOS 2 语 / Windows 6 语（不强制统一，M2 再议）
- 协议事实陈述保留：Windows resw 的「AirLane is an independent,
  unofficial implementation of the LocalSend protocol…」口径正确，保留

### D. macOS 系统通知（本批 macOS 侧唯一功能项）

引入 UserNotifications framework，三场景：

1. **接收到达**（接收策略 ask 档时）：通知含发送方/文件摘要 + Accept /
   Decline 动作；点击正文聚焦现有确认弹窗
2. **传输完成**（收/发）：通知含文件名/大小/耗时 + Show in Finder 动作
3. **传输失败**：通知含错误摘要

通知为 DropZone 视觉反馈的补充（非替代）；通知权限首启申请，与本地
网络权限弹窗同窗期出现，设置页加通知开关。

### E. 界面图标语义映射（双端对照规则）

同功能图标语义对应、各自平台体系实现：Receive（macOS
`arrow.down.doc` ↔ Windows Segoe `\uE701`）、Send（`paperplane.fill` ↔
`\uE724`）、History、Settings 等按勘察对照表逐一映射；样式规则：语义
色调一致（成功=绿/警示=黄/错误=红，用系统色）。

## 非目标

- 功能对齐（进 M2 台账，不在本批）
- 双端结构统一（范式相反是平台惯例，保留）
- 语言集合统一（macOS 2 语 / Windows 6 语维持）
- 自绘整套界面图标（平台体系足够）

## M2 功能对齐台账（0.2，BOSS 要求明确记录，不得静默丢弃）

**macOS 补**（Windows 已有）：Web 分享（WebShare 双页）、QR 码、PIN
（接收方加密验证）、收藏设备、任务栏角标对应（Dock 徽章）。

**Windows 补**（macOS 已有）：剪贴板持续同步、截图监视发送、受信任
设备体系、诊断三件套+日志导出、广播发送（Broadcast to All）。

完成定义：上述清单双端语义对等（实现形态允许平台惯例差异），版本
0.2。全部开发完毕（含双端打磨）发 1.0。

## 版本号落位

- macOS：`Info.plist` CFBundleShortVersionString = 0.1.0
- Windows：`Package.appxmanifest` Identity Version = 0.1.0.0（备料分支
  现为上游 2.1.0.0，本批落位）
- 版本规划入 README 状态节

## 验收标准

1. Windows 端视觉资产全套同源 AirLane（ico/磁贴/StoreLogo/Splash
   替换完成，grep Tonarink 遗留资产名清零）
2. 双端文案品牌口径与空态语气复核绿
3. macOS 通知三场景实测（需 BOSS 目视/操作配合）
4. macOS `swift build` + 六 SelfTests 绿；Windows `dotnet build
   AirLane.slnx` 零 error（小T 回执）
5. 双端版本号 0.1 落位
6. M2 功能对齐台账已在本文档与 GitHub issue 双落档（协作者可见）

## 留给实施计划核实

- Windows Reactor 组件落点：视觉资产替换的文件清单（Assets/ 全套）、
  文案复核涉及组件、托盘图标接线处
- macOS 通知模块落点：UserNotifications 接入位置（main.swift 事件
  泵/SettingsStore 开关联动）、通知权限申请时机
- 设计资产产出方式：SVG 源→icns（iconutil）与 SVG→ico/磁贴的生成
  工具链（本机产出，推 Gitee 供 Windows 取用）
- Windows 版本字段其他落点（csproj/程序集信息）
