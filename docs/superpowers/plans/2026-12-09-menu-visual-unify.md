# macOS 状态栏菜单视觉统一 实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 按已评审设计稿把状态栏 NSMenu 收拢为「品牌头置顶 + 设备卡片 + 带图标行」的统一视觉语言，接上断路的传输进度卡片，胶囊/行序/命中等可测判定下沉到现有 SelfTest 库 target。

**Architecture:** 三层分工——`AirLaneConsoleSupport` 承载菜单纯逻辑（几何常量、296×30 命中判定、纯数据行模型构造器），`AirLaneRuntimeCore` 承载 `ReceivePolicy` 的胶囊呈现映射（与枚举同家、编译器保证穷尽），app target 的 AppKit 视图族（`UI/` 目录）只绘制不判定。菜单构建代码从 main.swift（6392 行）迁出到 `UI/StatusMenuController.swift`（AppDelegate extension），迁移与新视觉分属不同提交。仍是原生 NSMenu：动作行保留 action/target/keyEquivalent，设备行保持无 action、点击靠视图派发。

**Tech Stack:** Swift 6.1（SwiftPM，macOS 15 起）、AppKit（NSMenu/NSView 自绘行）、SF Symbols、无新增外部依赖。

**Spec:** `docs/superpowers/specs/2026-12-09-menu-visual-unify-design.md`（唯一事实来源；执行者计划与设计稿两份都读，含第 8 节状态矩阵与验收标准）

## Global Constraints

- 验证口径：`cd macos && swift build` 零 error；六个 SelfTests 逐个实跑 `swift run AirLaneRuntimeCoreSelfTests` / `swift run AirLaneUpdaterSelfTests` / `swift run AirLaneDragHandoffSelfTests` / `swift run AirLaneAutomationSupportSelfTests` / `swift run AirLaneConsoleSupportSelfTests` / `swift run AirLaneDiscoverySupportSelfTests`；`swift test` 不作口径（executableTarget 报 no tests found）。
- **禁止运行 `bash build.sh`**（它会杀掉并重启 BOSS 正在使用的 AirLane 实例）；禁止启动任何 AirLane.app 实例；禁止 `swift run AirLane`；禁止设置 `AIRLANE_SELFTEST_LOOPBACK`。打包（build.sh）与真机目视由协调席在 BOSS 发令后进行，本计划所有「人工核对」步骤均由协调席执行，不在施工任务内。
- 禁 amend 已有 commit、force push、`--hard reset`；commit message 规范 `<type>(<scope>): <中文描述>`（type=feat|fix|docs|refactor|test|chore，scope=macos|windows|shared|docs），写最终结论、禁过程叙事；白名单 `git add` 显式文件清单，禁 `git add -A`。
- ClashBarX 是 GPLv3，**只参考设计规格，不复制其任何代码**；合流评审时核对。
- 不新增 SelfTest target（总数保持 6）；新用例加进对应现有 SelfTests。
- 新命名先入 `docs/NAMING.md` 宪章再用（本计划全部新名见任务 1 清单）。
- 行为变化只限设计稿「决策记录」四条延伸裁定（分组呈现、传输进度接线、点击反馈、空态）；除此之外任何动作的选择器与触发条件不变。
- 分支：全程在 `feature/menu-visual-unify`；实现开始前合入 `feature/m2b-macos` 最新提交；完成后由协调席并回。
- 文案：英文原文为键、中文入 `AirLaneLocalization.simplifiedChinese`；胶囊措辞与设置页分段名有意不同词，不得「修正」一致。
- 不复制设计稿未定数值凭空发明：所有视觉常量以设计稿给定值为准，真机微调只发生在阶段 4 任务 11 的既定范围内。

## Review Focus

设计稿隐含、但无任务测试覆盖、最可能坑到使用者的五类输入与情形（对应用测试已补进归属任务）：

1. **新布局下星标/关闭点击错位或吞点击**——布局从 240×40 变 296×30 后，沿用旧矩形常量会让用户点星标命中行主体（触发不想要的连接）或点不到关闭。合理期待：按钮区域精准、按钮未渲染时该区域落穿为行主体。→ 任务 2 的 `AirLaneConsoleSupportSelfTests` 命中用例（落穿、重叠区归属、行外 none、上下边缘容差）。
2. **同名冲突组展开**——同组多台同名候选时计数、行数、每行独立对勾/忘记键容易算错。合理期待：每个候选一行、N 按行计、同组 forgetKey 一致。→ 任务 4 状态矩阵用例 `testConflictGroupExpansion`。
3. **空态与搜索行边界**——「卡片内没有任何设备行」才显示搜索行，广播行恒在；收藏或已知有行时绝不显示搜索行。合理期待：有任一设备行（含冲突候选行）即无搜索行。→ 任务 4 用例 `testSearchingRowAppearsOnlyWhenCardIsEmpty`。
4. **胶囊文案与设置页分段名同词化**（「修正」诱惑）——胶囊四态是独立成句的面向状态说法。合理期待：四键精确为 `Auto accept` / `Ask first` / `Trusted only` / `Receiving off`，不与设置分段键混用。→ 任务 3 的 `AirLaneRuntimeCoreSelfTests` 精确字符串断言。
5. **多条并行传输把菜单撑出屏幕**——批量广播发送时可能同时 4+ 条传输。合理期待：逐行最多 3 条、超出聚合为一行且计数不静默丢失。→ 任务 4 用例 `testTransferRowsCapAtThreeWithOverflow`。

---

## 阶段总览（长线开发，四阶段，每阶段末可独立验收）

| 阶段 | 任务 | 阶段交付物（验收物） |
|---|---|---|
| 一、地基与纯逻辑 | 1–5 | 命中判定按 296×30 重定义、胶囊映射、行模型构造器全部带 SelfTest 全绿；菜单构建迁出 main.swift；菜单行为与观感零变化（命令口径验收，不打包） |
| 二、头部与动作区视觉 | 6–7 | 品牌头+胶囊、底栏、等待行、带图标动作行/底部行接入菜单：菜单上下部新视觉（目视并入打包目视，设备区暂保持旧观感） |
| 三、设备卡与全菜单切换 | 8–10 | 设备单行卡+广播行+分组标题、setupMenu 行模型化、传输卡接线与点击原位反馈：全菜单新视觉+四条延伸裁定行为（目视并入打包目视） |
| 四、本地化、无障碍、门禁与验收 | 11–14 | 本地化全覆盖、VoiceOver 三操作、残留门禁 grep 零命中、E 节回写、BOSS 人工核对清单（打包目视：全计划一次，任务 13 之后） |

---

### Task 1: 分支对齐、行号锚点复核与命名入宪

**Files:**
- Modify: `docs/NAMING.md`（新增「macOS 状态栏菜单组件」小节）
- Git: `feature/menu-visual-unify` 合并 `feature/m2b-macos`（merge，不 rebase——本分支已有提交，rebase 后推送需 force，触红线）

**Interfaces:**
- Consumes: `feature/m2b-macos` 已合入的缺陷修复批（`0a2cc8a`…`de9a992`）、评审修正 `927f2e0`、设置面文案与剪贴板反馈批（`a7b1644`、`ae8acc7`、`f767150`、`ca90ff4`）、Web 分享地址行批（`82da18b`…`39a6498`，含 `WebShareAddressMenuItemView` 与「Copy Access Address」「Copied」两键入表；由协调席确认已合入后才开始本任务）。
- Produces: 全部新命名入宪，后续任务直接使用：`MenuMetrics`、`ReceiveStatusTint`、`StatusMenuSnapshot`、`StatusMenuRow`、`StatusMenuRowPlan`、`StatusMenuDeviceGroup`、`StatusMenuDeviceCandidate`、`StatusMenuDeviceRowModel`、`StatusMenuDeviceRowState`、`StatusMenuCardLayout`、`StatusMenuAction`、`StatusMenuWebShareMode`、`StatusMenuTransferCard`、`BrandHeaderMenuItemView`、`ReceiveStatusCapsuleView`、`ActionMenuItemView`、`FooterMenuItemView`、`BroadcastMenuItemView`、`WebShareAddressMenuItemView`（已存在——随 `feature/m2b-macos` 合入的地址行视图，非本批新建，命名已随地址行批入宪）、`StatusMenuController.swift`（文件名）、`refreshOpenMenuRowStates()`（方法名）、`ReceivePolicy.menuStatusTextKey` / `ReceivePolicy.menuStatusTint`（扩展成员）。

- [ ] **Step 1: 确认前置并合并**

协调席确认 `feature/m2b-macos` 已合入缺陷修复批（`0a2cc8a`…`de9a992`）、评审修正 `927f2e0`、设置面文案与剪贴板反馈批（`a7b1644`、`ae8acc7`、`f767150`、`ca90ff4`）、Web 分享地址行批（`82da18b`…`39a6498`）后，执行 `git merge feature/m2b-macos`（在 `feature/menu-visual-unify` 上）。若与设计稿提交 `0ac1859` 冲突，以 m2b 侧代码为准解决后保留设计稿文档。

- [ ] **Step 2: 复核设计稿行号锚点**

设计稿锚点基于 `ab456ec`，合并后行号会漂移。逐项在本工作树重新定位并核对语义未变（设计稿描述的代码行为仍在）：

| 设计稿锚点 | 合并前位置（本计划勘察值） |
|---|---|
| `setupMenu()` | `macos/Sources/AirLane/main.swift:3534` |
| `addGroupMenuEntries` | `main.swift:3502` |
| `addDeviceItem` | `main.swift:3703` |
| `updateMenu()` | `main.swift:3749` |
| `menuWillOpen` / `menuDidClose` | `main.swift:4718` / `4723` |
| `handleDeviceClick` | `main.swift:4750` |
| `toggleFavoriteDeviceGroup` / `forgetDevice` | `main.swift:4800` / `4810` |
| `RequestIndicatorView` | `main.swift:4918` |
| `transferProgressMenuItem`（声明与唯一消费） | `main.swift:83`、`2778-2780` |
| `isMinimizedToMenu`（置位点） | `main.swift:79`、`2468`、`2751`、`2815`、`2854` |
| 传输进度回调（`fileSender.setOnProgress`） | `main.swift:2771-2783` |
| `handleRuntimeEvent`（双向传输事件泵） | `main.swift:2090-2123` |
| `connectingSelectionKey` / `selectedDeviceGroupKey` didSet | `main.swift:298` / `275` |
| 设备分组过滤（favorite/known/other） | `main.swift:3601-3663` |
| `VersionMenuItemView` 引用 | `main.swift:3686-3688`（唯一引用） |
| 旧搜索键 | `main.swift:3653` + `UI/AirLaneLocalization.swift:236` |
| 硬编码 Offline / 收藏 / 忘记 | `UI/DeviceMenuItemView.swift:168`、`109-111`、`122`、`249-251` |
| 硬编码 "Sending to …" | `UI/TransferProgressMenuView.swift:17` |

