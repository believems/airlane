# M3-0.3b macOS 域打磨批实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 按定稿设计稿把 M3 期间挂账的呈现级小修归拢成一批清掉：设备行徽标口径统一、DropZone 请求浮层死码链删除、设置更新区收窄（updater 恒 Disabled 不假装可配）、UpdateService 瘦身、菜单纯键盘星标与忘记设备（设备行子菜单+首项行主体）、剪贴板文本请求判定固化防回归、完成通知正文 Finder 揭示、settle 编译警告消除、渲染键 init 注释明确、排队取消文案判据改队列返回值。**打磨边界**：零协议扩展、零传输语义改动、零功能面扩张——全部为「对齐既有定稿形态」的收尾动作。

**Architecture:** 全部改动落 macOS 域 `feature/m2b-macos` 主工作树。三个判定/模型下沉件带自测：`ClipboardPayloadRules.isClipboardTextRequest`（AirLaneRuntimeCore，与既有 `isClipboardImagePayload` 同承载）、`OutboundCancelOutcome.isQueuedCancellation`（AirLaneRuntimeCore 扩展成员）、`DeviceRowSubmenuAction`（AirLaneConsoleSupport 行模型，设备行子菜单项序纯函数）。视图层零新组件（项五复用 `ActionMenuItemView` 形态、项 7a 复用 `revealInFinder` 既有路径）。四条实机类开放项（8a 装机实测/8b 鸡-蛋/7b 目视/chevron 观察）归统一验证清单挂账，本批零实施零门禁。

**Tech Stack:** macOS——Swift 6.1（SwiftPM：app target + 六 SelfTests，无新增依赖、不新增 SelfTest target）。

**Spec:** `docs/superpowers/specs/2026-12-10-m3b-macos-polish-design.md`（唯一事实源；执行者设计稿与本计划两份都读，含「决策记录」十七行（含 BOSS 四裁决＋分歧②③通知裁决与 #14 方向 B）、「不做的部分」、「新命名入宪预告清单」、「本地化键清单」、「验收口径（自动化闸门）」。范围以设计稿为界，不得扩大或缩小）。

## Global Constraints

- **分支与基线**：macOS 域在 `feature/m2b-macos` 主工作树直接推进（不开新分支）；开工基线 `f0c92d7`（设计稿修订回写定稿提交，仅 docs 改动，代码面与设计稿锚点基线 17568ed 一致）。禁 push、禁 amend 已有 commit、禁 force push、禁 rebase、禁 `--hard reset`。
- **验证口径（macOS）**：`cd macos && swift build` 零 error 零 warning（项九触碰重编后验证；Task 13 终跑时 Release 配置同验一次）；六个 SelfTests 逐个实跑：`swift run AirLaneRuntimeCoreSelfTests` / `AirLaneUpdaterSelfTests` / `AirLaneDragHandoffSelfTests` / `AirLaneAutomationSupportSelfTests` / `AirLaneConsoleSupportSelfTests` / `AirLaneDiscoverySupportSelfTests`——全绿；`swift test` 不作口径（executableTarget 报 no tests found）。
- **禁止运行 `bash build.sh`**（杀掉并重启 BOSS 正在使用的 AirLane 实例）；禁止启动任何 AirLane.app 实例与任何 GUI 操作；禁止 `swift run AirLane`；禁止设置 `AIRLANE_SELFTEST_LOOPBACK`。
- commit 规范 `<type>(<scope>): <中文结论>`（type=feat|fix|docs|refactor|test|chore，scope=macos|docs），中文写最终形态结论、禁过程叙事；白名单 `git add` 显式文件清单，禁 `git add -A`。
- 不新增 SelfTest target（总数保持 6）；新用例加进对应现有 SelfTests。
- **命名入宪纪律**：本批新命名 3 件（见任务 1）先入 `docs/NAMING.md`「M3-0.3b 打磨批命名」小节再用；零临时代号入库。
- **本地化键纪律**：macOS 英文原文为键、中文入 `AirLaneLocalization.simplifiedChinese` 双语表。本批新键仅 1 件（`Startup`→「启动」，任务 2）；旧键 `Startup & Updates` 随消费点替换在任务 4 删除。**`Receiving files` 不入键表**——项二主案为死码链删除（含 RequestOverlayView 硬编码中文标题随链清除），仅备选案（保留浮层补本地化）才需该键，本计划走主案。
- **范围纪律（打磨定义）**：不改协议、不扩功能面、不动传输语义。实施中发现「项实质是功能变更而非打磨」的，如实标「升级待裁决」停下上报协调席，不擅自扩。设计稿「不做的部分」全列（横幅飞机 0.165→0.175、文本剪贴板多文件短路写回、web share auto-accept 通知静默、Windows 域全部、E 节回写、0.3a 评审 P2 观察项六条、队列/多选行为语义）——发现诱惑即停。
- **实机项一律归统一验证清单（IL1RQJ 已累积），不作任何阶段闸门**：本批不设实机门、不逐任务真机核对；实机项清单见计划末「实机挂账」节，随本批 issue 归档、统一验证时逐项勾销。
- **行号锚点基线**：本计划锚点为 `f0c92d7` 实测勘察值（落卡前已逐项实读核对，见下节差分表）；任务推进中会漂移，以符号定位为准。
- **阶段回执制**：五阶段，每阶段末回执（自动化闸门命令结果 + 验收物 + 遗留点）经协调席确认后才进下一段；自动化闸门逐阶段执行，实机项不入回执门。

## 锚点勘察定案（f0c92d7 实读，逐项与设计稿核对）

设计稿锚点基于 17568ed，`f0c92d7` 仅多一个 docs 提交（代码零改动），锚点直接可用。落卡前已完成全量实读核对，结论：**十项锚点语义全部一致，仅下表微漂**（漂移以符号定位为准，执行时不必二次勘察，但 Task 1 含基线差分复核步）：

| 设计稿锚点 | 本计划勘察值（f0c92d7） | 差分定性 |
|---|---|---|
| `DropZoneWindow.statusLabel`（稿 :148） | `UI/DropZoneWindow.swift:146`（`weak var statusLabel: NSTextField?`） | 行号 -2；同名异义成员（DropZone 状态文字通道），项一验收保留口径不变 |
| `StatusItemIconRenderState` init（稿 :5342-5346） | `main.swift:5344-5347`（`init(showDot:badgeText:appearanceName:)`，丢弃实参在 :5347） | 行号 +2；语义一致 |
| `requestIncomingTransferDecision`（稿 :2537 起） | `main.swift:2538`（func 声明行；前置注释 2535-2537） | 行号 +1；语义一致 |
| 其余全部锚点（项一至项十、键表行号） | 精确命中或 ±1 内 | 零语义偏差 |

死码链零调用实证（项二，全仓 grep）：`startRequest` / `awaitRequestAction` / `showRequest` 仅链内互调（DropZoneWindow.swift:276/277/854/857）；`.askUser` 零调用；`prepareForReceive` 仅 299 定义 + 860-862 转发层；`RequestOverlayView` 仅 149（字段）/687（类）/922（setupUI 构造）链内三处。接收确认双通道现状锚点 `main.swift:2538` 起与 DropZone 无关。

