# 界面对齐设计（形态对齐级，M1=0.1 Windows 开发批）

## 意图

双端形态对齐级对齐：Windows 端**托盘优先 + 主窗口管理台化**（复刻
macOS 的产品性格——安静驻留、点开即设备），统一品牌视觉、文案口径
与体验语言；macOS 补齐系统通知断层。本批为 Windows 端首个开发批，
macOS 侧含通知模块。

**Why**：双平台产品的灵魂是「同一个软件」的心智——两端日常操作路径
必须同构（常驻图标 → 点开 → 设备 → 拖拽/确认，深水区都是管理台）；
各说各的平台方言（菜单栏 vs 托盘）恰是纯原生的正确形态，不是做成
同一个壳。

## 决策记录（BOSS 2026-12-09 拍板）

| 决策 | 结论 |
|---|---|
| 对齐程度 | **形态对齐级**（二次拍板升级：品牌统一级基础上，Windows
托盘优先+主窗口管理台化——「同一个软件」心智；砍主窗口全托盘与
维持品牌统一级均否决） |
| 功能缺口 | M1 **只补 macOS 通知**；其余功能差异进 M2 功能对齐批（台账见下） |
| 图标策略 | 界面图标各用平台体系（SF Symbols / Segoe Fluent）+ 统一样式规则；**App 图标双端同源** |
| 版本规划 | **M1=0.1 → M2=0.2 → 全部开发完毕发 1.0** |

## 对齐基准（可执行规范）

### A. App 图标同源

- 单一品牌源：**入本仓 `design-assets/airlane-app-icon.svg`**（随分支进
  git，Gitee 推送为 Windows 侧消费通道）；航空系主视觉，风格与 macOS
  现占位「航空蓝纸飞机」一脉相承。产出节奏：本批先用占位升级版出全套
  并合流，BOSS 定稿后仅换源重导出（工具链就位后成本极低，验收不卡
  外部依赖）
- macOS 导出：`AppIcon.icns` 全尺寸（替换 macos/ 根现有 icns，来源
  关系自此唯一）
- Windows 导出：`AppIcon.ico` + Square44/71/150/310 **含全部
  scale-125/150/200/400 与 targetsize 16–256 及 altform 变体** +
  StoreLogo + Wide310x150 + SplashScreen 全套（同源一次生成，覆盖
  备料分支现有资产）
- Illustrations（空态/错误态 7 张）、JumpList 设备/文件类型图标（132
  件）、Lottie 动画（50 个）：**品牌中性资产，本批保留不替换**（记录
  落档，M2 如需再议）
- 菜单栏/托盘图标：macOS 用 SF Symbol 模板图；Windows 托盘用**同源
  ico**（保持现状消费方式；灰阶变体列为 M2 优化项）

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
   Decline 动作。**裁决语义（双入口互斥裁定）**：通知动作=快捷裁决
   通道，与现有 NSAlert 确认弹窗走**同一决策通道**（共享 continuation，
   先到先得）；通知动作触发时程序化终止 runModal 模态（`alert.window.
   close()`），runModal 返回后读取决策结果；点击通知正文=聚焦确认
   弹窗（不裁决）
2. **传输完成**（收/发）：通知含文件名/大小/耗时 + Show in Finder
   动作（收=揭示接收目标文件；发=揭示源文件）
3. **传输失败**：通知含错误摘要（实测制造方式：发送方中途取消或断网）

**前提修正（本批内修复）**：`RuntimeConfiguration.normalized()` 将
`.ask` 接收策略归一化为 `.fullAccess`（跨重启丢失 + 安全语义静默
降级，实码 RuntimeConfiguration.swift:116）——本批在通知模块内修复：
GUI 持久化保留 `.ask` 原值，仅无头/CLI 上下文降级。