发现任何语义偏差（函数已不存在、行为与设计稿描述不符）即停下上报协调席，不得擅自改设计。复核后的行号锚点表写进任务回执，后续任务里出现的行号以该表为准（计划内的行号是 `ab456ec` 时的勘察值，合并后会漂移）。

- [ ] **Step 3: 新名入宪**

在 `docs/NAMING.md` 组件命名映射表下新增小节「macOS 状态栏菜单组件」，列全 Step Interfaces 清单中的名字。命名全部为技术标识（英文直白），符合宪章「代码层用技术标识、动作零隐喻」规则；无需新航空隐喻词。`WebShareAddressMenuItemView` 已随地址行批先行入宪（隐喻列「—」），本任务无需重复登记。

- [ ] **Step 4: 提交**

```bash
git add docs/NAMING.md
git commit -m "docs(docs): 状态栏菜单视觉统一新组件命名入宪"
```

（merge 本身若产生 merge commit 由 git 自动生成，无需手工 message。）

---

### Task 2: 菜单几何常量与 296×30 命中判定重定义（TDD）

设计稿第 1、5、6 节：全菜单单一宽度常量；设备行单行 30 高；星标/关闭/容差按新布局重定义。关闭按钮显隐只切图形、区域恒占位（不落穿），关闭未渲染（不可忘记的行）时落穿为行主体——落穿语义保持不变。

**Files:**
- Create: `macos/Sources/AirLaneConsoleSupport/MenuMetrics.swift`
- Modify: `macos/Sources/AirLaneConsoleSupport/DeviceRowHitTesting.swift`
- Test: `macos/Tests/AirLaneConsoleSupportSelfTests/main.swift`

**Interfaces:**
- Consumes: 无（首个纯逻辑任务）。
- Produces:
  - `public enum MenuMetrics`（`AirLaneConsoleSupport`）：`menuWidth: CGFloat = 296`、`deviceRowHeight: CGFloat = 30`、`actionRowHeight: CGFloat = 28`、`brandHeaderHeight: CGFloat = 58`、`transferRowHeight: CGFloat = 40`、`cardPadding: CGFloat = 3`、`cardCornerRadius: CGFloat = 10`、`highlightInsetX: CGFloat = 6`、`highlightInsetY: CGFloat = 1`、`highlightCornerRadius: CGFloat = 6`（行内高亮圆角全菜单统一为 6，见设计稿第 3 节；不设单独的设备行高亮圆角常量）。
  - `DeviceRowHitTesting` 常量重定义（值从 `MenuMetrics` 派生）：`rowBounds = (0, 0, 296, 30)`；`favoriteButtonRect = (268, 7, 16, 16)`（最右）；`forgetButtonRect = (247, 7, 16, 16)`（星标左侧、固定占位）；`hitTolerance = 8` 不变。`target(at:canForget:hasFavorite:)` 与 `isActionEnabled(_:stateOffline:)` 签名不变（任务 8 的视图直接沿用）。
  - 新重叠裁定：两容差区重叠时**星标（最右侧控件）赢**——星标常驻可见、点击预期最强；旧「左按钮赢」是旧布局左星右叉的镜像，布局反转后跟随反转。写进代码注释与用例断言。

- [ ] **Step 1: 写失败测试**

几何定义（与实现口径一致，写在用例注释里）：**按钮矩形** = 控件 16×16 的绘制矩形（星标 `(268, 7, 16, 16)`、关闭 `(247, 7, 16, 16)`，行视图本地坐标系，原点左下角）；**容差区** = 按钮矩形向四周各外扩 8pt 的矩形（`insetBy(dx: -hitTolerance, dy: -hitTolerance)`，即星标区 x∈[260, 292)、关闭区 x∈[239, 271)、y∈[-1, 31)）。判定先查星标区、再查关闭区，先匹配者返回（星标赢）；`CGRect.contains` 为半开区间，边界断言用 ±0.5 偏移避开精确边界。

在 `AirLaneConsoleSupportSelfTests/main.swift` 更新 `testDeviceRowHitTestingTargetsAndEnablement`（每条断言写死 `canForget`/`hasFavorite` 取值，边界断言一律隔离禁用反方向控件——既有用例对边界断言正是靠这个成立的，写法参照该测试既有的容差边界段）：
- 中心命中（双 true）：`favoriteCenter = (276, 15)` → `.favoriteButton`；`forgetCenter = (255, 15)` → `.forgetButton`；`bodyPoint = (43, 15)` → `.rowBody`（沿用「中心/落穿/行外 none」既有断言结构，坐标换新值）；
- 落穿：`hasFavorite: false` 时点星标中心 → `.rowBody`；`canForget: false` 时点关闭中心 → `.rowBody`；
- 星标左缘（`hasFavorite: true, canForget: false`）：`(260.5, 15)` → `.favoriteButton`（容差区内 0.5）；`(259.5, 15)` → `.rowBody`（容差区外 0.5）；
- 关闭右缘（`canForget: true, hasFavorite: false`）：`(270.5, 15)` → `.forgetButton`（容差区内 0.5）；`(271.5, 15)` → `.rowBody`（容差区外 0.5）；
- **重叠区**：`overlapPoint = (263.5, 15)`（星标区 260–292 与关闭区 239–271 的交集内）双 true → `.favoriteButton`（星标赢，先匹配者返回）；
- 行外（双 true）：`(-1, 15)` 与 `(296.5, 15)` → `.none`；
- 上下边缘容差（`hasFavorite: true, canForget: false`）：`(276, 0.5)` 与 `(276, 29.5)` → `.favoriteButton`（±8 y 容差覆盖整行高）；
- 保留 enablement 矩阵断言不变（offline 只挡 rowBody）。

- [ ] **Step 2: 跑到失败**

Run: `cd macos && swift run AirLaneConsoleSupportSelfTests`
Expected: FAIL，`deviceRowHitTestingTargetsAndEnablement` 报某条命中断言不匹配（旧常量 240×40/165/186）。

- [ ] **Step 3: 最小实现**

新建 `MenuMetrics.swift`（纯常量 enum，`import CoreGraphics`）；`DeviceRowHitTesting` 的 `rowBounds`/`favoriteButtonRect`/`forgetButtonRect` 改为按 `MenuMetrics` 值定义，判定顺序维持现状的先查星标区、再查关闭区（先匹配者返回——现状代码即此顺序，本任务只换矩形常量并把「星标赢」的注释按布局反转后的语义改写）。

- [ ] **Step 4: 跑到通过**

Run: `cd macos && swift build && swift run AirLaneConsoleSupportSelfTests`
Expected: build 零 error；`AirLaneConsoleSupportSelfTests passed`。其余五个 SelfTests 顺跑一遍全绿（后续每个任务同此，不再重复写）。

- [ ] **Step 5: 提交**

```bash
git add macos/Sources/AirLaneConsoleSupport/MenuMetrics.swift macos/Sources/AirLaneConsoleSupport/DeviceRowHitTesting.swift macos/Tests/AirLaneConsoleSupportSelfTests/main.swift
git commit -m "feat(macos): 菜单行命中判定与几何常量按 296×30 单行布局重定义"
```

---

### Task 3: 接收状态胶囊映射进 AirLaneRuntimeCore（TDD）

设计稿第 2 节：四态映射做成可测纯逻辑。**落点裁定（设计稿「留给实施计划核实」）**：放 `AirLaneRuntimeCore`（`ReceivePolicy` 同家）——switch 穷尽性由编译器保证（未来加档不会漏更新映射）；不新增模块依赖（`AirLaneConsoleSupport` 若承载需新增对 RuntimeCore 的依赖，破坏其零依赖定位）；文案键与语义色枚举均为纯数据，不引入 AppKit。语义色到 `NSColor` 的映射留在 app 视图层（4-case switch）。

**Files:**
- Modify: `macos/Sources/AirLaneRuntimeCore/RuntimeConfiguration.swift`（`ReceivePolicy` extension 与新枚举）
- Test: `macos/Tests/AirLaneRuntimeCoreSelfTests/main.swift`

**Interfaces:**
- Consumes: `ReceivePolicy`（既有四 case）。
- Produces:
  - `public enum ReceiveStatusTint: String, Equatable, Sendable { case green, amber, accent, red }`；
  - `public extension ReceivePolicy`：`var menuStatusTextKey: String`（四档依次 `"Auto accept"` / `"Ask first"` / `"Trusted only"` / `"Receiving off"`）、`var menuStatusTint: ReceiveStatusTint`（依次 `.green` / `.amber` / `.accent` / `.red`）。
  - 视图层映射约定（任务 6 消费）：`.green → .systemGreen`、`.amber → .systemYellow`、`.accent → .controlAccentColor`、`.red → .systemRed`。

- [ ] **Step 1: 写失败测试**

在 `AirLaneRuntimeCoreSelfTests` 新增 `testReceivePolicyMenuStatusPresentation()`（静态同步函数，加入 main 调用列表）：四档逐一断言 `menuStatusTextKey` 精确字符串与 `menuStatusTint` 枚举值；并断言四键与设置页分段键 `"Full Access"` / `"Trusted Only"` / `"Off"` / `"Ask"` 不同词（防同词化回退——胶囊独立成句的口径，见设计稿第 11 节说明）。

- [ ] **Step 2: 跑到失败**

Run: `cd macos && swift run AirLaneRuntimeCoreSelfTests`
Expected: 编译 FAIL（`menuStatusTextKey` 不存在）。

- [ ] **Step 3: 最小实现**