**勘察发现（稿-码已知点，非契约冲突）**：`isRequestingInBackground`（`main.swift:102` 声明，`main.swift:1343/3056/3075/3088/3113/3185/3209/3248` 与 `StatusMenuController.swift:113` 共十处）是**同名前缀活成员**（在途接收指示位，驱动状态栏图标 showDot 与快照字段），不属项二死码链。设计稿项二验收 grep `'isRequesting'` 无词边界，会命中它——验收时逐条人工核对归零（预期假阳性见任务 3 验收注）。

## 阶段总览（五阶段，每阶段末回执验收）

| 阶段 | 任务 | 阶段交付物（回执验收物） |
|---|---|---|
| 一、入宪与键表 | 1–2 | NAMING.md 新小节（3 名）+ `Startup` 键入表；锚点差分复核记录；零行为变化（命令口径验收） |
| 二、代码卫生 | 3–7 | 项二死码链全清（RequestOverlayView/isRequesting 四消费点/转发层/setupUI 段）、项三更新区收窄（含 manualCheckUpdate/Actions 闭包连带删）、项四 UpdateService 瘦身（含 checkUpdate/showUnavailableAlert）、项九 settle 警告消除、项 8c 渲染键 init 注释；build 零警告 + 专项 grep 全零 |
| 三、呈现口径 | 8–9 | 项一设备行徽标布尔口径（删 settingsLastSeenLabel/statusLabel 字段）、项六判定固化入 RuntimeCore（先红后绿自测）；六 SelfTests 全绿 |
| 四、可达性 | 10–12 | 项五设备行子菜单+DeviceRowSubmenuAction 下沉 ConsoleSupport（自测语义 kind）、项 7a 完成通知正文 Finder 揭示、项十取消文案判据改 queue.cancel 返回值（含 .unknown 边角）；三组新自测全绿 |
| 五、收口 | 13 | 验收章 grep 全清单逐条 + 六套件终跑（debug + Release）+ 命名/键表对账 + 实机挂账清单交付（无代码改动、无 commit） |

**阶段划分微调（一处，报协调席）**：任务书建议阶段三含项三（更新区收窄）；本计划将项三移入阶段二（任务 4，紧邻任务 5 之前执行）。理由三条：①设计稿项四明文「项 3 与项 4 同批实施（checkUpdate 的死活依赖项 3 先行）」为硬依赖——`checkUpdate` 的唯一外部引用 `manualCheckUpdate` 由项三删除面清掉，项四才能删 `checkUpdate`；②设计稿项四验收 grep 含 `checkUpdate`，项三不先行则项四验收命令在阶段二末无法全零，留下半删中间态；③项三的删除面（设置 UI 两行/快照字段/Actions/manualCheckUpdate）与 UpdateService 瘦身同属一条死码链，同阶段一次清完、每卡自含验收。阶段三因此为纯呈现口径（项一徽标+项六固化），阶段名仍贴切。

依赖序说明：任务 1→13 同分支**顺序 commit**；硬依赖两条——任务 2（`Startup` 键入表）先于任务 4（消费点替换），任务 4 先于任务 5（checkUpdate 死活）。**并行口径**：文件面无交叠的任务可并行派发（commit 顺序仍保持线性，按任务号序入库）——任务 3（独占 `DropZoneWindow.swift`）与任务 6/7、阶段三任务 8/9、阶段四任务 11 零文件交叠可并行；任务 4/5 与任务 8 同碰 `AirLaneSettingsView.swift` / `main.swift` / `AirLaneSettingsWindowController.swift`，不可并行；任务 11 与任务 6 同碰 `NotificationService.swift`（不同函数区），建议线性。

---

## 阶段一：入宪与键表

### Task 1: 新命名入宪与基线差分复核

**目标**：本批 3 件新命名入 NAMING.md 宪章，并复核开工基线与锚点差分。

**Files:**
- Modify: `docs/NAMING.md`（新增「M3-0.3b 打磨批命名」小节，置于「M3-0.3a 功能补齐批命名」小节之后）

**实现要点：**
- 入宪清单（设计稿「新命名入宪预告清单」三行，全部为技术标识、零航空隐喻）：

| 名称 | 类别 | 中文说明 | 航空隐喻 |
|---|---|---|---|
| `OutboundCancelOutcome.isQueuedCancellation` | RuntimeCore 扩展成员 | 排队取消判据（`removedFromQueue` 为 true，其余 false）——排队取消文案/通知的判据来源（项十） | — |
| `ClipboardPayloadRules.isClipboardTextRequest` | RuntimeCore 纯函数 | 剪贴板文本请求形态判定（会话级单文件 + clipboard.txt/10–13 位数字名 .txt，与既有 `isClipboardImagePayload` 对称；项六固化） | — |
| `DeviceRowSubmenuAction` | ConsoleSupport 枚举+纯函数 | 设备行子菜单动作语义（首项切换选择、收藏/取消收藏、忘记设备；输入 isFavorite/canForget 输出子菜单项序列的语义 kind；项五 BOSS 裁决①形态） | — |

- 小节导语注明：本批为打磨批，其余各项零新命名（删码与复用既有）。
- 基线差分复核步：开工时 `git log -1` 应为 f0c92d7 且工作树干净；对照本计划「锚点勘察定案」差分表复核三处微漂行号未再漂移（符号定位兜底）。

**TDD**：不适用（纯文档）。

**验收**：`git diff docs/NAMING.md` 含新小节 3 名；`cd macos && swift build` 零 error（零代码改动核验）。

**提交**：
```bash
git add docs/NAMING.md
git commit -m "docs(docs): M3-0.3b 打磨批新命名入宪"
```

### Task 2: 本地化键入表（Startup）

**目标**：`Startup` 新键入双语表（项三分组名替换的键预备），本批唯一新增键。

**Files:**
- Modify: `macos/Sources/AirLane/UI/AirLaneLocalization.swift`（`simplifiedChinese` 表新增 1 行，置于既有 `"Startup & Updates"`（:243）近旁）

**实现要点：**
- 新键：`"Startup": "启动"`。已核实键表无同名精确键（既有仅 `"Startup & Updates"`），零撞键。
- 旧键 `"Startup & Updates"`（:243）**本任务不删**（消费点 `AirLaneSettingsView.swift:492` 尚未替换，删键即缺键）；随任务 4 消费点替换后连带删除。
- `Receiving files` 不入键表：项二主案为死码链删除（硬编码中文标题 `DropZoneWindow.swift:691` 随链清除），不增键。

**TDD**：不适用（纯数据表新增，零行为变化）。

**验收**：`cd macos && swift build` + 六 SelfTests 全绿（纯数据表新增）；`grep -n '"Startup"' macos/Sources/AirLane/UI/AirLaneLocalization.swift` 恰一处命中。

**提交**：
```bash
git add macos/Sources/AirLane/UI/AirLaneLocalization.swift
git commit -m "feat(macos): 设置启动分组名 Startup 本地化键入表"
```