通知为 DropZone 视觉反馈的补充（非替代）；通知权限启动时申请
（与首次发现流程同一启动周期）；设置页加通知开关。**实测形态**：三
场景验收必须用 `build.sh` 打包的 `dist/AirLane.app`（swift run 无
bundle 身份，通知授权/动作不可靠）。

### E. 界面图标语义映射（双端对照规则）

同功能图标语义对应、各自平台体系实现；样式规则：语义色调一致（成功=
绿/警示=黄/错误=红，用系统色）。全量映射表：

| 功能语义 | macOS（SF Symbol） | Windows（Segoe Fluent） |
|---|---|---|
| 接收 Receive | `arrow.down.doc` | `\uE701` |
| 发送 Send | `paperplane.fill` | `\uE724` |
| 历史 History | `clock.arrow.circlepath` | `\uE81C` |
| 设置 Settings | `gearshape` | `\uE713` |
| 设备 Devices | `desktopcomputer`/`iphone` | `\uE7F4`（按 deviceType 分） |
| 传输中 Transferring | `arrow.triangle.2.circlepath` | `\uE725` |
| 完成 Success | `checkmark.circle.fill` | `\uE73E` |
| 错误/失败 Error | `exclamationmark.triangle.fill` | `\uE7BA` |
| 剪贴板 Clipboard | `doc.on.clipboard` | `\uE77B` |
| 文件/文件夹 | `doc`/`folder` | `\uE7C3`/`\uE8B7` |
| 拖放 Drop | `square.and.arrow.down` | `\uE7A7` |
| 搜索/发现 Discover | `magnifyingglass` | `\uE721` |
| 信任/验证 Trust | `checkmark.seal` | `\uE785` |
| 二维码 QR | `qrcode` | `\uE8E9` |
| 广播 Broadcast | `dot.radiowaves.left.and.right` | `\uE789` |
| Web 分享 WebShare | `safari`/`link` | `\uE774` |
| 通知 Notifications | `bell` | `\uEA8F` |
| 网络 Network | `wifi` | `\uE701` |
| 刷新 Refresh | `arrow.clockwise` | Refresh |
| 退出 Quit | `power` | PowerButton |
| 等待确认 Waiting | `hourglass` | HourGlass |
| 停止 Stop | `stop.circle` | Stop |
| 收藏 Favorite | `star`/`star.fill` | FavoriteStar/FavoriteStarFill |
| 忘记设备 Forget | `xmark.circle.fill` | Cancel |
| 当前目标 Selected | `checkmark` | CheckMark |

（表为规范基线；实施中遇到未列语义，按「语义对应+平台体系」原则补
行并回写本表。状态栏菜单批新增末七行——刷新/退出/等待确认/停止/
收藏/忘记设备/当前目标；Windows 列为 Segoe Fluent 语义对应名，码位
由 Windows 席位核实后填，不凭印象写。）

### F. 形态对齐（Windows 端行为与信息架构）

- **默认启动到托盘**：不弹主窗口（现有「最小化到托盘」行为升级为
  默认；用户可经设置恢复「启动开主窗口」，偏好可逆）
- **托盘 flyout = 日常主界面**：附近设备 + 拖文件到设备行直发 + 传输
  卡 + 历史两 Tab——对齐 macOS 菜单栏下拉的心智模型（点开即设备、
  拖拽即发）
- **主窗口重定位为管理台**：角色对齐 macOS 设置窗口（深水区：History
  / Settings / Network 管理面）。现有 Receive/Send 页**保留不砍**（管
  理台可达全部功能），但日常操作路径以 flyout 为第一入口（使用引导
  与默认行为收敛，非功能删减）
- **视觉语言统一**：flyout 紧凑设备行样式与 macOS 菜单设备项同构
  （图标+名称+状态点+在线指示）；Mica ↔ 毛玻璃为各平台对应材质；
  主窗口标题/导航定位文案向「管理台」语义微调（可选，非阻塞）

## 非目标