在 `RuntimeConfiguration.swift` 里按 Produces 定义枚举与 extension（纯数据，无 UI import）。

- [ ] **Step 4: 跑到通过**

Run: `cd macos && swift build && swift run AirLaneRuntimeCoreSelfTests`
Expected: `AirLaneRuntimeCoreSelfTests passed`。

- [ ] **Step 5: 提交**

```bash
git add macos/Sources/AirLaneRuntimeCore/RuntimeConfiguration.swift macos/Tests/AirLaneRuntimeCoreSelfTests/main.swift
git commit -m "feat(macos): 接收策略四档的菜单胶囊呈现映射"
```

---

### Task 4: 状态菜单行模型构造器（TDD，状态矩阵全覆盖）

设计稿第 1 节骨架 + 第 8 节状态矩阵：「哪些行在什么条件下出现」下沉为纯数据构造器。app 的 `Device`/`DeviceGroupViewModel` 在 app target，不可被库 target 引用，故快照自带纯数据镜像。

**Files:**
- Create: `macos/Sources/AirLaneConsoleSupport/StatusMenuRowPlan.swift`
- Test: `macos/Tests/AirLaneConsoleSupportSelfTests/main.swift`

**Interfaces:**
- Consumes: `MenuMetrics`（本任务只用到「设备行为空时不输出设备行」的判断，不消费几何值——几何仅供视图）。
- Produces（全部 public、Equatable、Sendable，`import Foundation`）：
  - `struct StatusMenuSnapshot`：`receiveStatusTextKey: String`（app 层用 `ReceivePolicy.menuStatusTextKey` 填好传入——行模型钉文案键与行序，tint 是纯视觉由胶囊视图直接从 policy 算）、`isRequestingInBackground: Bool`、`webShareActive: Bool`、`webShareMode: StatusMenuWebShareMode`、`webShareAddress: String?`、`webShareListenError: String?`（地址行的完整 URL 与监听失败文案）、`favoriteGroupKeys: Set<String>`、`knownGroupKeys: Set<String>`、`selectedGroupKey: String`、`broadcastKey: String`、`connectingKey: String?`、`deviceGroups: [StatusMenuDeviceGroup]`、`transfersInProgress: [StatusMenuTransferCard]`（按开始时间升序传入，构造器截断）；
  - `enum StatusMenuWebShareMode { case share, receive }`；
  - `struct StatusMenuTransferCard { let id: UUID; let isOutgoing: Bool; let peerName: String }`；
  - `struct StatusMenuDeviceGroup { var key: String; var title: String; var subtitle: String; var deviceType: String; var isConflict: Bool; var primaryID: String; var candidates: [StatusMenuDeviceCandidate] }`；
  - `struct StatusMenuDeviceCandidate { var id: String; var actionKey: String; var subtitle: String; var isOnline: Bool }`；
  - `enum StatusMenuDeviceRowState { case idle, connecting, current, offline }`；
  - `struct StatusMenuCardLayout: OptionSet`（`cardTop`、`cardBottom`、`startsGroup`——视图据此画卡片边缘与组间分隔线）；
  - `struct StatusMenuDeviceRowModel { var actionKey: String; var groupKey: String; var forgetKey: String; var title: String; var subtitle: String; var deviceType: String; var isFavorite: Bool; var canForget: Bool; var state: StatusMenuDeviceRowState; var cardLayout: StatusMenuCardLayout }`；
  - `enum StatusMenuAction { case sendClipboard, sendFiles, webShareFiles, webReceive, openSettings, refreshDevices, quit }`（图标/快捷键映射归 app 层）；
  - `enum StatusMenuRow`：`case brandHeader(receiveStatusTextKey: String)`、`case requestIndicator`、`case transferProgressCard(rows: [StatusMenuTransferCard], overflowCount: Int)`、`case action(StatusMenuAction)`、`case webShareStatus(mode: StatusMenuWebShareMode)`、`case webShareAddress(address: String?, listenError: String?)`、`case stopWebShareAction`、`case sectionHeader(textKey: String, count: Int)`、`case deviceRow(StatusMenuDeviceRowModel)`、`case searchingDevices(cardLayout: StatusMenuCardLayout)`、`case broadcastRow(isCurrentTarget: Bool, cardLayout: StatusMenuCardLayout)`（两个 case 的 `cardLayout` 由构造器按卡片边缘归属算法填好）、`case footer`、`case separator`；
  - `enum StatusMenuRowPlan { static func rows(for snapshot: StatusMenuSnapshot) -> [StatusMenuRow] }`。
- 行序契约（构造器内部算法，与设计稿第 1 节骨架一字对应）：`brandHeader` → `separator` →（`transfersInProgress` 非空时 `transferProgressCard`，行数上限 3、超出计 `overflowCount`）→（`isRequestingInBackground` 时 `requestIndicator`）→ `separator` → `action(.sendClipboard)`、`action(.sendFiles)`、`action(.webShareFiles)`、（`webShareActive` 为真：`webShareStatus(mode)` + `webShareAddress(address:listenError:)` + `stopWebShareAction`——地址行在状态行与停止行之间；否则 `action(.webReceive)`）→ `separator` → `sectionHeader(textKey: "Devices", count: N)` → 设备卡行序列（收藏组→已知组→其他组；每组：冲突组逐候选展开多行、非冲突单行；相邻组都有行时后组首行 `cardLayout` 含 `startsGroup`；卡内无任何设备行时输出 `searchingDevices(cardLayout:)` 代替设备行）→ `broadcastRow(isCurrentTarget: selectedGroupKey == broadcastKey, cardLayout:)` → `separator` → `action(.openSettings)`、`action(.refreshDevices)`、`action(.quit)` → `separator` → `footer`。相邻 `separator` 去重：品牌头之后那条与动作区之前那条之间没有任何行（既无传输卡也无等待行）时，只输出一条 `separator`。
- 卡片边缘归属（`cardLayout` 填法）：`cardTop` 归卡片第一行——有设备行时为首个设备行，无设备行时为搜索行（只有卡内首行含 `cardTop`）；`cardBottom` 归卡片最后一行，恒为广播行（`broadcastRow` 的 `cardLayout` 恒含 `cardBottom`），末个设备行不标 `cardBottom`。设备行与广播行之间不画细分隔线；搜索行与广播行之间也不画。
- 行状态规则：`isOnline == false` → `.offline`（优先）；`connectingKey == actionKey` → `.connecting`；`selectedGroupKey == groupKey` 且该行是组的呈现行（非冲突组的单行，或冲突组中 `id == primaryID` 的候选行）→ `.current`；否则 `.idle`。`canForget`：收藏组行 = `knownGroupKeys.contains(key) || selectedGroupKey == key`；已知组 = true；其他组 = false（与现状 `setupMenu()` 3601-3663 的过滤口径一致）。`N`（分组标题计数）= 设备卡内设备行数（含冲突展开行，不含搜索行与广播行；无设备时 0）。

- [ ] **Step 1: 写失败测试**

在 `AirLaneConsoleSupportSelfTests/main.swift` 新增测试组（挂进 tests 列表），快照工厂辅助 `func makeSnapshot(…)` 用命名参数默认值（全空态默认）。用例与断言：

- `testEmptySnapshotShowsSearchingAndBroadcast`：全空快照 → 行序列恰为 `[brandHeader("…") , separator, action(.sendClipboard), action(.sendFiles), action(.webShareFiles), action(.webReceive), separator, sectionHeader("Devices", 0), searchingDevices, broadcastRow(false), separator, action(.openSettings), action(.refreshDevices), action(.quit), separator, footer]`（品牌头键与快照同值；`searchingDevices` 的 `cardLayout` 含 `cardTop`、`broadcastRow` 的含 `cardBottom`；品牌头后与动作区前两条 separator 之间既无传输卡也无等待行，去重只输出一条——这正是相邻 separator 去重规则的用例）；
- `testRequestingIndicatorAndTransferCardOrder`：`isRequestingInBackground = true` + 1 条传输 → `brandHeader` 后依次 `separator`、`transferProgressCard(rows:[…], overflowCount: 0)`、`requestIndicator`、`separator`（传输卡在等待行之上）；卡内 1 行的 `id/peerName/isOutgoing` 直传；
- `testTransferRowsCapAtThreeWithOverflow`：4 条传输 → `rows.count == 3`（前 3 条按传入序）且 `overflowCount == 1`；5 条 → `overflowCount == 2`；
- `testWebShareActiveReplacesWebReceiveRow`：`webShareActive = true` 两种 mode 各一次 → `webShareStatus(mode)` + `stopWebShareAction` 出现、`action(.webReceive)` 不出现；未激活 → 只有 `action(.webReceive)`；
- `testWebShareAddressRowBetweenStatusAndStop`：`webShareActive = true` 且 `webShareAddress = "http://192.168.1.4:53319"` → `webShareStatus(mode)` 之后、`stopWebShareAction` 之前恰为 `webShareAddress(address: 同值, listenError: nil)`；未激活（快照仍带地址数据）→ 行序列不出现 `webShareAddress`；`webShareListenError = "端口被占用"` 非空 → 该行携带 `listenError: 同值`（地址照传，视图按错误优先呈现，交互语义见任务 7）；
- `testDeviceCardOrderingAndGroupSeparators`：快照给 1 收藏 + 2 已知 + 1 其他（各 1 行）→ 设备行顺序收藏→已知 1→已知 2→其他；仅「其他组」首行与「已知组」首行含 `startsGroup`（收藏组是卡首不标）；卡首行（收藏组行）的 `cardLayout` 含 `cardTop`、末个设备行（其他）不含 `cardBottom`、`broadcastRow` 的 `cardLayout` 含 `cardBottom`；`sectionHeader` count == 4；广播行在设备行之后（两者之间无细分隔线）；
- `testConflictGroupExpansion`：1 个 `isConflict` 组（2 候选、组 subtitle 不同于候选 subtitle）→ 2 个 `deviceRow`、title 同值、subtitle 取候选值、`forgetKey` 两行同为组键、count 计 2；组内主候选行（`id == primaryID`）在 `selectedGroupKey == key` 时 `.current`、另一候选 `.idle`；
- `testSearchingRowAppearsOnlyWhenCardIsEmpty`：只有收藏组 1 行 → 无 `searchingDevices`（该设备行含 `cardTop`）；`deviceGroups` 为空 → 有 `searchingDevices` 且其 `cardLayout` 含 `cardTop`、`broadcastRow` 仍在且其 `cardLayout` 含 `cardBottom`（搜索行与广播行之间不画细分隔线）；
- `testConnectingAndOfflineRowStates`：`connectingKey == 某行 actionKey` → 该行 `.connecting`；离线候选 → `.offline` 且不因 `connectingKey`/`selectedGroupKey` 改变；离线行的 `canForget`/`isFavorite` 字段照常输出（视图据此不淡化按钮）；
- `testCanForgetMatrix`：收藏+已知+未知三组各 1 行 → 收藏组（不在 known、未被选中）`canForget == false`；选中已知组 `canForget == true`；其他组 `false`。