**阶段一回执清单**：NAMING 新小节 diff（3 名）、本地化 1 键 diff、基线差分复核记录、`swift build` + 六 SelfTests 结果、零行为变化确认。

---

## 阶段二：代码卫生（项二/项三/项四/项九/项 8c）

### Task 3: DropZone 请求浮层死码链删除（项二）

**目标**：整条 RequestOverlayView 请求浮层死码链全清单删除（唯一残留硬编码中文随之清除），接收确认双通道零触碰。

**Files:**
- Modify: `macos/Sources/AirLane/UI/DropZoneWindow.swift`

**实现要点（删除全清单，锚点 f0c92d7）：**
- `RequestOverlayView` 类整体（:687-765，含 :691 `NSTextField(labelWithString: "接收文件")` 硬编码中文——项二唯一本地化残留，随链清除）。
- `DropZoneContentView` 请求流五函数：`startRequest`（:245）/ `awaitRequestAction`（:259）/ `showRequest`（:275）/ `completeRequest`（:280）/ `prepareForReceive`（:299）。
- `DropZoneContentView` 状态位与消费点：`requestView`（:149）/ `requestContinuation`（:160）/ `isRequesting`（:157）及全部消费点——mouseDown 护栏（:169）、`canShowHoverFeedback`（:216）、`resetFromSuccess` 内 continuation 安全释放段（:358-359）、函数内赋值（:246/:283/:300）。
- `DropZoneWindow` 转发层与护栏：`isRequesting` 转发属性（:795-796）、`askUser`（:849-859）与 `prepareForReceive` 转发（:860-862）、`prepareForDragPreview` show/hide 护栏中的 `isRequesting` 判定（:825）、`hide()` 防御日志段（:1190-1193）。
- setupUI 的 Request Overlay 段（:921-927，含 requestView 构造/挂载与其后紧邻的约束行，以符号 `requestView` 定位收边）。
- **零触碰护栏**：接收确认双通道（`main.swift:2538` 起 `requestIncomingTransferDecision`，系统通知+NSAlert）与 DropZone 无关；`DropZoneWindow.statusLabel`（:146，状态文字通道）保留；`isRequestingInBackground`（main.swift:102 等十处，同名前缀活成员）不动。状态文字通道（`setStatusText` :779 与 main.swift 十处调用）零改动——项二对九处挂账的处置即「核实闭环+清残留」。

**TDD**：视图层无运行期断言红构造空间（架构约束：SelfTest target 不覆盖 app target 的 NSView 死码路径；死码无行为可保）。验收以编译零警告 + grep 零残留 + 六 SelfTests 回归 + 代码评审兜底；键盘/弹窗实感归统一验证清单。

**验收**：
- `cd macos && swift build` 零 error 零 warning + 六 SelfTests 全绿。
- `grep -rn 'RequestOverlayView\|startRequest\|awaitRequestAction\|showRequest\|askUser\|\bisRequesting\b' macos/Sources`：`RequestOverlayView` / `startRequest` / `awaitRequestAction` / `showRequest` / `askUser` 五符号与 `\bisRequesting\b` **机器零命中**（2026-12-10 协调席：isRequestingInBackground 为活成员保留，无词边界口径误命中，词边界口径下零命中）。

**提交**：
```bash
git add macos/Sources/AirLane/UI/DropZoneWindow.swift
git commit -m "refactor(macos): 删除 DropZone 请求浮层死码链"
```

### Task 4: 设置更新区收窄与设置动作死码链删除（项三，先行于任务 5）

**目标**：恒 Disabled 构建不假装可配——删「Auto-check」开关与「Check for Updates」按钮两行、分组名改 Startup，连带删快照字段/Actions/manualCheckUpdate；存储键 `auto_update_enabled` 按 BOSS 裁决③保留不清。

**Files:**
- Modify: `macos/Sources/AirLane/UI/AirLaneSettingsView.swift`
- Modify: `macos/Sources/AirLane/UI/AirLaneSettingsWindowController.swift`
- Modify: `macos/Sources/AirLane/main.swift`
- Modify: `macos/Sources/AirLane/UI/AirLaneLocalization.swift`（删旧键）

**实现要点（锚点 f0c92d7）：**
- `AirLaneSettingsView.swift`：删 Auto-check for updates 开关（:1222-1233）与 Check for Updates 按钮（:1235-1242）两行（含各自 `settingsPageEntrance` 装饰与 order 序号，`startOrder+1/+2` 随删收尾）；Launch at login（:1209-1220）保留；分组名 :492 `return "Startup & Updates"` 改 `return "Startup"`（键已入表，任务 2）。
- `AirLaneSettingsWindowController.swift`：删快照字段 `autoUpdateEnabled`（`AirLaneSettingsSnapshot` 内 :122）与 Actions 成员 `setAutoUpdateEnabled`（:171）/ `checkForUpdates`（:181）。
- `main.swift`：删设置动作 `setAutoUpdateEnabled`（:5084-5086）、`manualCheckUpdate`（:5303-5305，`UpdateService.checkUpdate` 唯一外部引用）、Actions 闭包接线（:929-930 `checkForUpdates` 闭包与同区 `setAutoUpdateEnabled` 闭包，store.actions 构造区符号定位）、快照填充 `autoUpdateEnabled` 赋值行（快照构造区 :810 附近，符号定位）。
- `AirLaneLocalization.swift`：删旧键 `"Startup & Updates"`（:243；消费点已换，全仓唯一消费即 :492，已勘察）。
- **保留面（BOSS 裁决③，不动）**：`isAutoUpdateEnabled` 私有属性（main.swift:156-163）、UserDefaults 键 `auto_update_enabled`（UpdateService.swift:43）、启动接线 `UpdateService.shared.configureAutoUpdate(enabled:)`（main.swift:2752）——存量用户偏好不清、为未来启用更新保留最小管道。About 页 Version 行（:1304）保留。

**TDD**：视图层无运行期断言红构造空间（架构约束同任务 3）；验收以编译 + grep + 六 SelfTests 回归 + 代码评审兜底。

**验收**：
- `cd macos && swift build` 零 error 零 warning + 六 SelfTests 全绿。
- `grep -rn 'Check for Updates\|Auto-check for updates\|setAutoUpdateEnabled\|manualCheckUpdate' macos/Sources/AirLane` 零命中（设置面零残留）；补一条 `grep -rn 'autoUpdateEnabled' macos/Sources/AirLane`——命中仅剩 `isAutoUpdateEnabled`（私有属性保留例外）与 `auto_update_enabled` 存储键相关行（保留例外），人工核对归零记录回执。
- `grep -n '"Startup & Updates"' macos/Sources/AirLane` 零命中（旧键已删）。

**提交**：
```bash
git add macos/Sources/AirLane/UI/AirLaneSettingsView.swift macos/Sources/AirLane/UI/AirLaneSettingsWindowController.swift macos/Sources/AirLane/main.swift macos/Sources/AirLane/UI/AirLaneLocalization.swift
git commit -m "refactor(macos): 设置更新区收窄为启动单行并删无效更新控制"
```