- 功能对齐（进 M2 台账，不在本批）
- 双端 UI 框架结构统一（菜单栏 vs 主窗口框架范式保留——对齐的是行为
  形态与心智，不是把 Windows 做成无窗口应用）
- 砍 Windows 主窗口页面（Receive/Send 管理台可达性保留）
- 语言集合统一（macOS 2 语 / Windows 6 语维持）
- 自绘整套界面图标（平台体系足够）

## M2 功能对齐台账（0.2，BOSS 要求明确记录，不得静默丢弃）

**macOS 补**（Windows 已有）：Web 分享（WebShare 双页）、QR 码、PIN
（接收方加密验证）、收藏设备、任务栏角标对应（Dock 徽章）、后台接收
（macOS 常驻 agent 天然后台化，已具对等——仅记录甄别结论，不作缺口）。

**Windows 补**（macOS 已有）：剪贴板持续同步、截图监视发送、受信任
设备体系、诊断三件套+日志导出、广播发送（Broadcast to All）。

完成定义：上述清单双端语义对等（实现形态允许平台惯例差异），版本
0.2。全部开发完毕（含双端打磨）发 1.0。

## 版本号落位

- macOS：`Info.plist` CFBundleShortVersionString = 0.1.0、
  CFBundleVersion = 100；**Bundle ID 定稿 `com.airlane.mac`（替换占位
  `com.example.AirLane`），定稿先于通知模块合入**（通知授权与 bundle
  id 绑定，避免权限重置返工）
- Windows：`Package.appxmanifest` Identity Version = 0.1.0.0、csproj
  `<Version>` 0.1.0（备料分支现均为上游 2.1.x，本批落位）
- 版本规划入 README 状态节

## 验收标准

1. **Windows 形态对齐落地**：默认启动到托盘（无主窗口弹出，小T 回执
   实测）；托盘 flyout 为日常操作第一入口（设备列表/拖拽直发可用）
2. Windows 端视觉资产全套同源 AirLane：**内容级判据**——小T 回执截图
   对照（磁贴/托盘/Store 图标含 AirLane 视觉）+ 导出记录（生成命令 +
   产物 hash）随分支提交；grep 资产名为辅助（资产名全为通用名，
   grep 单独通过不构成验收）
3. 双端文案品牌口径与空态语气复核绿
4. macOS 通知三场景实测（需 BOSS 目视/操作配合；触发方式见 D 节，
   用 build.sh 产物 `dist/AirLane.app` 实测；场景 1 前提=ask 档修复后
   重启仍为 ask）
5. macOS `swift build` + 六 SelfTests 绿；Windows `dotnet build
   AirLane.slnx` 零 error + `dotnet test` 测试工程绿（小T 回执）
6. 双端版本号 0.1 落位（含 macOS bundle id 定稿）
7. M2 功能对齐台账已在本文档与 GitHub issue 双落档（协作者可见）

## 留给实施计划核实

- Windows Reactor 组件落点：视觉资产替换的文件清单（Assets/ 全套含
  变体）、文案复核涉及组件、托盘图标接线处
- macOS 通知模块落点：UserNotifications 接入位置（main.swift 事件
  泵/SettingsStore 开关联动）、通知权限申请时机、**决策通道与
  runModal 终止的具体实现**（C1 裁定的代码落点）
- macOS 菜单栏模板图落点：main.swift:2244 菜单栏图标补
  `isTemplate = true`
- 通知开关字段迁移：RuntimeConfiguration 新增 `notificationsEnabled`
  的版本兼容处理（现 `airLaneConfigurationVersion = 1`，decode 严格）
- Windows 强调色实际来源复核（代码无 AccentColor 引用，「系统强调
  色」规范需实证 Windows 侧消费路径）
- 设计资产产出方式：SVG 源→icns（iconutil）与 SVG→ico/磁贴的生成
  工具链（本机产出，推 Gitee 供 Windows 取用）
- Windows 版本字段其他落点（csproj/程序集信息）