- [ ] **Step 2: 跑到失败**

Run: `cd macos && swift run AirLaneConsoleSupportSelfTests`
Expected: 编译 FAIL（类型不存在）。

- [ ] **Step 3: 最小实现**

新建 `StatusMenuRowPlan.swift` 按 Interfaces 与行序契约实现。数据整形（分组排序、展开、截断）用普通集合操作；不引入任何 AppKit/Foundation 之外的 import。

- [ ] **Step 4: 跑到通过**

Run: `cd macos && swift build && swift run AirLaneConsoleSupportSelfTests`
Expected: `AirLaneConsoleSupportSelfTests passed`（新用例 + 既有用例全绿）。

- [ ] **Step 5: 提交**

```bash
git add macos/Sources/AirLaneConsoleSupport/StatusMenuRowPlan.swift macos/Tests/AirLaneConsoleSupportSelfTests/main.swift
git commit -m "feat(macos): 状态菜单行模型构造器（含状态矩阵与传输行上限）"
```

---

### Task 5: 菜单构建代码迁出 main.swift（纯迁移，零行为变化）

main.swift 已 6392 行；菜单构建一族迁出为独立文件，与新视觉实现分开提交。迁移用 `extension AppDelegate` 放新文件——`private` 成员跨文件不可见，涉及成员降为 internal（无修饰符）。

**Files:**
- Create: `macos/Sources/AirLane/UI/StatusMenuController.swift`
- Modify: `macos/Sources/AirLane/main.swift`（删去迁出的成员；部分 `private` 改 internal）

**Interfaces:**
- Consumes: 既有 `AppDelegate` 全部状态。
- Produces: `UI/StatusMenuController.swift` 承载（自 main.swift 原位搬移，签名不变）：`setupMenu()`、`addGroupMenuEntries(to:group:canForget:)`、`addDeviceItem(to:device:actionKey:groupKey:activeDeviceIdInGroup:canForget:forgetKey:displayTitle:displaySubtitle:isExpandedCandidate:)`、`updateMenu()`、`refreshOpenMenuAfterDiscoveryIfNeeded(reason:)`、`menuWillOpen(_:)`、`menuDidClose(_:)`、`deviceSelected(_:)`、`RequestIndicatorView` 类（main.swift:4918 整类）。`private struct DeviceGroupViewModel` 与 `buildDeviceGroups()`、`displayTitle(for:)`、`displaySubtitle(for:)`、`isDeviceOnline(_:)`、`isFavoriteGroup(_:)`、`deviceGroupKey(for:)`、`sortedCandidates(for:devices:)` 一并迁移（构建家族内聚）；`handleDeviceClick`/`toggleFavoriteDeviceGroup`/`forgetDevice` 留在 main.swift（它们同时服务非菜单路径）。后续任务在本文件上改。

- [ ] **Step 1: 搬移**

按 Files 清单把成员搬入 `StatusMenuController.swift`（`@MainActor extension AppDelegate`）。需要跨文件访问的 `private` 成员（`statusItem`、`isStatusMenuOpen`、`pendingStatusMenuRefresh`、`webShareStateCache`、`connectingSelectionKey`、`selectedDeviceGroupKey`、`devices`、`historyDeviceGroupKeys`、`runtimeConfiguration` 等以编译错误为清单逐个去 `private`）。

- [ ] **Step 2: 构建与全量验证（行为零变化的证据）**

Run: `cd macos && swift build && swift run AirLaneRuntimeCoreSelfTests && swift run AirLaneUpdaterSelfTests && swift run AirLaneDragHandoffSelfTests && swift run AirLaneAutomationSupportSelfTests && swift run AirLaneConsoleSupportSelfTests && swift run AirLaneDiscoverySupportSelfTests`
Expected: build 零 error；六 SelfTests 全绿。
另跑 `git diff --stat main.swift` 确认 main.swift 只有删除与 `private` 修饰调整，无逻辑改动（新文件内容为逐字搬移）。

- [ ] **Step 3: 提交**

```bash
git add macos/Sources/AirLane/UI/StatusMenuController.swift macos/Sources/AirLane/main.swift
git commit -m "refactor(macos): 状态栏菜单构建迁出主文件成独立模块"
```

---

### Task 6: 品牌头、接收状态胶囊、底栏与等待确认行

设计稿第 2、7 节（品牌头/胶囊/底栏/等待行重排）。

**Files:**
- Create: `macos/Sources/AirLane/UI/BrandHeaderMenuItemView.swift`（含 `ReceiveStatusCapsuleView`）
- Create: `macos/Sources/AirLane/UI/FooterMenuItemView.swift`
- Modify: `macos/Sources/AirLane/UI/StatusMenuController.swift`（`RequestIndicatorView` 重做 + setupMenu 头/尾段接线 + 删除 `VersionMenuItemView` 引用）

**Interfaces:**
- Consumes: `MenuMetrics`（任务 2）、`ReceivePolicy.menuStatusTextKey` / `menuStatusTint`（任务 3）、`AirLaneAppMetadata.version`（`Service/AirLaneAppMetadata.swift`）、`LocalNetworkIdentity.allPrivateIPv4Addresses()`（`Service/LocalNetworkIdentity.swift`）、`AirLaneLocalization.localized(_:)`、`runtimeConfiguration.receivePolicy`。
- Produces:
  - `class BrandHeaderMenuItemView: NSView`：`init(receivePolicy: ReceivePolicy)`；frame 高 `MenuMetrics.brandHeaderHeight`、宽 `MenuMetrics.menuWidth`；图标 = `Bundle.main.image(forResource: "AppIcon")`（`build.sh` 已把 `AppIcon.icns` 复制到 `Contents/Resources/`，icns 自带全尺寸 representations，AppKit 自动选最佳并插值；`imageScaling = .scaleProportionallyUpOrDown`、36pt）。**取图失败（无 bundle 的裸可执行形态）回退为空占位**——不画任何装饰图形（装饰色块正是本批清除对象），真机目视由打包形态保证。名称文字 `AirLane` 18pt medium（布局按设计稿第 2 节「名称 18 + 间距 3 + 胶囊 18」与图标 36 取大者）。胶囊 = `ReceiveStatusCapsuleView`。
  - `class ReceiveStatusCapsuleView: NSView`：`init(textKey: String, tint: ReceiveStatusTint)`；高 18、圆角 9、填充 `labelColor` 4.5%、描边 0.5pt `labelColor` 6.5%、7pt 状态点（tint → `systemGreen`/`systemYellow`/`controlAccentColor`/`systemRed`）、11pt medium 文案（`localized(textKey)`）；无障碍标签 = `localized("Receive status") + ": " + localized(textKey)`（半角冒号加空格分隔，避免英文态出现全角冒号；前缀键任务 11 入表，本任务先拼英文原文，切语言即生效在任务 11 后）。
  - `class FooterMenuItemView: NSView`：`init()`；左 = `LocalNetworkIdentity.allPrivateIPv4Addresses().first ?? "127.0.0.1"`，右 = `AirLaneAppMetadata.version`；11pt 三级文字色、版本号等宽数字（`monospacedDigitSystemFont`）；行高 `MenuMetrics.actionRowHeight`。
  - `RequestIndicatorView` 重做：`init(message: String)` 签名不变；行首 16pt `hourglass`（二级文字色）、文案左对齐二级文字色、行高 28、不可点不高亮（菜单项 `isEnabled = false`，接线处已如此）。
- 接线（`setupMenu()` 手写段，本任务只换头尾两段）：菜单第一项 = 品牌头（`BrandHeaderMenuItemView(receivePolicy: runtimeConfiguration.receivePolicy)`，无 action、`isEnabled = false`），随后系统分隔线；等待行移到品牌头之后（`isRequestingInBackground` 段原位上移）；末尾以系统分隔线 + `FooterMenuItemView` 结束；删除 `VersionMenuItemView()` 引用（其文件删除在任务 13 门禁）。

- [ ] **Step 1: 实现三个视图类**

按 Produces 的尺寸与语义色实现（全部 `import Cocoa` + `import AirLaneConsoleSupport` + `import AirLaneRuntimeCore`；只绘制，不接管鼠标）。

- [ ] **Step 2: 重做 RequestIndicatorView 并接线 setupMenu 头尾段**

- [ ] **Step 3: 构建验证**

Run: `cd macos && swift build`
Expected: 零 error。另跑六 SelfTests 全绿。
人工核对（并入打包目视，见执行方式）：品牌头图标为定稿 App 图标非装饰色块、胶囊四态（切四种接收策略逐一对照）、底栏左地址右版本、等待行在品牌头下、深浅色各一遍。

- [ ] **Step 4: 提交**

```bash
git add macos/Sources/AirLane/UI/BrandHeaderMenuItemView.swift macos/Sources/AirLane/UI/FooterMenuItemView.swift macos/Sources/AirLane/UI/StatusMenuController.swift
git commit -m "feat(macos): 状态栏菜单品牌头与接收状态胶囊、底栏"
```

---

### Task 7: 带图标动作行与 Web 分享激活态换皮

设计稿第 3、7 节。

**Files:**
- Create: `macos/Sources/AirLane/UI/ActionMenuItemView.swift`
- Modify: `macos/Sources/AirLane/UI/WebShareAddressMenuItemView.swift`（地址行换皮：随 `feature/m2b-macos` 合入的既有视图，改新视觉常量与高亮）
- Modify: `macos/Sources/AirLane/UI/StatusMenuController.swift`（动作区/底部区接线 + Web 激活态三行换皮）