### Task 5: UpdateService 零引用成员瘦身（项四，依赖任务 4 先行）

**目标**：删除零外部引用死成员（三计算属性+死回调链+两方法），保留全部活面，对外签名与行为零变化。

**Files:**
- Modify: `macos/Sources/AirLane/Service/UpdateService.swift`

**实现要点（锚点 f0c92d7）：**
- 删：`isUpdateReady`（:16-18）/ `isAvailable`（:20-22）/ `unavailableReason`（:24-26）三计算属性（外部零引用，内部 check 路径用的是 `updater.` 直连）；`onStatusChange`（:10）与 init 内 onChange 接线（:30-32，永不被触发）；`installUpdate`（:63-70）；`checkUpdate(explicit:)`（:50-61，任务 4 已清其唯一外部引用 `manualCheckUpdate`）；`showUnavailableAlert`（:72-79，只被前两者调用）；`makeUpdaterController` 的 `savedAutoUpdate` 死参数（:83-86，签名收窄为无参，init 调用处 :29 同步收窄）。
- 保留（活面，全部有外部引用）：`shared` / `updater` / `currentVersion`（main.swift:823）/ `savedAutoUpdatePreference`（main.swift:157 经 `isAutoUpdateEnabled` 消费）/ `autoUpdateDefaultsKey`（main.swift:159）/ `configureAutoUpdate`（:45-48，main.swift:2752 启动接线）/ `init`。
- **保行为不变契约**：删除面全为零引用死码或随 UI 收窄联动转死的成员；AirLaneUpdater 库 target 的 `UpdateStatus`/协议成员**不动**。

**TDD**：不适用（纯删除，无新逻辑；行为不变由编译+既有用例回归+grep 兜底）。

**验收**：
- `cd macos && swift build` 零 error 零 warning + 六 SelfTests 全绿（含 `AirLaneUpdaterSelfTests` 库 target 用例不回归）。
- `grep -n 'isUpdateReady\|isAvailable\|unavailableReason\|onStatusChange\|installUpdate\|checkUpdate\|showUnavailableAlert' macos/Sources/AirLane/Service/UpdateService.swift` 零命中（验收章口径七符号）。

**提交**：
```bash
git add macos/Sources/AirLane/Service/UpdateService.swift
git commit -m "refactor(macos): UpdateService 删除零引用成员瘦身"
```

### Task 6: settle 标注 discardableResult（项九）

**目标**：消除 `settle(modalAccepted:)` 未用返回值编译警告（触碰重编即现，debug/release 同源），返回值语义保留。

**Files:**
- Modify: `macos/Sources/AirLane/Service/NotificationService.swift`（:41 函数声明）

**实现要点：**
- `func settle(modalAccepted: Bool) -> Bool` 加 `@discardableResult`（对齐同仓先例 `PendingUpdateInstaller.installIfReady`，`AirLaneUpdater/UpdateStatus.swift:47`）。
- 调用点 `main.swift:2559`（`channel.settle(modalAccepted: modalAccepted)`）零改动；返回值（先到先得裁决结果 `decision ?? modalAccepted`）保留供未来调用方使用。

**TDD**：不适用（零行为改动；警告消除本身即验收信号）。

**验收**：`cd macos && swift build` 触碰重编（本任务改 NotificationService.swift 自然触发 main.swift 重编）后零 warning 零 error；六 SelfTests 全绿。

**提交**：
```bash
git add macos/Sources/AirLane/Service/NotificationService.swift
git commit -m "fix(macos): settle 标注 discardableResult 消除未用返回值警告"
```

### Task 7: 渲染键 init 注释明确（项 8c）

**目标**：`StatusItemIconRenderState.init` 的 appearanceName 静默丢弃语义写入文档注释（P2-2 轻策），参数结构与调用点零改动。

**Files:**
- Modify: `macos/Sources/AirLane/main.swift`（:5344-5347 init 区）

**实现要点：**
- init 文档注释写明（设计稿字面）：「appearanceName 仅在 badgeText 非 nil 时参与渲染键等价判定（无角标态走系统着色），badgeText==nil 时实参被有意丢弃」。
- 参数结构、三处调用点、既有自测断言区（:5757-5766，Template/Badge/Dot 三断言）**零触碰**——语义已被自测钉死。

**TDD**：不适用（纯注释；既有断言零触碰即语义维持）。

**验收**：`cd macos && swift build` 零 error 零 warning + 六 SelfTests 全绿；`git diff` 仅注释行变更。

**提交**：
```bash
git add macos/Sources/AirLane/main.swift
git commit -m "chore(macos): 状态栏图标渲染键 init 注释明确外观丢弃语义"
```

**阶段二回执清单**：五卡 build 零警告结果；项二 grep（五符号零命中 + isRequesting 假阳性人工归零记录）；项三 grep（设置面零残留 + autoUpdateEnabled 保留例外记录）；项四 grep（UpdateService 七符号零命中）；旧键删除确认；锚点漂移记录；遗留点。

---

## 阶段三：呈现口径（项一/项六）

### Task 8: 设置页设备行徽标布尔口径统一（项一）

**目标**：设备行徽标改布尔口径（Live/Offline，75s 阈值同信任行同图标淡化），删时间口径 `settingsLastSeenLabel` 与 `statusLabel` 字段，两页同键同源。

**Files:**
- Modify: `macos/Sources/AirLane/UI/AirLaneSettingsView.swift`（:2358 设备行徽标）
- Modify: `macos/Sources/AirLane/main.swift`（:526-536 / :539-566 摘要构造）
- Modify: `macos/Sources/AirLane/UI/AirLaneSettingsWindowController.swift`（:25 字段）

**实现要点（锚点 f0c92d7）：**
- :2358 `SettingsBadge(title: device.statusLabel, tone: .neutral)` 改 `SettingsBadge(title: device.isOnline ? "Live" : "Offline", tone: .neutral)`——`AirLaneSettingsDeviceSummary.isOnline` 字段已存在（main.swift:562 赋值 `isDeviceOnline(primary)`），数据面零改动；键复用既有 `Live`（表 :377）/ `Offline`（表 :376），本地化通道（SettingsBadge 内 AirLaneText → localized）零改动。
- 删 `settingsLastSeenLabel`（main.swift:526-536，唯一消费点 :557）；删 `AirLaneSettingsDeviceSummary.statusLabel` 字段（AirLaneSettingsWindowController.swift:25）；摘要构造（`makeSettingsDeviceSummaries`，main.swift:539-566）同步收窄（去 `statusLabel:` 实参行）。
- **不动面**：`AirLaneRelativeTimeFormatter` 时间呈现（main.swift:698/767/1074、AirLaneSettingsWindowController.swift:47/71，控制台活动等其他消费点）；`isDeviceOnline`（StatusMenuController.swift:67-69，75s 阈值 `deviceOnlineTimeout` main.swift:235）；信任行徽标（:2486 已是布尔口径）；`DropZoneWindow.statusLabel`（:146，同名异义成员，保留）。
- 口径效果（缺陷修复定性）：60-75s 窗口两页同呈「在线/Live」；>75s 图标灰与徽标「Offline」同拍（tint :2322 与徽标同源 isOnline）。