**Interfaces:**
- Consumes: `MenuMetrics`、`AirLaneLocalization.localized(_:)`、`webShareStateCache`、`webShareLinkURLs`（地址行的完整 URL 来源，host 为 `LocalNetworkIdentity`）、`webShareListenError`（地址行的错误文案来源）、`WebShareAddressMenuItemView`（随 `feature/m2b-macos` 合入的既有视图，本任务换皮）。
- Produces: `class ActionMenuItemView: NSView`，`init(title: String, symbolName: String, keyEquivalent: String = "", cardLayout: StatusMenuCardLayout = [])`：行高 28；行首 16pt SF Symbol（二级文字色）、标题 13pt、右侧按键等价（自绘，样式对齐系统行：`keyEquivalent` 非空时以 `"\u{2318}" + keyEquivalent` 右对齐二级文字色渲染）。**菜单项保留 action/target/keyEquivalent/representedObject——点击、回车、菜单内快捷键、VoiceOver 全部走 NSMenu 原生；行视图零鼠标事件处理**。高亮：`draw(_:)` 读 `enclosingMenuItem?.isHighlighted`，真时画 `selectedContentBackgroundColor`（内缩 `highlightInsetX/Y`、圆角 `highlightCornerRadius`）并把文字/图标切 `alternateSelectedControlTextColor`。卡缘：`cardLayout` 含 `cardTop` 时画卡上缘（含 3pt 内边距区）与卡填充、描边（与设备卡同一套：卡圆角 10、填充 `labelColor` 4.5%、描边 0.5pt `labelColor` 6.5%）——本参数供空态搜索行（卡首行）使用，默认 `[]` 不画卡缘。
- 图标语义（设计稿第 10 节沿用表）：`sendClipboard → doc.on.clipboard`、`sendFiles → doc`、`webShareFiles → safari`、`webReceive → arrow.down.doc`、`openSettings → gearshape`、`refreshDevices → arrow.clockwise`、`quit → power`。
- Web 激活态换皮（设计稿第 7 节表）：状态行 = 无 action、`isEnabled = false` 的菜单项挂 `ActionMenuItemView(title: localized(mode == .receive ? "Web Receive Active" : "Web Share Active"), symbolName: "safari")`；地址行 = 沿用已合入的 `WebShareAddressMenuItemView` 换皮到新视觉——宽 `MenuMetrics.menuWidth`（296）、行高 28、11pt 等宽（标签宽度按 296 重算，中部截断保留）、行尾复制图标（`doc.on.doc`，反馈时切 `checkmark`）、高亮同动作行（内缩 6/1、圆角 6——合入实现为圆角 8，换皮统一到 6），「已复制」的绿色（`systemGreen`）优先于高亮反色；菜单项**无 action、title 置空**（AppKit 点击后继续跟踪、菜单保持打开；朗读由视图 `accessibilityLabel` 提供，防双读）；交互语义不变：点击整行复制、菜单保持打开、原位「已复制」约 1.5 秒后恢复（可取消的恢复任务，脱离窗口不恢复）、`webShareListenError` 非空时显示错误文案且不显示复制图标、不可复制。地址数据仍取 `webShareLinkURLs.first`（完整 URL，端口走既有 `NetworkPorts.webSharePort` 不硬编码）与 `webShareListenError`（接线沿用合入形态，任务 9 行模型化后改由快照字段供给）；停止行 = 正常 action 行（`stop.circle` + `Stop Web Share`，action 仍为 `stopWebShare`）。选择器与触发条件不变。

- [ ] **Step 1: 实现 ActionMenuItemView**

- [ ] **Step 2: 接线动作区与底部区**

`setupMenu()` 的 4 个动作行、底部 3 行与 Web 激活三行中的状态行、停止行换成 `ActionMenuItemView`（NSMenuItem 的 title 保留为与视图标题相同的本地化串——供 VoiceOver/回退菜单渲染，action/target/keyEquivalent 原样保留）；地址行沿用 `WebShareAddressMenuItemView` 换皮到新视觉，其菜单项 title 保持置空串、无 action（朗读由视图 `accessibilityLabel` 提供，防双读——不适用「title 保留本地化串」的通用规则）。

- [ ] **Step 3: 构建验证**

Run: `cd macos && swift build` + 六 SelfTests
Expected: 零 error 全绿。
人工核对（并入打包目视，见执行方式）：动作行图标与高亮态、⌘S/⌘O/⌘,/⌘R/⌘Q 菜单内可用、回车可触发、Web 分享/接收两种激活态文案与地址行（等宽完整地址与行尾复制图标）。

- [ ] **Step 4: 提交**

```bash
git add macos/Sources/AirLane/UI/ActionMenuItemView.swift macos/Sources/AirLane/UI/WebShareAddressMenuItemView.swift macos/Sources/AirLane/UI/StatusMenuController.swift
git commit -m "feat(macos): 状态栏菜单动作行带图标与 Web 激活态换皮"
```

---

### Task 8: 设备单行卡片、广播行与分组标题

设计稿第 4、5、6 节。设备行重写为 296×30 单行；卡片由「每行一个 NSMenuItem」拼成（保逐行键盘高亮），行视图按 `cardLayout` 画卡片边缘与组间分隔线。

**Files:**
- Modify: `macos/Sources/AirLane/UI/DeviceMenuItemView.swift`（整文件重写）
- Create: `macos/Sources/AirLane/UI/BroadcastMenuItemView.swift`
- Modify: `macos/Sources/AirLane/UI/MenuSectionHeaderView.swift`（重做）
- Modify: `macos/Sources/AirLane/UI/StatusMenuController.swift`（设备区接线）

**Interfaces:**
- Consumes: `MenuMetrics`、`DeviceRowHitTesting`（任务 2 新常量与 `target(at:canForget:hasFavorite:)`、`isActionEnabled(_:stateOffline:)`）、`AirLaneLocalization.localized(_:)`（`Offline` 键既有）、AppDelegate 的 `handleDeviceClick(id:closeMenu:)`、`toggleFavoriteDeviceGroup(_:)`、`forgetDevice(id:)`。
- Produces:
  - `DeviceMenuItemView` 重写（类名沿用）：`init(row: RowInputs, state: ConnectionState)`，其中 `ConnectionState` 沿用 idle/connecting/connected/offline 四 case；`state` 为可变存储属性（`didSet` 驱动重绘，任务 10 的原位刷新即设此属性）；`RowInputs` 为同名内嵌 struct：`actionKey`、`groupKey`、`forgetKey`、`title`、`subtitle`、`deviceType`（"mobile"/"desktop"/"tablet" → `iphone`/`desktopcomputer`/`ipad`，其余归 `iphone`）、`isFavorite`、`canForget`、`cardLayout: StatusMenuCardLayout`。布局（296×30，从左到右）：设备类型图标 16pt（x=13）→ 名称（弹性宽度，截断尾部）→ 当前目标对勾（`checkmark`，强调色，13pt）→ 副题「型号 · 在线/离线」（11pt 二级文字色，尾部截断）→ 关闭按钮位（**固定占位 16pt**，`xmark.circle.fill` 仅高亮时画，显隐切图形不让位）→ 星标（最右 16pt）。状态：connecting = 行首图标换 16pt 小转圈（`NSProgressIndicator`）；offline = 名称/图标/副题 45% 不透明度、副题走 `localized("Offline")` 拼接（本任务先英文原文拼接，本地化在任务 11 落）、**星标与关闭不淡化**（星标已收藏 `star.fill`+`systemYellow`，未收藏 `star`+ 二级文字色 40%；关闭高亮时二级文字色 70%）。高亮：`draw(_:)` 读 `enclosingMenuItem?.isHighlighted` 画选中底（内缩 6/1、圆角 6）+ 反白文字（沿用现有 draw 结构）；卡背景：`cardLayout` 含 `cardTop` 时画卡上缘（含 3pt 内边距区）与卡填充、描边（填充 `labelColor` 4.5%、描边 0.5pt `labelColor` 6.5%、卡圆角 10）；设备行不画 `cardBottom`（卡片下缘恒由广播行画）；`startsGroup` 时画组间细分隔线（左右各缩进 10）；设备行与广播行之间不画细分隔线。鼠标：`mouseUp` 沿用现有派发结构（`DeviceRowHitTesting.target` → favorite/forget/rowBody 三路，行为与 `ab456ec` 修复批一致），本任务不改交互语义（点击反馈增强在任务 10）。
  - `class BroadcastMenuItemView: NSView`：`init(state: ConnectionState)`（`ConnectionState` 复用设备行的四 case 枚举 idle/connecting/connected/offline，广播行只会用到前三个）；`state` 为可变存储属性（`didSet` 驱动重绘，与设备行同构，任务 10 的原位刷新即设此属性）；行首 `dot.radiowaves.left.and.right` 16pt、connecting 态换 16pt 小转圈（`NSProgressIndicator`），标题 = `localized("All Devices (Broadcast)")`，行尾对勾由 `state` 派生（`.connected` 时画）；行高 30、卡内末行布局（画 `cardBottom`，卡片下缘恒由此行画）；**无 action** 菜单项挂载，`mouseUp` 先把 `state` 设为 `.connecting`，再调 `handleDeviceClick(id: broadcastKey, closeMenu: false)`（与设备行同一 `NSApp.delegate` 派发模式，`broadcastKey` 即 `broadcastSelectionKey` 常量值——菜单保持打开，广播行从「点击即关」改为与设备行同套，属设计稿延伸裁定三）。
  - `MenuSectionHeaderView` 重做（类名沿用）：`init(title: String, count: Int)`；11pt semibold 二级文字色标题 + 右侧计数（三级文字色）；高度 24、宽 296。
- 接线（setupMenu 设备区手写段）：分组过滤逻辑不动（favorite/known/other 与 canForget 口径照旧），呈现改为：单一 `sectionHeader("Devices", N)`（N=设备行数含冲突展开）+ 一张卡（逐行 NSMenuItem）+ 搜索行（卡片空时，行首 `magnifyingglass`、二级文字色、不高亮，用 `ActionMenuItemView(title:localized("Searching nearby devices…"), symbolName:"magnifyingglass", cardLayout: <含 cardTop 的布局>)` 挂在 `isEnabled = false`、无 action 的菜单项上——空态时搜索行是卡首行，传含 `cardTop` 的 `cardLayout` 使其画卡上缘与填充）+ 广播行末尾；`isExpandedCandidate` 冲突展开沿用 `addGroupMenuEntries` 既有循环，行构造换新视图。

- [ ] **Step 1: 重写 DeviceMenuItemView 与 BroadcastMenuItemView**

- [ ] **Step 2: 重做 MenuSectionHeaderView 并接线设备区**

- [ ] **Step 3: 构建与命中验证**

Run: `cd macos && swift build && swift run AirLaneConsoleSupportSelfTests`
Expected: 零 error；命中用例全绿（视图 frame 与 `DeviceRowHitTesting` 常量同源于 `MenuMetrics`）。
人工核对（并入打包目视，见执行方式）：单行设备卡（收藏/已知/其他混合与组间分隔线、离线行淡化而星标关闭醒目、当前目标对勾、连接中转圈）、星标原位翻转、关闭移除行并关菜单、点关闭未出现区域 = 行主体、空态搜索行+广播行（搜索行画卡上缘、广播行画卡下缘）。

- [ ] **Step 4: 提交**

```bash
git add macos/Sources/AirLane/UI/DeviceMenuItemView.swift macos/Sources/AirLane/UI/BroadcastMenuItemView.swift macos/Sources/AirLane/UI/MenuSectionHeaderView.swift macos/Sources/AirLane/UI/StatusMenuController.swift
git commit -m "feat(macos): 设备列表单行卡片与广播行、分组标题计数"
```

---

### Task 9: setupMenu 行模型化（全菜单切换到 StatusMenuRowPlan）

手写行序切换为快照 → 行模型 → NSMenuItem 工厂，消除「手写序列与行模型两份真相」。本任务是集成点：此前各任务的视图由行模型统一调度。

**Files:**
- Modify: `macos/Sources/AirLane/UI/StatusMenuController.swift`

**Interfaces:**
- Consumes: `StatusMenuSnapshot` / `StatusMenuRow` / `StatusMenuRowPlan`（任务 4）、`BrandHeaderMenuItemView`（任务 6）、`ActionMenuItemView`（任务 7）、`DeviceMenuItemView` / `BroadcastMenuItemView` / `MenuSectionHeaderView`（任务 8）。
- Produces:
  - `private func makeStatusMenuSnapshot() -> StatusMenuSnapshot`（`StatusMenuController.swift` 内）：从 `runtimeConfiguration.receivePolicy.menuStatusTextKey`、`isRequestingInBackground`、`webShareStateCache`、`webShareLinkURLs.first`（填 `webShareAddress`）、`webShareListenError`（直传填 `webShareListenError`）、`historyDeviceGroupKeys`、`selectedDeviceGroupKey`、`broadcastSelectionKey`、`connectingSelectionKey`、`buildDeviceGroups()`（映射为 `StatusMenuDeviceGroup`，`actionKey` 沿用现有 `groupSelectionActionKey`/`deviceSelectionActionKey`、候选 `subtitle` 用 `displaySubtitle(for: candidate)`、每组 `deviceType` 取组呈现设备 `primary.deviceType`——`Device.deviceType: String?`，空值传空串，视图端归 `iphone`）与 `runtimeTransfersByID` 活动记录（`!status.isTerminal`，按 `startedAt` 升序映射 `StatusMenuTransferCard`）收集快照；`favoriteGroupKeys = Set(runtimeConfiguration.favoriteDevices)`（`RuntimeConfiguration.favoriteDevices: [String]`，存组键）；`knownGroupKeys` 沿用 `historyDeviceGroupKeys` 的既有口径。
  - `private func makeMenuItem(for row: StatusMenuRow) -> NSMenuItem`：逐 case 生成——`action` 行 = NSMenuItem 保留 action/target/keyEquivalent（映射：`sendClipboard → #selector(sendClipboard) + "s"`，`sendFiles → chooseFilesToSend + "o"`，`webShareFiles → chooseWebShareFiles`，`webReceive → startWebReceive`，`openSettings → openSettingsWindow(_:) + ","`，`refreshDevices → scanForDevices(_:) + "r"`，`quit → quit + "q"`）挂 `ActionMenuItemView`；`webShareStatus`/`stopWebShareAction` 沿任务 7 形态；`webShareAddress` = 无 action 菜单项 + **title 置空串** + `representedObject` 挂地址 + `isEnabled = true`（沿用合入形态），挂 `WebShareAddressMenuItemView(address:listenError:)`（数据取快照两字段；朗读全部由视图 `accessibilityLabel` 提供，防双读——与 `deviceRow` 的空 title 同口径）；`brandHeader`/`requestIndicator`/`footer`/`sectionHeader` 挂对应视图的禁用项；`searchingDevices` 挂 `ActionMenuItemView(title: localized("Searching nearby devices…"), symbolName: "magnifyingglass", cardLayout: 行模型的 cardLayout)` 于 `isEnabled = false`、无 action 的菜单项（空态时该 cardLayout 含 `cardTop`，视图画卡上缘与填充）；`deviceRow`/`broadcastRow` 挂 NSMenuItem：**`title` 置空串、无 action、`representedObject` = actionKey**（朗读信息全部由视图 `accessibilityLabel` 提供——防止 VoiceOver 先读菜单项 title、再读视图 label 的双读）；`deviceRow` 视图 = `DeviceMenuItemView(state: <按 StatusMenuDeviceRowState 映射>)`，映射表：`.idle → .idle`、`.connecting → .connecting`、`.current → .connected`、`.offline → .offline`；`broadcastRow` 视图 = `BroadcastMenuItemView(state: isCurrentTarget ? .connected : .idle)`（`broadcastRow(isCurrentTarget:)` 是菜单重建时的快照输入、保持不变，视图初始 state 由工厂从它推出）；`transferProgressCard` 暂挂 `isEnabled = false`、无 action 的纯标题禁用项（title 按首条传输的 `isOutgoing` 与 `peerName` 走 `localized("Sending to \(peerName)...")` / `localized("Receiving from \(peerName)...")`，沿用既有 `localizedPattern`；任务 10 将此 case 替换为 `TransferProgressMenuView` 卡容器）；`separator` = `NSMenuItem.separator()`。
  - `deviceSelected(_:)`（任务 5 迁移后位于 `StatusMenuController.swift`）在 setupMenu 行模型化后失去唯一调用者，随本任务删除；删除前 `grep -rn "deviceSelected" macos/Sources/AirLane` 确认零引用，非零则停下回报协调席，不得静默保留或改作他用。
  - `setupMenu()` 重写为：`menu.removeAllItems()` → `for row in StatusMenuRowPlan.rows(for: makeStatusMenuSnapshot()) { menu.addItem(makeMenuItem(for: row)) }`（NSMenu 复用、delegate、autoenablesItems 等既有逻辑保留）。

- [ ] **Step 1: 实现快照与工厂并切换 setupMenu**

- [ ] **Step 2: 构建与全量验证**

Run: `cd macos && swift build` + 六 SelfTests
Expected: 零 error 全绿。
自查：`grep -n "KNOWN DEVICES\|OTHER DEVICES\|FAVORITES\|  Searching nearby\.\.\." macos/Sources/AirLane/UI/StatusMenuController.swift` 零命中（旧组标题与带两个前导空格的旧搜索键不再手写；新键 `Searching nearby devices…` 只允许出现在 `makeMenuItem` 的 searchingDevices case 的 `localized` 键引用处，不计入本门禁）。
人工核对（并入打包目视，见执行方式）：对照设计稿第 8 节状态矩阵逐行核对全菜单行序。

- [ ] **Step 3: 提交**

```bash
git add macos/Sources/AirLane/UI/StatusMenuController.swift
git commit -m "feat(macos): 状态菜单按行模型构造器统一生成"
```

---

### Task 10: 传输进行中卡片接线、进度原位更新与点击即时反馈

设计稿第 7 节传输卡（fork 起断路，本批接上）+ 第 5 节点击反馈（延伸裁定三）。**「原位更新」落点裁定（设计稿「留给实施计划核实」）**：抽「按菜单项遍历更新现存视图状态」的统一入口 `refreshOpenMenuRowStates()`，不做每行散点刷新——1.5 秒连接完成回调里 `connectingSelectionKey` 与 `selectedDeviceGroupKey` 连续变化，统一入口幂等覆盖全表；星标原位翻转保留修复批的 `reflectFavoriteState` 行内路径（行为已验收，统一入口不重复承担，边界写进代码注释）。

**Files:**
- Modify: `macos/Sources/AirLane/UI/TransferProgressMenuView.swift`（整文件重写）
- Modify: `macos/Sources/AirLane/UI/StatusMenuController.swift`（卡容器、统一入口、挂点接线）
- Modify: `macos/Sources/AirLane/main.swift`（`handleRuntimeEvent` 挂统一入口；`fileSender.setOnProgress` 回调段挂统一入口）