**TDD**：视图层无运行期断言红构造空间（架构约束：设置窗 SwiftUI 渲染路径无 SelfTest target 覆盖）；验收以编译 + grep + 六 SelfTests 回归 + 代码评审兜底；两页对照实感归统一验证清单。

**验收**：
- `cd macos && swift build` 零 error 零 warning + 六 SelfTests 全绿。
- `grep -rn 'settingsLastSeenLabel' macos/Sources/AirLane` 零命中；`grep -n 'statusLabel' macos/Sources/AirLane/UI/AirLaneSettingsWindowController.swift` 零命中（设置摘要字段口径清零；`DropZoneWindow.statusLabel` 不在此文件，保留不受影响）。

**提交**：
```bash
git add macos/Sources/AirLane/UI/AirLaneSettingsView.swift macos/Sources/AirLane/main.swift macos/Sources/AirLane/UI/AirLaneSettingsWindowController.swift
git commit -m "fix(macos): 设置页设备行徽标统一布尔在线口径"
```

### Task 9: 剪贴板文本请求判定固化入 RuntimeCore（项六，TDD）

**目标**：把文本请求形态判定从 main.swift 私有方法抽入 `ClipboardPayloadRules` 纯函数（判定口径固化+可测），行为零变化——backlog 目标行为（多文件夹带→不发剪贴板通知）现状已成立，本项为防回归固化。

**Files:**
- Modify: `macos/Sources/AirLaneRuntimeCore/ClipboardPayloadRules.swift`（新增静态成员）
- Modify: `macos/Sources/AirLane/main.swift`（:2604-2611 消费切换）
- Test: `macos/Tests/AirLaneRuntimeCoreSelfTests/main.swift`（新增 case）

**实现要点：**
- 新增 `public static func isClipboardTextRequest(fileCount: Int, fileNames: [String]) -> Bool`（签名以执行微调为准，语义固定）：`fileCount == 1` 且唯一文件名为 `clipboard.txt`，或 `.txt` 后缀且 stem 为 10–13 位纯数字——与 main.swift:2604-2611 现逻辑**逐字等价**抽取。
- main.swift:2604 `isIncomingClipboardTextRequest` 改为调它（私有包装删除或收窄为转发，以最小 diff 定，回执记录终态）；控制台活动消费点（:3490-3495，同函数判据）自动同源。
- `ClipboardPayloadRules` 类型 doc 注释同步更新：现有「会话级条件不入本规则」表述细化为两类判定层级——负载级 `isClipboardImagePayload`（单文件三元组）与请求形态级 `isClipboardTextRequest`（会话文件表快照，自带单文件约束），消除文档与新成员的表述张力。
- 附带定案随卡记录（零实施）：fullAccess 档照发完成通知（`rememberIncomingRequest` 与档位无关，main.swift:3466-3472；准入恒真 :2506-2507）；真静默＝web share auto-accept 短路（HTTPTransferServer.swift:1080-1082，`autoAccepted` 源 WebShareServer.swift:363）——BOSS 裁决④有意静默，不修不补。
- 图片侧/文本写回零触碰（HTTPTransferServer.swift:1581-1595 会话级图片短路、:1611 逐文件文本短路——既有取舍不动）。

**TDD（先红后绿）：**
- [ ] Step 1 写失败测试：`AirLaneRuntimeCoreSelfTests` 新增 `testClipboardTextRequestForms()`（挂进既有 main 调用列表，对齐 `testClipboardImagePayloadRules` 形态）——单文件 clipboard.txt 命中；10 位/13 位数字名 .txt 命中（边界两档）；多文件（fileCount==2）不命中；非 .txt 不命中；9 位 stem 不命中；14 位超长 stem 不命中；stem 含非数字不命中。
- [ ] Step 2 跑到失败：`swift run AirLaneRuntimeCoreSelfTests` 编译 FAIL（成员不存在）。
- [ ] Step 3 最小实现 + main.swift 消费切换。
- [ ] Step 4 跑到通过：`swift build` + 六 SelfTests 全绿。

**验收**：`cd macos && swift build` 零 error 零 warning + 六 SelfTests 全绿；新 case 断言矩阵全绿；`grep -n 'isClipboardTextRequest' macos/Sources/AirLane/main.swift` 消费恰一处（判定单源）。

**提交**：
```bash
git add macos/Sources/AirLaneRuntimeCore/ClipboardPayloadRules.swift macos/Sources/AirLane/main.swift macos/Tests/AirLaneRuntimeCoreSelfTests/main.swift
git commit -m "refactor(macos): 剪贴板文本请求形态判定入 RuntimeCore 固化口径"
```

**阶段三回执清单**：两卡 build 零警告 + 六 SelfTests 结果；项一两条 grep 零命中；项六新 case 矩阵结果与判定单源确认；锚点漂移记录；遗留点。

---

## 阶段四：可达性（项五/项 7a/项十）

### Task 10: 设备行子菜单补纯键盘星标与忘记设备（项五，BOSS 裁决①，TDD）

**目标**：设备行挂 NSMenuItem 标准子菜单（首项=切换选择、收藏/取消收藏、忘记设备），两级回车全原生；行模型 `DeviceRowSubmenuAction` 下沉 AirLaneConsoleSupport 带自测；鼠标路径与 VoiceOver 实现零改动。

**Files:**
- Create: `macos/Sources/AirLaneConsoleSupport/DeviceRowSubmenuAction.swift`（枚举+行模型构建函数；单主题新文件，对齐 `DeviceRowHitTesting`/`DeviceRowTitleWidth` 先例）
- Modify: `macos/Sources/AirLane/UI/StatusMenuController.swift`（:273-292 `case .deviceRow` 挂子菜单）
- Test: `macos/Tests/AirLaneConsoleSupportSelfTests/main.swift`（新增 case）