**Interfaces:**
- Consumes: `StatusMenuTransferCard`、`StatusMenuRow.transferProgressCard`（任务 4/9）、`runtimeTransfersByID`（事件泵快照，收发双向）、`MenuMetrics.transferRowHeight`、`localized` 模式串 `"Sending to X..."` / `"Receiving from X..."`（`localizedPattern` 既有）。
- Produces:
  - `TransferProgressMenuView` 重写（类名沿用）：`init(cards: [StatusMenuTransferCard], overflowCount: Int)`；一个 NSMenuItem 挂整卡容器（卡不可点、不高亮，故单 item 可行）；卡内逐行：行首 `arrow.triangle.2.circlepath`（强调色）+ 方向文案（`localized("Sending to \(name)...")` / `localized("Receiving from \(name)...")`）+ 右侧等宽数字百分比 + 行下方 5pt 进度条（圆角 2）；每行 40 高；`overflowCount > 0` 时卡尾一行「`localized("\(overflowCount) more transfers...")`」——模式串新增 pattern（任务 11 落表，本任务先英文原文）。**`onClick` 回调与悬停高亮（trackingArea/mouseEntered/Exited/mouseUp）整体删除**（设计稿：不可点击、悬空回调删除）。
  - `func refreshOpenMenuRowStates()`（`StatusMenuController.swift`，AppDelegate extension 方法）：`guard isStatusMenuOpen, let menu = statusItem.menu else { return }`；遍历 `menu.items`——`view as? DeviceMenuItemView`：按 `connectingSelectionKey`/`selectedDeviceGroupKey`/`isDeviceOnline` 重算 `ConnectionState` 并写入视图的 `state` 属性（任务 8 定义：didSet 驱动重绘）；`view as? BroadcastMenuItemView`：`connectingSelectionKey == broadcastSelectionKey` → `.connecting`；`selectedDeviceGroupKey == broadcastSelectionKey` → `.connected`；否则 `.idle`（行尾对勾由 state 派生）；传输卡容器视图：对每个子行按 `runtimeTransfersByID[cardID]?.progress` 更新百分比与进度条（传输终态时子行停在完成值，卡片消失走菜单重建——设计稿明定「传输结束后卡片消失（走现有的菜单重建路径）」，菜单打开期间沿用刷新挂起语义）。
  - 挂点（三处，均只加一行调用）：`connectingSelectionKey` didSet、`selectedDeviceGroupKey` didSet（main.swift，紧邻现有 `updateMenu()` 调用之后——菜单打开时 updateMenu 挂起、原位刷新即时生效；菜单关闭时两者都无操作）；`handleRuntimeEvent`（main.swift:2090 附近，`updateMenu()` 调用旁）。
  - `fileSender.setOnProgress` 回调（main.swift:2771-2783）：保留 DropZone 进度路径，追加统一入口调用；删除 2778-2780 的 `if isMinimizedToMenu…transferProgressMenuItem` 死分支与 `transferProgressMenuItem` 属性（main.swift:83；勘察确认其全部出现仅 83/2778/2779 三处）。死分支删除后 `isMinimizedToMenu`（main.swift:79）失去唯一读者——属性与其余赋值点（2468/2751/2815/2854）以编译错误为清单逐个删除；若编译暴露另有真实读者，保留该属性并如实回执（不得静默改动浮窗后台流程）。
  - 设备行点击即时转圈：`DeviceMenuItemView.mouseUp` 的 `.rowBody` 分支在调 `handleDeviceClick` 的同时把自身 `state` 直接设为 `.connecting`（不等 didSet 回流链路，保证「立即显示连接中」）。

- [ ] **Step 1: 重写 TransferProgressMenuView**

- [ ] **Step 2: 实现 refreshOpenMenuRowStates 与三处挂点、清理死代码**

- [ ] **Step 3: 构建与全量验证**

Run: `cd macos && swift build` + 六 SelfTests
Expected: 零 error 全绿。
自查：`grep -rn "transferProgressMenuItem\|isMinimizedToMenu" macos/Sources/AirLane` 零命中（若 `isMinimizedToMenu` 因暴露出真实读者而按上文明示保留，则回执中说明保留原因）。
人工核对（并入打包目视，见执行方式；验收标准 2 的传输两条）：发送/接收各测一次——打开菜单见进度卡、百分比实时变、传输结束关重开菜单卡片消失；点击设备行立即转圈、约 1.5 秒后对勾原位移到该行、菜单保持打开；点广播行同理（立即转圈、对勾移过去、菜单保持打开）；离线行主体点击不触发连接。

- [ ] **Step 4: 提交**

```bash
git add macos/Sources/AirLane/UI/TransferProgressMenuView.swift macos/Sources/AirLane/UI/StatusMenuController.swift macos/Sources/AirLane/main.swift
git commit -m "feat(macos): 菜单传输进度卡接线与点击原位反馈"
```

---

### Task 11: 本地化全覆盖

设计稿第 11 节。新增 9 键入表、替换旧搜索键、清除设备行/传输行硬编码英文；地址行的「Copy Access Address」「Copied」两键已随地址行批先行入表，本批沿用既有键、不重复写入（沿用不算新增）。**卡片透明度真机微调（设计稿「留给实施计划核实」第 6 项）**并入本任务：填充 4.5%/描边 6.5% 为定稿起点，若打包目视观感过灰或过浅，仅允许在 ±0.02 范围内调整 `BrandHeaderMenuItemView` 胶囊与设备卡两处透明度常量；调参不改语义（填充仍由 `labelColor` 派生、深浅色自动适配）；调整值与理由写入回执。

**Files:**
- Modify: `macos/Sources/AirLane/UI/AirLaneLocalization.swift`
- Modify: `macos/Sources/AirLane/UI/DeviceMenuItemView.swift`（`Offline` 走 `localized`；星标/关闭无障碍描述走新键）
- Modify: `macos/Sources/AirLane/UI/TransferProgressMenuView.swift`（方向文案走 `localized`；overflow 模式串）
- Modify: `macos/Sources/AirLane/UI/BroadcastMenuItemView.swift`、`UI/StatusMenuController.swift`、`UI/BrandHeaderMenuItemView.swift`（新键消费点）

**Interfaces:**
- Consumes: 各视图的英文原文拼接点（任务 6–10 已就位）。
- Produces: `simplifiedChinese` 表新增 9 行：`"Auto accept" → "自动接收"`、`"Ask first" → "询问后接收"`、`"Trusted only" → "仅信任设备"`、`"Receiving off" → "接收已关闭"`、`"Searching nearby devices…" → "正在搜索附近的设备…"`、`"Favorite" → "收藏"`、`"Unfavorite" → "取消收藏"`、`"Forget device" → "忘记设备"`、`"Receive status" → "接收状态"`；删除旧行 `"  Searching nearby..."`；`localizedPattern` 新增 `"\(n) more transfers..."` → `"还有 \(n) 个传输…"`（数字模式，参照既有 `" active transfers"` 模式的解析写法）。地址行的「Copy Access Address」→「复制访问地址」与「Copied」→「已复制」不在新增之列——两键已随地址行批先行入表，本批沿用既有键（「Copied」与设置窗口 Web 分享区的复制链接按钮共用），不重复写入。硬编码替换点：`DeviceMenuItemView` 离线副题 `localized("Offline")`（既有键）、星标无障碍 `localized(isFavorite ? "Unfavorite" : "Favorite")`、关闭无障碍 `localized("Forget device")`；`TransferProgressMenuView` 方向文案走 `localized`；胶囊无障碍前缀走 `localized("Receive status")`。

- [ ] **Step 1: 入表与替换（含模式串）**

- [ ] **Step 2: 验证**

Run: `cd macos && swift build` + 六 SelfTests
Expected: 零 error 全绿。
自查（验收标准 4，只抓裸用字符串——`localized(...)` / `localizedPattern(...)` 包裹的键引用与 `AirLaneLocalization.swift` 键值表中的键行除外；下列模式逐条预期零命中）：
  - `grep -rn '"Offline"' macos/Sources/AirLane | grep -v 'AirLaneLocalization' | grep -v 'localized'`（离线副题不得裸用）
  - `grep -rn '"Add to favorites"\|"Remove from favorites"' macos/Sources/AirLane`（旧无障碍文案全仓零命中，键表也不收）
  - `grep -rn '"Searching nearby' macos/Sources/AirLane | grep -v 'AirLaneLocalization' | grep -v 'localized'`（新旧搜索键均不得裸用）
  - `grep -rn '"Forget' macos/Sources/AirLane | grep -v 'AirLaneLocalization' | grep -v 'localized'`（忘记设备不得裸用）
  - `grep -rn 'Sending to \\(\|Receiving from \\(' macos/Sources/AirLane | grep -v 'AirLaneLocalization' | grep -v 'localized'`（传输方向文案不得裸用）
  - `grep -n '"Copy Access Address"\|"Copied"' macos/Sources/AirLane/UI/AirLaneLocalization.swift`（地址行两沿用键随合入已在表，预期各恰 1 命中；两键沿用既有、不算新增，本批不重复写入）
人工核对（并入打包目视，见执行方式）：切语言后重开菜单生效；中文态菜单无英文残留。

- [ ] **Step 3: 提交**

```bash
git add macos/Sources/AirLane/UI/AirLaneLocalization.swift macos/Sources/AirLane/UI/DeviceMenuItemView.swift macos/Sources/AirLane/UI/TransferProgressMenuView.swift macos/Sources/AirLane/UI/BroadcastMenuItemView.swift macos/Sources/AirLane/UI/StatusMenuController.swift macos/Sources/AirLane/UI/BrandHeaderMenuItemView.swift
git commit -m "feat(macos): 菜单新文案中英全覆盖并清除硬编码英文"
```

---

### Task 12: 键盘与 VoiceOver 无障碍

设计稿第 12 节。**承载方式裁定（设计稿「留给实施计划核实」）**：自定义动作（`NSAccessibilityCustomAction`），不用子按钮——子按钮在菜单行内再嵌可焦点元素，与 NSMenu 键盘导航的焦点语义冲突风险大，且三个操作语义完整、无需图形按钮。

**Files:**
- Modify: `macos/Sources/AirLane/UI/DeviceMenuItemView.swift`
- Modify: `macos/Sources/AirLane/UI/BroadcastMenuItemView.swift`

**Interfaces:**
- Consumes: `handleDeviceClick(id:closeMenu:)`、`toggleFavoriteDeviceGroup(_:)`、`forgetDevice(id:)`、任务 11 本地化键。
- Produces:
  - `DeviceMenuItemView`：`isAccessibilityElement = true`；`accessibilityLabel` = 名称 + 型号与在线状态（`localized(online ? "Online" : "Offline")`）+（当前目标时 `localized("Selected")`）+（已收藏时 `localized("Favorite")`）；`accessibilityCustomActions` 三项——选中作为发送目标（执行 `handleDeviceClick(id: row.actionKey, closeMenu: false)`，标签 = 行标题）、`localized(isFavorite ? "Unfavorite" : "Favorite")`（执行 `toggleFavoriteDeviceGroup` 并 `reflectFavoriteState` 翻转）、`localized("Forget device")`（执行 `forgetDevice` + `closeEnclosingMenu`）；「焦点即高亮」：`draw(_:)` 的高亮条件由 `enclosingMenuItem?.isHighlighted == true` 扩为 `|| isAccessibilityFocused()`（关闭按钮随之可见可操作；若真机焦点变化不触发重绘，回执注明并补 `NSAccessibility` 焦点通知监听——设计稿第 6 节预留了这条路径）。
  - `BroadcastMenuItemView`：`isAccessibilityElement = true`；label = 标题 + 当前目标态（由 `state` 派生，`.connected` 时含当前目标）；customActions 一项（选为发送目标，执行 `handleDeviceClick(id: broadcastKey, closeMenu: false)`）。
  - 动作行/底部行：不另设无障碍元素（`ActionMenuItemView` 不实现 accessibility 定制，系统读菜单项 title——同一行不读两遍）。
  - 地址行：无障碍定制已随地址行批在合入视图内落地（`accessibilityLabel` = 「复制访问地址」+ 地址、`accessibilityPerformPress` 走同一复制路径），本任务不改动。
  - **纯键盘回车激活设备行与地址行复制**：两类菜单项均无 action 故回车无动作——与现状一致，非本批回退；记入回执「遗留点」由协调席归档（设计稿第 12 节已裁定本批不做纯键盘触发星标/关闭/复制，地址行与设备行记同一条）。

- [ ] **Step 1: 实现两个视图的无障碍定制**

- [ ] **Step 2: 构建验证**

Run: `cd macos && swift build` + 六 SelfTests
Expected: 零 error 全绿。
人工核对（并入打包目视，见执行方式；验收标准 5）：VoiceOver 逐行朗读，同一行不被读两遍（对照：菜单项 title 已置空）；设备行三操作可执行；焦点行显示关闭按钮。

- [ ] **Step 3: 提交**

```bash
git add macos/Sources/AirLane/UI/DeviceMenuItemView.swift macos/Sources/AirLane/UI/BroadcastMenuItemView.swift
git commit -m "feat(macos): 设备行 VoiceOver 朗读与自定义操作"
```

---

### Task 13: 残留门禁与图标语义回写

设计稿「约束·最终形态纪律」与第 10 节回写义务。

**Files:**
- Delete: `macos/Sources/AirLane/UI/VersionMenuItemView.swift`（含其文件内 `NSBezierPath.cgPath` 扩展）
- Modify: `docs/superpowers/specs/2026-12-09-ui-alignment-design.md`（E 节表补七行）

**Interfaces:**
- Consumes: 任务 6 已移除 `VersionMenuItemView` 的全部引用（setupMenu 已不引用）。
- Produces: 门禁绿 + E 节含七条新语义（刷新 `arrow.clockwise`、退出 `power`、等待确认 `hourglass`、停止 `stop.circle`、收藏 `star`/`star.fill`、忘记设备 `xmark.circle.fill`、当前目标 `checkmark`）。

- [ ] **Step 1: 确认无他用后删除**

Run: `grep -rn "NSBezierPath.cgPath\|\.cgPath" macos/Sources --include="*.swift" | grep -v "VersionMenuItemView.swift"`
Expected: 零命中（`cgPath` 扩展仅本文件使用）。若非零，扩展迁移至使用方文件再删源文件，并如实回执。
然后删除 `VersionMenuItemView.swift`。

- [ ] **Step 2: 残留门禁**

Run: `grep -rn "VersionMenuItemView\|Decorative geometric" macos/`
Expected: 零命中（验收标准 6）。

- [ ] **Step 3: 回写 E 节**

在 `ui-alignment-design.md` E 节表按行补七条（macOS 列填 SF Symbol 如上；Windows 列填语义对应的 Segoe Fluent 语义说明，**码位留空并附表注「码位由 Windows 席位核实后填，不凭印象写」**——设计稿第 10 节明定该分工，属跨席位既定分工而非悬空事项）。

- [ ] **Step 4: 构建验证与提交（两笔：代码门禁一笔、文档回写一笔）**

Run: `cd macos && swift build` + 六 SelfTests
Expected: 零 error 全绿。

```bash
git add macos/Sources/AirLane/UI/VersionMenuItemView.swift
git commit -m "chore(macos): 移除菜单品牌头旧视图与装饰图标残留"
git add docs/superpowers/specs/2026-12-09-ui-alignment-design.md
git commit -m "docs(shared): 图标语义映射补状态栏菜单七条"
```

---

### Task 14: BOSS 人工验收核对清单（收口任务，无代码改动、无 commit）

**Files:** 无（产出核对清单文本，随回执流转，不入库——文档纪律：过程产物不入库）。

**Interfaces:**
- Consumes: 全部前序任务的完成态；协调席的打包流程（BOSS 发令后 `bash build.sh` 由协调席执行，见执行方式）。
- Produces: 给 BOSS 的逐项核对清单（设计稿验收标准第 1、2、5 条真机行为），逐条含：核对点、操作步骤、预期结果。清单条目：

**验收标准 1（真机目视，深色与浅色各一遍）**：
1. 品牌头：定稿 App 图标（非旋转色块）+ AirLane + 胶囊；
2. 胶囊四态：设置里切 完全开放/每次询问/仅受信任/关闭 四档，逐一重开菜单对照「自动接收/询问后接收/仅信任设备/接收已关闭」与绿/黄/蓝（强调色）/红点；
3. 带图标行高亮态：鼠标悬停动作行/底部行（选中底色 + 反白）；
4. 设备卡片：收藏+已知+其他混合时组间细分隔线、组无文字标题；离线行淡化但星标关闭醒目；当前目标行尾对勾；点击后连接中转圈；
5. 空态：无任何设备时显示搜索行且广播行仍在；
6. 传输进行中卡片（发一次+收一次）：在等待确认行之上（两者同时出现时）；图标+方向文案+百分比+进度条；
7. 等待确认行：品牌头之下、传输进行中卡片之下（有传输时），行首沙漏图标；
8. Web 分享激活（分享与接收两模式）：状态行（safari 图标+文案）、地址行（等宽完整地址+行尾复制图标）与停止行；
9. 底栏：左本机局域网地址、右版本号（等宽数字）。

**验收标准 2（行为）**：
1. 动作行/底部行点击 = 触发与改前相同 action 并关闭菜单；
2. ⌘S/⌘O/⌘,/⌘R/⌘Q 菜单打开时可用；方向键高亮 + 回车触发；
3. 点击设备行：立即转圈、约 1.5 秒后对勾原位移到该行、菜单保持打开；广播行同理；离线行主体点击不触发连接；
4. 星标原位翻转；关闭移除行并关菜单；关闭按钮未出现时点其位置 = 点在行主体；
5. 传输进度实时变化、结束消失；
6. 菜单打开期间刷新挂起逻辑不变（打开菜单期间设备上下线，关闭重开才更新）。
7. 点击地址行：地址复制到系统剪贴板、菜单保持打开、原位显示「已复制」约 1.5 秒后恢复；端口占用等监听失败时显示错误文案且点击不可复制。

**验收标准 5（无障碍）**：
1. VoiceOver 逐行朗读且不重复；
2. 设备行三个操作（选为发送目标/收藏取消收藏/忘记设备）可执行；
3. VoiceOver 焦点行显示关闭按钮。

- [ ] **Step 1: 前置自检汇总**

汇总本计划全部任务的门禁结果（swift build 零 error、六 SelfTests 全绿、任务 9/10/11/13 的各自 grep 门禁零命中）与遗留点（纯键盘回车激活设备行与地址行复制、VoiceOver 焦点重绘若需补 KVO）。

- [ ] **Step 2: 产出核对清单并回执**

按上述条目产出核对清单文本（含操作步骤与预期），随完工回执交协调席；协调席在 BOSS 发令后执行打包（`bash build.sh` 产出 `dist/AirLane.app`）并连同清单提请 BOSS 真机核对。核对不过的项回到对应任务返工（不改契约，契约疑点上报协调席）。

---

## 执行方式（既定）

- 全部任务经后台子代理逐任务推进（subagent-driven-development 或 executing-plans，由派发方选定）；每任务独立提交、独立验证。
- 打包（`bash build.sh`）与真机目视/无障碍核对由协调席在 BOSS 发令后执行，施工任务内绝不运行。**硬规定：任务内的人工核对一律并入打包目视，不逐任务打包；全计划打包目视共一次（任务 13 之后）**。任务 7 与任务 10 之后的目视已按 BOSS 2026-12-10 指示并入本次打包，此前各任务只做命令口径验收、不打包。唯一一次打包的核对单（覆盖全菜单）：
  1. **头部与动作区**：品牌头图标为定稿 App 图标非装饰色块、胶囊四态（切四种接收策略逐一对照）、底栏左地址右版本、等待行在品牌头下、动作行图标与高亮态、⌘S/⌘O/⌘,/⌘R/⌘Q 菜单内可用、回车可触发、Web 分享/接收两种激活态文案与地址行（等宽完整地址与行尾复制图标）、深浅色各一遍。
  2. **全菜单新视觉与四条延伸裁定行为**：单行设备卡（收藏/已知/其他混合与组间分隔线、离线行淡化而星标关闭醒目、当前目标对勾、连接中转圈）、星标原位翻转、关闭移除行并关菜单、点关闭未出现区域 = 行主体、空态搜索行+广播行（搜索行画卡上缘、广播行画卡下缘）、对照设计稿第 8 节状态矩阵逐行核对全菜单行序、Web 分享地址行（完整显示本机地址、点击后「已复制」原位反馈且菜单不关、端口占用时显示错误文案）、发送/接收各测一次传输卡（打开菜单见进度卡、百分比实时变、传输结束关重开菜单卡片消失）、点击设备行立即转圈、约 1.5 秒后对勾原位移到该行、菜单保持打开、点广播行同理、离线行主体点击不触发连接。
  3. **本地化、无障碍、残留门禁的最终目视**：切语言后重开菜单生效、中文态菜单无英文残留、VoiceOver 逐行朗读同一行不被读两遍（对照：菜单项 title 已置空）、设备行三操作可执行、焦点行显示关闭按钮；残留门禁以任务 13 各 grep 零命中结果汇总为准。
- 阶段验收（命令口径）按阶段末任务 5、7、10、14 各一次由协调席执行；打包目视只按上述一次执行，不逐任务、不逐阶段增加。