**实现要点（锚点 f0c92d7）：**
- **ConsoleSupport 行模型**：`public enum DeviceRowSubmenuAction`（语义 kind：切换选择 / 收藏 / 取消收藏 / 忘记设备）+ 构建纯函数（输入 `isFavorite: Bool, canForget: Bool`，输出 `[DeviceRowSubmenuAction]`）——首项恒为切换选择；isFavorite 决定收藏/取消收藏项；canForget 为 false 时无忘记设备项。**自测断言语义 kind，文案不进自测**（由 app 渲染层查本地化表）。
- **app 渲染层（StatusMenuController）**：`case .deviceRow` 构造处给 item 挂 `submenu`（NSMenuItem 标准子菜单），子菜单项按行模型 kind 产出行——走带图标行形态（复用 `ActionMenuItemView`，item 保留 action/target/keyEquivalent 置空/representedObject，对齐动作行先例 :208-223）；文案复用既有键 `Favorite`/`Unfavorite`/`Forget device`（表 :463/464/465），**切换选择首项动作名用行标题先例口径**（设备名，与 VoiceOver customActions `name: row.title` 同款，:450-453 先例）。图标语义对齐菜单稿 E 节（星标/关闭图标语义，渲染细节由执行定并回执）。
- **动作接线**：子菜单三项 action 指向与设备行 mouseUp 三路（DeviceMenuItemView.swift:358-397）**同终点**——切换选择走 `toggleDeviceGroupSelection`（main.swift:5153 接线入口）、收藏走 `toggleFavoriteDeviceGroup`、忘记走 `forgetDevice`；#selector/转发形态对齐 `stopWebShare` 先例（StatusMenuController.swift:255）。
- **两级回车全原生**：设备行 item 挂 submenu 后回车=展开子菜单（NSMenu 原生子菜单键盘行为）；子菜单项回车=触发 action 并关菜单（与 `ActionMenuItemView` 先例同构，:4-8 注释契约+172-176 mouseUp 转发）。子菜单项触发后菜单整体关闭、下次打开按新收藏态重建（动作行先例口径）；与鼠标行内星标原位翻转（菜单保持打开）两路径并存——行为差异如实记录回执并列入实机核对。
- **零改动护栏**：`DeviceMenuItemView.mouseUp` 三路（:358-397）零触碰（鼠标点行主体仍勾选、菜单保持打开，与子菜单 action 互不串扰）；VoiceOver customActions 三操作（:447-465）与行朗读零改动；`refreshOpenMenuRowStates`（:440-442）原位刷新机制不动；行宽 296 布局零改动——**chevron 依赖 NSMenu 系统 submenu 右箭头，不自绘 chevron 槽位**（副题尾部不挤占）；若实机发现视图项的系统箭头不绘，回退自绘 chevron（实机观察项归统一验证）。

**TDD（先红后绿，ConsoleSupport 纯函数）：**
- [ ] Step 1 写失败测试：`AirLaneConsoleSupportSelfTests` 新增 `testDeviceRowSubmenuActionPlan()`——首项恒为切换选择（isFavorite/canForget 任意组合下断言首元素）；isFavorite=true 时含取消收藏不含收藏、false 反之（翻转项序断言语义 kind）；canForget=false 时项集合不含忘记设备、true 时含；项集合总数随组合正确（2/3 项）。
- [ ] Step 2 跑到失败：编译 FAIL（类型不存在）。
- [ ] Step 3 最小实现（新文件纯函数）。
- [ ] Step 4 跑到通过：`swift build` + 六 SelfTests 全绿。
- [ ] Step 5 app 渲染层接线（StatusMenuController 子菜单构造）+ build + 六 SelfTests 全绿。
- 视图层（子菜单呈现/回车行为）无运行期断言红构造空间（架构约束：NSMenu 键盘跟踪行为无 SelfTest 覆盖）——键盘/VoiceOver/chevron 实感归统一验证清单，如实注明。

**验收**：`cd macos && swift build` 零 error 零 warning + 六 SelfTests 全绿（ConsoleSupport 新 case 全绿）；`grep -n 'DeviceRowSubmenuAction' macos/Sources/AirLaneConsoleSupport/ macos/Sources/AirLane/UI/StatusMenuController.swift` 定义与消费各就位；子菜单文案三键 grep 确认复用既有（无新键）。

**提交**：
```bash
git add macos/Sources/AirLaneConsoleSupport/DeviceRowSubmenuAction.swift macos/Tests/AirLaneConsoleSupportSelfTests/main.swift macos/Sources/AirLane/UI/StatusMenuController.swift
git commit -m "feat(macos): 菜单设备行子菜单补齐纯键盘星标与忘记设备"
```

### Task 11: 完成通知正文点击 Finder 揭示（项 7a，BOSS 裁决②）

**目标**：transferCompleted 类别通知点击横幅正文＝`revealInFinder`（与点「Show in Finder」按钮行为一致，系统通知惯例）；剪贴板文本与失败通知维持无动作。

**Files:**
- Modify: `macos/Sources/AirLane/Service/NotificationService.swift`（:224-229 正文点击分支）

**实现要点（锚点 f0c92d7）：**
- `handleNotificationResponse` 的 `UNNotificationDefaultActionIdentifier` 分支（:224-229）扩一分派：categoryIdentifier == `Self.transferCompletedCategoryIdentifier`（:61 常量）时调 `revealInFinder(response.notification.request.content.userInfo)`——**复用既有按钮同一路径**（:236-243，revealPaths userInfo 机制零改动），零新逻辑。
- incoming 类别正文点击＝聚焦确认弹窗（:225-229 现状保留）；剪贴板文本通知（`postClipboardTextReceived` :159 无 category）与失败通知（`postTransferFailed` :178 无 category）**维持落 `default: break` 无动作**——无落盘文件可揭示/无明确动作语义，不强造（设计稿口径，如实记录）。

**TDD**：不适用（分派逻辑复用既有路径，自动化以代码评审为口径——设计稿明文；实机行为归统一验证）。

**验收**：`cd macos && swift build` 零 error 零 warning + 六 SelfTests 全绿；代码评审确认分派形态与按钮路径同构（唯一新增分支，无新动作函数）。

**提交**：
```bash
git add macos/Sources/AirLane/Service/NotificationService.swift
git commit -m "fix(macos): 完成通知正文点击与按钮同走 Finder 揭示"
```

### Task 12: 排队取消文案判据改队列返回值（项十，TDD）

**目标**：取消文案判据由「取消发起时快照」改为 `FileSender.cancelTransfer` 外抛的 `OutboundCancelOutcome`（判据函数入 RuntimeCore 带自测），消除取消调用与队列出队之间的窄竞态错文案。

**Files:**
- Modify: `macos/Sources/AirLaneRuntimeCore/OutboundTransferQueue.swift`（:19-23 `OutboundCancelOutcome` 扩展成员）
- Modify: `macos/Sources/AirLane/Service/FileSender.swift`（:242-262 返回值外抛）
- Modify: `macos/Sources/AirLane/main.swift`（:4674-4702 判据切换）
- Test: `macos/Tests/AirLaneRuntimeCoreSelfTests/main.swift`（新增 case）

**实现要点（锚点 f0c92d7）：**
- `OutboundCancelOutcome` 扩展成员 `public var isQueuedCancellation: Bool`（`self == .removedFromQueue`，一行 switch/if——removedFromQueue=true、forwardedCancel/unknown=false）。
- `FileSender.cancelTransfer`（:252-262）返回 `OutboundCancelOutcome`（复用既有 public 枚举，零新类型）：guard 失败路径（:253 `activeTransfers` 无该 id）**返回 `.unknown`**——与「未知/已结束的凭据无从取消」的既有枚举语义对位；switch 各档原样返回 outcome。`cancelCurrentTransfer`（:242-245）转发返回值。
- main.swift `cancelTransfer(id:)`（:4674-4702）：删快照判据 `wasQueued`（:4680）；出站分支 `let outcome = await fileSender.cancelTransfer(record.id)`，文案判据改 `if outcome.isQueuedCancellation`（活动+通知 `Transfer cancelled while queued` 既有键 :565 不变）；入站取消不经 FileSender，维持既有路径（`transferServer.cancelTransfer` :4689 分支零改动）。
- **行为等价性显式声明**（设计稿字面）：非 `.removedFromQueue` 分支（forwardedCancel/unknown）零本地文案发布、依赖既有取消回调链（`performInFlightCancellation` 的 onCancelled/失败汇总呈现）收尾——与现状行为等价，仅排队取消文案的判据来源由快照改为返回值。
- `OutboundTransferQueue` 队列本体、`registerCancelHandler`、取消分档语义零改动（P2-A6 双路径观察项不在本批）。

**TDD（先红后绿，RuntimeCore 扩展成员）：**
- [ ] Step 1 写失败测试：`AirLaneRuntimeCoreSelfTests` 新增 `testOutboundCancelOutcomeIsQueuedCancellation()`——三分档断言：`.removedFromQueue` 为 true；`.forwardedCancel` / `.unknown` 为 false（`.unknown` 含 guard 失败路径语义注释）。
- [ ] Step 2 跑到失败：编译 FAIL（成员不存在）。
- [ ] Step 3 最小实现（扩展成员）。
- [ ] Step 4 跑到通过：`swift build` + 六 SelfTests 全绿（`OutboundCancelOutcome` 既有用例不回归）。
- FileSender/main.swift 接线无运行期断言红构造空间（app target 传输链路，架构约束同前）——验收以编译+回归+代码评审兜底。

**验收**：`cd macos && swift build` 零 error 零 warning + 六 SelfTests 全绿；`grep -n 'wasQueued' macos/Sources/AirLane/main.swift` 零命中（快照判据清除）。

**提交**：
```bash
git add macos/Sources/AirLaneRuntimeCore/OutboundTransferQueue.swift macos/Sources/AirLane/Service/FileSender.swift macos/Sources/AirLane/main.swift macos/Tests/AirLaneRuntimeCoreSelfTests/main.swift
git commit -m "fix(macos): 排队取消文案判据改用队列取消返回值"
```

**阶段四回执清单**：三卡 build 零警告 + 六 SelfTests 结果；ConsoleSupport/RuntimeCore 两组新 case 结果；wasQueued 清零确认；子菜单两路径（原位翻转 vs 关菜单重建）行为差异记录；锚点漂移记录；遗留点。

---

## 阶段五：收口（Task 13，无代码改动、无 commit）

### Task 13: 全量闸门终跑与对账收口

**目标**：按设计稿验收章逐条终跑自动化闸门、命名/键表对账、实机挂账清单交付协调席归档。

**Files:** 无（产出核对与清单文本，随回执流转、过程产物不入库；若门禁发现残留需修复，按对应任务返工另行 commit）。

- [ ] **Step 1: 构建与套件终跑**

Run: `cd macos && swift build`（debug）+ `swift build -c release`（Release 配置同验一次，设计稿验收章口径）+ 六 SelfTests 逐个实跑。
Expected: 两配置零 error 零 warning；六 SelfTests 全绿。

- [ ] **Step 2: grep 闸门全清单（设计稿验收章逐字）**

```bash
# 项二（死码链）
grep -rn 'RequestOverlayView\|startRequest\|awaitRequestAction\|showRequest\|askUser\|\bisRequesting\b' macos/Sources
# 项一（两条）
grep -rn 'settingsLastSeenLabel' macos/Sources/AirLane
grep -n 'statusLabel' macos/Sources/AirLane/UI/AirLaneSettingsWindowController.swift
# 项四（UpdateService 七符号）
grep -n 'isUpdateReady\|isAvailable\|unavailableReason\|onStatusChange\|installUpdate\|checkUpdate\|showUnavailableAlert' macos/Sources/AirLane/Service/UpdateService.swift
# 项三（设置面）
grep -rn 'Check for Updates\|Auto-check for updates\|setAutoUpdateEnabled\|manualCheckUpdate' macos/Sources/AirLane
# 项十（快照判据）
grep -n 'wasQueued' macos/Sources/AirLane/main.swift
```
Expected: 前四条（设计稿验收章原四条）+ wasQueued 全零（`\bisRequesting\b` 词边界口径零命中；2026-12-10 协调席：isRequestingInBackground 为活成员保留，无词边界口径误命中）。附加自查（AGENTS.md 三件）：过程词族（批次/轮次/原为/改为/曾/临时——注释与 commit 全域）、本批临时代号、悬空引用零残留。

- [ ] **Step 3: 命名与键表对账**

- NAMING.md「M3-0.3b 打磨批命名」3 名与实施一致（`OutboundCancelOutcome.isQueuedCancellation` / `ClipboardPayloadRules.isClipboardTextRequest` / `DeviceRowSubmenuAction`），零临时代号入库。
- 键表对账：新键 `Startup` 恰一处；旧键 `Startup & Updates` 零残留；项五子菜单三键复用既有零新增；全批无其他键变更。

- [ ] **Step 4: 实机挂账清单交付（归 IL1RQJ 统一验证清单，不作门禁）**

见下节「实机挂账」全清单，随本批 issue 归档交协调席。

**阶段五回执清单（= 本批完工回执）**：debug+Release 两配置构建结果；六 SelfTests 终跑结果；grep 全清单逐条结果（含假阳性人工归零记录）；命名/键表对账结果；实机挂账清单交付确认；各阶段遗留点终表。

---

## 验收口径汇总（自动化闸门，本批完成口径）

**本批完成 = 十项处置全部落地 + 自动化闸门全绿 + 实机挂账清单归档。**

1. `cd macos && swift build`：零 error 零 warning（debug + Release 各一；项九警告消除后全程零警告）。
2. 六个 SelfTests 逐个实跑全绿；本批新增 case 三组：
   - `ClipboardPayloadRules.isClipboardTextRequest`（单文件命中×2 形态/多文件不命中/非 txt 不命中/超长 stem 不命中——任务 9）
   - `OutboundCancelOutcome.isQueuedCancellation`（三分档，含 guard 失败路径 `.unknown` 语义——任务 12）
   - `DeviceRowSubmenuAction` 行模型构建（首项恒切换选择/isFavorite 翻转项序断言语义 kind/canForget 缺省项集合——任务 10；文案由 app 渲染层查表不入自测）
3. 残留门禁（设计稿验收章逐字 + 本批补充，见 Task 13 Step 2 全清单）：项二/项一×2/项四/项三五条专项 grep + wasQueued 清零 + AGENTS.md 三件自查（过程词族/临时代号/悬空引用）。已知假阳性一处：`isRequesting` 命中 `isRequestingInBackground` 活成员（预期，人工归零）。
4. **实机项（本批不设门，随 issue 归档、统一验证勾销）**：清单见下节。

## 实机挂账（统一验证清单 IL1RQJ 追加项，不作阶段闸门）

**留评四条实机类开放项（设计稿「留给评审的关注点」收敛终态，归属列明）：**

| # | 项 | 内容 | 归属 |
|---|---|---|---|
| 1 | 8a 装机实测 | E 节末七行 Windows 列码位终核（本稿预填 Refresh U+E72C / PowerButton U+E7E8 / Stop U+E71A / FavoriteStar U+E734 / FavoriteStarFill U+E735 / Cancel U+E711 / CheckMark U+E73E）；HourGlass 官方集合未见——三候选（Clock U+E917 / Stopwatch U+E916 / Processing U+E9F5）或另定，以 Windows 席位装机实测为最终依据；E 节回写动作随实测后的实施批（本批零实施——「开发中不改其他文档」纪律） | Windows 席位装机实测 → 实测批次回写 |
| 2 | 8b 鸡-蛋 | 极快拖放至状态栏按钮是否漏接（挂载 main.swift:1904 依赖拖放会话监测 :2054 触发）——多次极快拖放观察 FileLogger DragSession 日志（`DropTargetView.draggingEntered` 无日志即未投递）；漏接则修（挂载提前 leftMouseDown），不漏则关闭 | 统一验证清单（实机验收定夺） |
| 3 | 7b 横幅飞机落位 | `design-assets/airlane-wide-banner.svg:34` `scale(0.165)`（4c8a92b 定稿几何补偿）是否回调 0.175——BOSS 统一验证目视后定；本批不实施（contingent 已定案） | 统一验证清单（BOSS 目视定夺） |
| 4 | 项五 chevron | NSMenu 系统 submenu 右箭头在视图项（DeviceMenuItemView）上是否实际绘制——不绘则回退自绘 chevron 槽位升级 | 统一验证清单（实机观察） |

**设计稿验收章第 4 条实机项全清单（随本批 issue 归档、统一验证时逐项勾销）：**

1. 设置页双页徽标一致性（项一：同一设备两页在线/Live 一致、离线/Offline 一致、图标淡化与徽标同拍；中文态徽标「在线/离线」）
2. 更新页收窄呈现（项三：单行+分组名「启动」，中英两态）
3. 纯键盘两级回车逐项（项五：方向键高亮设备行、回车展开子菜单、子菜单首项回车=切换选择并关菜单、收藏/忘记子菜单项回车触发）
4. 鼠标路径不回归（项五：点行主体勾选菜单保持打开、星标原位翻转、关闭高亮行出现）
5. VoiceOver（项五：默认激活走 action 关菜单路径、customActions 三操作不回归）
6. chevron 系统右箭头绘制（项五，即留评四条之 4；不绘则按回退方案升级）
7. 完成通知点正文＝Finder 揭示（项 7a：与点按钮一致）；incoming 点正文＝聚焦弹窗（现状）；剪贴板/失败点正文＝无动作
8. 极快拖放鸡-蛋观察（项 8b，即留评四条之 2）
9. 接收确认双通道不回归（项二：系统通知+NSAlert 弹窗行为与基线一致）
10. 排队项取消文案与实际路径一致（项十：排队取消呈「已取消排队中的传输」、执行中取消走既有回调链呈现——窄竞态由代码判据修正保障）
11. 横幅飞机落位目视（项 7b，即留评四条之 3；是否回调由 BOSS 定）

## 防分叉与纪律

- **Git 红线（本批任务书）**：禁 push、禁 amend 已有 commit、禁 force push、禁 rebase、禁 `--hard reset`；单笔任务 commit 用白名单 `git add` 显式文件清单（各卡「提交」节已列全），禁 `git add -A`。
- **运行红线**：禁 `bash build.sh`（BOSS 实例运行中，会杀进程重启）；执行席禁一切 GUI 操作、禁启动 AirLane.app、禁 `swift run AirLane`、禁设 `AIRLANE_SELFTEST_LOOPBACK`。验证只走 `swift build` + 六 SelfTests + grep。
- **范围红线**：只做设计稿十项处置（项七 7b/项八 8a/8b/项 11 定案零实施，附录 P2 六条零实施）；「不做的部分」任一项出现诱惑即停，上报协调席。项实质是功能变更而非打磨的，如实标「升级待裁决」。
- **文档纪律**：开发中不改其他文档（E 节回写归 Windows 实测批次；P2-A5 已由协调席另行回写笔处理完毕，不在本批）；过程产物不入库。
- **卡壳/契约疑点**（设计稿与本计划出入、锚点语义漂移、实现与命名清单冲突、grep 假阳性判定存疑）一律停下上报协调席，不擅自改契约。
- commit message 中文写最终形态结论（现状与设计理由），无演进叙事无过程词。

## 执行方式（既定）

- macOS 域全部任务（1–13）：协调席派代理逐任务推进（subagent-driven-development 或 executing-plans，由派发方选定）；每任务独立提交、独立验证；全程 `feature/m2b-macos` 主工作树、顺序 commit。
- 并行口径：任务 3（独占 DropZoneWindow.swift）与任务 6/7、8/9、11 零文件交叠可并行派发，commit 仍按任务号线性入库；任务 4/5 与 8、任务 6 与 11 同文件不可/不宜并行（见阶段总览依赖序说明）。
- 阶段回执制：每阶段末回执（门禁命令结果 + 阶段验收物 + 遗留点）经协调席确认后进下一段；实机项不入回执门。
- 实机验证：全部归统一验证清单（IL1RQJ），协调席随本批 issue 归档；本批零真机操作。

## 给协调席的关注点（计划起草时发现，5 条）

1. **`isRequestingInBackground` 假阳性**：设计稿项二验收 grep `'isRequesting'` 无词边界，会命中同名前缀活成员 `isRequestingInBackground`（main.swift 十处 + StatusMenuController.swift:113，在途接收指示位，驱动状态栏图标与快照）。本计划处置：验收命令保持设计稿原文（契约不改），命中处逐条人工核对归零记录回执；若协调席裁定改词边界口径（如 `grep -w`），回执中记录裁定与命令形态。
2. **阶段划分微调一处**：项三由任务书建议的阶段三移入阶段二（任务 4，先于任务 5 执行）——理由三条见阶段总览（设计稿「项 3 与项 4 同批实施」硬依赖 / 项四验收 grep 含 checkUpdate 须项三先行 / 同条死码链一次清完）。阶段三因此为纯呈现口径两卡。
3. **行号微漂三处**（锚点勘察定案差分表）：DropZoneWindow.statusLabel 实为 :146（稿 :148）、StatusItemIconRenderState.init 实为 :5344-5347（稿 :5342-5346）、requestIncomingTransferDecision func 实为 :2538（稿 :2537 起）。零语义偏差，执行以符号定位。
4. **项五子菜单两路径行为差异**：子菜单收藏/忘记触发后菜单关闭、下次打开按新态重建（动作行先例）；鼠标行内星标原位翻转菜单保持打开（现状）。两路径并存为既定设计（设计稿「鼠标路径不变」字面），已列入实机核对项 3/4。
5. **8a 零实施挂账确认**：E 节码位回写不在本批（设计稿明文「本批纪律『开发中不改其他文档』」+「以 Windows 席位装机实测为最终依据」）——本计划仅在实机挂账节列明归属，不设实施卡。
