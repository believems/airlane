# M3-0.3a 功能补齐（图片剪贴板 / 多选群发 / 传输队列）实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 按已评审设计稿把三项能力补齐：图片剪贴板同步（双端）、发送侧多选群发（双端）、传输队列管理（双端）。剪贴板同步从文本扩到图片（PNG 负载约定 + 64MB 上限 + 写回抑制），目标选择从单选/全选细化到任意子集（勾选集合 + 统一发送管道 + 三态汇总），发送会话从即发即忘升级为可排队/可取消/可重试（出站队列 K=3 + 取消分档 + retry 入队）。全部限定 LocalSend v2 标准协议语义内，断点续传出局。

**Architecture:** macOS 域两条主线——判定与编排逻辑下沉 `AirLaneRuntimeCore`（`isClipboardImagePayload` 判定、`OutboundTransferQueue` 队列调度、`MultiTargetSendCoordinator` 多目标编排、批次聚合与迁移纯函数，全部 fake 注入可 SelfTest），`FileSender` 保留单会话执行薄壳（会话级 PIN 策略参数 + 经队列接线）；app 层四处不一致的多目标并行形态（sendClipboard 并行 / chooseFiles 并行 / drop 串行 / 自动同步并行）收敛到 `sendToSelectedGroups` 统一薄壳。Windows 域同语义对齐——`ClipboardWatcher` 双探测（IClipboardProbe 图片读写扩展）、`OutgoingTransferQueue`、`SendTargetsSelection` 发送页多选、「进行中的传输」列表区。双端 64MB 同值、群发遇 PIN 不弹（failureCode 既有路径）。

**Tech Stack:** macOS——Swift 6.1（SwiftPM：AirLaneRuntimeCore + app target + 六 SelfTests，无新增依赖）；Windows——C# WinUI（feature/m2b-windows 基线，resw 六语言）。

**Spec:** `docs/superpowers/specs/2026-12-10-m3a-feature-completion-design.md`（唯一事实源；执行者设计稿与本计划两份都读，含「双端语义一致表」「不做的部分」「命名清单」「本地化键清单」。范围以设计稿为界，不得扩大或缩小）

## Global Constraints

- **分支与执行域**：macOS 域在 `feature/m2b-macos` 主工作树直接推进（本会话派代理执行，不开新分支）；Windows 域在 `feature/m2b-windows@0dabb54` 继续推进（任务书由协调席另行生成、经 Gitee issue 交 Windows 执行席——本计划 Windows 任务卡即任务书底稿事实源）。双域合流时序由 BOSS 控制。
- **验证口径（macOS）**：`cd macos && swift build` 零 error；六个 SelfTests 逐个实跑 `swift run AirLaneRuntimeCoreSelfTests` / `AirLaneUpdaterSelfTests` / `AirLaneDragHandoffSelfTests` / `AirLaneAutomationSupportSelfTests` / `AirLaneConsoleSupportSelfTests` / `AirLaneDiscoverySupportSelfTests`；`swift test` 不作口径（executableTarget 报 no tests found）。
- **验证口径（Windows）**：`dotnet build` 零 error；`dotnet test` 不低于基线（[TestMethod] 合计口径沿用 m2a）。
- **禁止运行 `bash build.sh`**（它会杀掉并重启 BOSS 正在使用的 AirLane 实例）；禁止启动任何 AirLane.app 实例；禁止 `swift run AirLane`；禁止设置 `AIRLANE_SELFTEST_LOOPBACK`。
- 禁 amend 已有 commit、force push、`--hard reset`；commit message 规范 `<type>(<scope>): <中文描述>`（type=feat|fix|docs|refactor|test|chore，scope=macos|windows|shared|docs），写最终结论、禁过程叙事；白名单 `git add` 显式文件清单，禁 `git add -A`。
- 不新增 SelfTest target（总数保持 6）；新用例加进对应现有 SelfTests。
- 新命名先入 `docs/NAMING.md` 宪章再用（本计划全部新名见任务 1 清单：设计稿命名清单 11 行 + **计划补入 9 名**——`ClipboardPayloadRules`、`clipboardImageByteLimit`、`DeviceSelectionMigration`、`SendBatchSummary`、`SendBatchOutcomeKind`、`SendBatchResult`、`PinPromptPolicy`、`TransferBatchProgress`、`ClipboardImageSyncEnabled`；合计 21 名，Windows 侧 6 名）。
- 本地化键入表纪律：macOS 英文原文为键、中文入 `AirLaneLocalization.simplifiedChinese`；Windows 键入 `windows/src/AirLane.App/Strings/<lang>/App.resw` 六语言（zh-CN/en-US 值按设计稿表，fr-FR/es-ES/ja-JP/ko-KR 随批补齐）。**插值键机制（C3 定案）**：表值存模板——保留 `\(sender)`/`\(names)`/`\(n)`/`\(succeeded)`/`\(count)` 占位形态原样入表，消费端以 `replacingOccurrences(of:)` 逐占位替换；本地化表无既有插值机制，不得表述为「与既有写法一致」。
- 残留门禁沿用既有口径：`grep -rn "AirSend\|Tonarink" macos/`（macOS 域）/ 对应 Windows 工作树（Windows 域）零新增（例外：THIRD_PARTY_NOTICES 档案区、`LocalSendDotNet` 协议语义名、代码内 LocalSend 协议字符串如 API 路径）。
- **范围纪律**：只做设计稿三功能；断点续传、私扩展协议、出站暂停/恢复、Windows 重试入口、批量全部重试、传输限速、并发上限配置面、非 PNG 透传均为「不做的部分」，实施中发现诱惑即停、上报协调席。
- **阶段回执制**：五阶段，每阶段末回执验收（门禁命令结果 + 阶段验收物 + 遗留点）经协调席确认后才进下一段；自动化闸门逐阶段执行。
- **实机项一律归统一验证清单**：本批不设实机门、不逐任务真机核对；实机项清单见「验收口径汇总」节，随本批 issue 归档、统一验证时逐项勾销。
- **行号锚点基线**：macOS 锚点为 `feature/m2b-macos@75f6ce4` 实测勘察值（任务推进中会漂移，以符号定位为准）；Windows 锚点全部取自 `feature/m2b-windows@0dabb54`（设计稿基线声明），macOS 主工作树的 `windows/` 目录为部分旧状态、不作为 Windows 锚点来源。
- 通知文案：英文键为键、中文入表；`Sending to \(n) devices...` 为显式键不复用前缀模式（设计稿既定）。

## Review Focus（设计稿隐含、最易踩的坑与归属验证）

1. **图片写回回环风暴**——写回（setData/.png 或 CF_DIBV5）触发 changeCount 变化 → 再监听 → 再发送 → 死循环。防线是序列号抑制 + `RecentDeliveryGate` 字节签名去重门双层，但 PNG 编码确定性、双端同开场景、写入与监听的时序竞态都可能在实施中破坏防线。合理期待：写回后监听零再触发。→ 任务 4 的「仅本机自测」回环 case（环境变量门控）+ 实机「双向同开 5 分钟无回环风暴」。
2. **加会话级图片检查时误伤文本判定现状**——`finalizeReceiverSession` 的图片短路要求「整会话单文件」，而文本判定现状是逐文件短路（多文件会话中的 clipboard.txt 也短路写回）。设计稿明文「本批不动文本侧」：插入图片分支不得改变 `isClipboardPayload` 逐文件语义。→ 任务 5 验收含文本侧行为零变化的核对步骤。
3. **队列粒度：组执行单元 vs TransferRecord**——多选 N 组 = N 个执行单元入队（并发上限 K 约束执行单元）；组内 candidates 串行 fallback 保留在执行单元内部，每候选一次 `sendFiles` = 一个独立 record（现状语义不动，「同 record 换候选」合并留后续批）。把 K 错解为「record 并发」或把 fallback 提到队列层都会破坏设计语义。→ 任务 10/11 的接口语义与 SelfTest 并发断言按执行单元计。
4. **单选 401 弹 PIN 回归**——`FileSender` 加会话级 PIN 策略参数后，默认 `.prompt` 必须零行为变化（单台 401 弹窗重试一次）；多选 `.failFast` 直接失败且归类零改动（既有 401→`pin_rejected` failureCode 路径）。→ 任务 12 验收 + 实机「单选 401 弹 PIN 回归」项。
5. **onProgress 双消费点误伤**——废弃的只是 `FileSender.onProgress` 单回调的 dropZone 消费（main.swift:2891，didPerformDrop 内）；main.swift:3172 的 `transferServer.setOnProgress` 是接收侧另一条链路，不得连带废弃。→ 任务 17 验收含 grep 断言。

---

## 留实施计划项定案（六条，任务卡直接引用）

1. **Windows overlay 焦点行 vs「进行中」列表的分工与落点**：列表区落**发送页内、发送卡与设备卡之间**（不建独立页——SendPage 是即发操作面，独立页增加导航成本且与「发送后立即看到」场景割裂；形态对齐 macOS 设置窗 activeTransfers 列表，设计稿原话）。分工边界：**焦点行 = 最后一次前台主动操作（点卡即发/多选发送/广播/确认对话框）触发的会话**，呈现单会话进度 + 该台取消，该会话终态后焦点行消失不滞留；**列表区 = 全量出站会话**（含自动同步静默触发的、排队的、非焦点的），逐台行 = 设备名 + 进度 + 取消。后台新会话不抢占焦点行。两层并存、不重复计数（焦点会话在列表区也有行）。落点：任务 20。
2. **v3 键迁移落点**：在 `selectedDeviceGroupKeys` 属性初始化闭包迁移（对齐现状 `selectedDeviceGroupKey` 的 init 读 UserDefaults 形态，main.swift:272-273）：读 `selected_device_group_keys_v3`（字符串数组）；为 nil 或空数组时读旧 `selected_device_group_key_v2` 字符串值包**单元素集合**（旧值为 `"broadcast"` 时原样入集合——broadcast 键是集合合法成员，`targetGroupsForCurrentSelection` 见集合含 `"broadcast"` 即全选，与旧语义严格一致）；迁移命中后回写 v3 数组并 `removeObject` 旧 v2 键（防回退残留态）。didSet 持久化写 v3 数组。迁移纯逻辑抽 `AirLaneRuntimeCore` 可测函数（见任务 13）。落点：任务 13。
3. **Windows 图片同步开关键名落点**：**并列新键 `ClipboardImageSyncEnabled`**（settings store 独立字段，不扩展 `ScreenshotSync` 语义）。理由：ScreenshotSync 是 m2b 截图监视链路（文件系统触发），图片剪贴板是轮询链路，语义复用会混淆两个触发域；macOS 形态对应 = 文本/图片两独立开关，并列新键直白对应；目标设备沿用 `ClipboardSyncTargetFingerprints` 同一列表（设计稿既定「同一列表」）。该键名入宪（任务 1 补入）。落点：任务 8（Windows）。
4. **CF_DIBV5 解码器选型报备**：定案倾向——读侧优先注册 PNG 格式（`RegisterClipboardFormat("PNG")`，直接取 PNG 字节零转码）→ 回退 CF_DIBV5 经 **WIC**（`IWICImagingFactory`）DIB→PNG 转码；写侧 CF_DIBV5（WIC PNG 解码 → BGRA → `BITMAPV5HEADER`）+ 可选附注册 PNG 格式。选 WIC 而非 WinRT BitmapDecoder 的理由：`WindowsClipboardProbe` 全家已走 Win32 P/Invoke（WinRT Clipboard 线程限制规避，设计稿现状锚点），WIC 同为 Win32 组件线程模型一致；若实施中发现 WIC P/Invoke 面积过大需回退 WinRT BitmapDecoder（线程约束内执行），须在报备里如实写明理由与影响。**报备落点（M4 定案）＝设计稿《2026-12-10-m3a-feature-completion-design.md》「决策记录」章新增行**——NAMING.md 是命名宪章、不承载选型；报备内容四要素（候选对比/选定/理由/影响面）以新增决策行形式写入，由 Windows 实施首任务（任务 7）在设计稿上提交回写（设计稿属共享 docs，双分支各自提交、合流时合并）。落点：任务 7（Windows）；参见「给协调席的关注点」第 3 条。
5. **dropZone 聚合进度降级预案**：聚合数据缺失时回退**单焦点行**——触发条件二选一：批次会话集合中任一会话 `totalBytes <= 0`（聚合分母无效），或批次内活跃（非终态）会话数为 0 但批次未到终态（transferChanged 事件未到/丢失）。回退呈现 = 取批次内最新有进度事件的会话单独呈现进度行 + 其余以排队计数。批次终态三态文案不受降级影响照发。聚合纯计算抽 `AirLaneRuntimeCore` 可测函数（任务 17）。落点：任务 17。
6. **Windows 设备卡勾选与点卡即发的事件隔离**：**命中区隔离**——CheckBox 独立控件置于卡右上，控件点击不触发卡体即发（WinUI 事件不冒泡到父卡 Click 语义，天然隔离）；若核实发现设备卡是自绘统一命中区实现（非独立控件 Click），则按命中矩形判定：CheckBox 命中区内只 toggle 不触发即发，参照 macOS 菜单批 `DeviceRowHitTesting` 命中区先例。任务卡含核实步（先看 SendPage.cs 设备卡点击实现形态再选路径）。验收 = 点击勾选区零即发、点卡体正常即发。落点：任务 18（Windows）。

---

## 阶段总览（长线开发，五阶段，每阶段末回执验收）

| 阶段 | 任务 | 阶段交付物（回执验收物） |
|---|---|---|
| 一、地基定案与入宪入表 | 1–2 | 全部新命名入宪（合计 21 名：macOS 15 名 + Windows 6 名——Windows 为 `ClipboardWatcher`、`TryGetImageAsync`/`TrySetImageAsync`、`OutgoingTransferQueue`、`SendTargetsSelection`、`ClipboardImageSyncEnabled`）、macOS 本地化 12 键入表、双端锚点复核记录；零行为变化（命令口径验收） |
| 二、功能一图片剪贴板（macOS 先行 3–6，Windows 对齐 7–9） | 3–9 | 图片剪贴板同步双端落地：判定/写回/预检/手动入口/双探测/接收写回；图片判定与回环自测绿；双端 build+test 绿 |
| 三、功能二三地基 RuntimeCore 下沉 | 10–13 | `OutboundTransferQueue` + `MultiTargetSendCoordinator` 入 AirLaneRuntimeCore（fake 注入自测全绿）；FileSender PIN 策略参数与队列接线；v3 键迁移与集合化选择 |
| 四、macOS 多选与队列 UI 收敛 | 14–17 | 菜单设备行多选 + 统一管道四处收敛 + 三态汇总 + 队列呈现（queued 行/取消分档）+ dropZone 聚合与互串修复 |
| 五、Windows 多选队列与门禁收口 | 18–22 | Windows 设备卡多选 + 队列化发送 + 进行中列表区 + 六语言键；双端全量自动化闸门 + 实机项清单归档交底 |

依赖序说明：功能一不依赖二三（独立成阶段二）；功能二多选群发的并行受功能三队列约束，且两者的编排/调度组件同沉 RuntimeCore，故功能二三共用地基（阶段三）→ macOS UI 收敛（阶段四）→ Windows 对齐与收口（阶段五）。**跨域并行口径（I3 定案）**：macOS 域任务 3–6 回执后即可并行推进任务 10–13（功能一 macOS 侧与功能二三地基无代码依赖）；Windows 任务书 7–9 与 18–21 **同批生成交底**（语义依据是定稿设计稿，不必等阶段四产物）；阶段二总回执以双端结果为验收记录。每功能内 macOS 先行定锚、Windows 对齐。

---

## 阶段一：地基定案与入宪入表

### Task 1: 双端锚点复核与命名入宪

**Files:**
- Modify: `docs/NAMING.md`（新增「M3-0.3a 功能补齐批命名」小节）

**Interfaces:**
- Produces（入宪清单：设计稿命名清单 11 行 + **计划补入 9 名**，合计 21 名——Windows 侧 6 名、macOS 侧 15 名）：
  - macOS（AirLaneRuntimeCore / app target）：`isClipboardImagePayload`（**落点定案**：判定核心入 `AirLaneRuntimeCore` 纯函数——SelfTest 可达是设计稿验收硬项，HTTPTransferServer 持会话级单文件检查并调用；含义列按实际落点入宪，设计稿「实施若与上表出入，以实施时入宪为准」弹性条款行使）、`ClipboardPayloadRules`（判定规则与常量承载 enum，计划补入）、`clipboardImageByteLimit`（64MB 常量，计划补入）、`setContent(pngData:)`（ClipboardService 图片写回重载）、`selectedDeviceGroupKeys`（复数）/ 存储键 `selected_device_group_keys_v3`、`DeviceSelectionMigration`（v3 迁移纯函数，计划补入）、`OutboundTransferQueue`（出站会话队列调度器，AirLaneRuntimeCore，fake 可注入）、`MultiTargetSendCoordinator`（多选群发编排，AirLaneRuntimeCore，闭包注入传输执行器）、`SendBatchSummary` / `SendBatchOutcomeKind` / `SendBatchResult`（三态汇总与批次结果类型，对齐 Windows `SendBroadcastSummary` 先例，计划补入）、`sendToSelectedGroups`（main.swift 统一多目标发送入口薄壳）、`outboundSessionLimit`（常量 3）、`PinPromptPolicy`（会话级 PIN 策略枚举 prompt|failFast，计划补入）、`TransferBatchProgress`（dropZone 批次聚合纯函数，计划补入）
  - Windows：`ClipboardWatcher`（ClipboardTextWatcher 扩图片后改名）、`TryGetImageAsync` / `TrySetImageAsync`（IClipboardProbe 图片读写）、`OutgoingTransferQueue`（出站会话队列调度器）、`SendTargetsSelection`（发送页多选集合会话态）、`ClipboardImageSyncEnabled`（图片剪贴板同步开关，定案 3 补入）

- [ ] **Step 1: 复核设计稿行号锚点（macOS 域，75f6ce4）**

设计稿锚点基于 `1d0fedc`，本 HEAD 仅多一个 docs 提交，行号应一致。逐项重新定位并核对语义未变（下表为本计划勘察值）：

| 设计稿锚点 | 本计划勘察值（75f6ce4） |
|---|---|
| ClipboardService 轮询/抑制/写回 | `Service/ClipboardService.swift:29-35` / `45-63`（suppressedChangeCounts 9、RecentDeliveryGate 10）/ `75-84` setContent |
| onNewImage 自动发送 + 开关映射 | `main.swift:3026-3045`；`main.swift:146/159`（isAutoClipboardSyncEnabled / isAutoScreenshotSyncEnabled）；`RuntimeConfiguration.swift:76` clipboardImageSyncEnabled |
| ClipboardSender.sendImage | `Service/ClipboardSender.swift:27-36`（Mac_Clipboard_<epoch>.png、image/png） |
| finalizeReceiverSession / isClipboardPayload | `Service/HTTPTransferServer.swift:1580-1592`（文本短路）/ `1608-1623`（逐文件文本判定） |
| setOnTextReceived / shouldAcceptIncomingTransfer | `main.swift:3149-3155` / 定义 `2376`、消费 `3164` |
| sendClipboard 手动入口 | `main.swift:3735-3746`（只取文本、无文本通知） |
| selectedDeviceGroupKey / 旧存储键 | `main.swift:272-284` didSet 持久化；`273` 旧键 `selected_device_group_key_v2`（默认 "broadcast"）；broadcastSelectionKey `207` |
| targetGroupsForCurrentSelection | `main.swift:1089-1098` |
| 四处并行形态 | sendClipboard withTaskGroup `3766-3818`；chooseFilesToSend 逐组 Task `3821`（循环体 `3841-3854`）；didPerformDrop for-await 串行 `2764`（循环体约 `2905-2916`）；自动同步 `2999-3045` |
| 组内 candidates 串行 fallback | `main.swift:2722-2762` sendFilesWithFallback |
| 设置窗取消/重试按钮 | `UI/AirLaneSettingsView.swift:766-767`（cancelAction/retryAction 接线区） |
| 菜单传输卡 | `UI/TransferProgressMenuView.swift:11-17`（注释契约）、`120` updateProgress(activeProgressByID:) |
| RuntimeEventHub 泵 | `RuntimeEventHub.swift:4` transferChanged；`main.swift:2149-2181` handleRuntimeEvent / `2112` 接线；`main.swift:45` runtimeTransfersByID |
| FileSender 各锚点 | send `208`、performDirectTransfer `318`、cancelTransfer `194-206`、sendRemoteCancellation `712`、retry `168-187`、retrySpec 条件 `152-154`、401→pin_rejected `703`、onProgress 声明 `76` / 接线 `539` / 消费 `603` |
| TransferDomain | `TransferDomain.swift:12` clipboardImage、`18-19` TransferStatus.queued、`139-188` TransferRecord（transferredBytes/totalBytes/progress 计算属性） |
| dropZone 进度接线 | `main.swift:2891` fileSender.setOnProgress（didPerformDrop 内）；`3172` transferServer.setOnProgress（接收侧，不动） |
| retryTransfer UI 动作 | `main.swift:4317-4343` |

发现任何语义偏差（函数已不存在、行为与设计稿描述不符）即停下上报协调席。复核后的锚点表写进任务回执。

- [ ] **Step 2: 新名入宪**

在 `docs/NAMING.md` 新增「M3-0.3a 功能补齐批命名」小节，按 Interfaces 清单分 macOS / Windows 两栏列全（含存储键 `selected_device_group_keys_v3`）。全部为技术标识（英文直白），无航空隐喻词（transfer/queue/cancel/retry/selection 均直白）。`isClipboardImagePayload` 备注落点调整（RuntimeCore 判定核心 + HTTPTransferServer 会话级调用）。

- [ ] **Step 3: 提交**

```bash
git add docs/NAMING.md
git commit -m "docs(docs): M3-0.3a 功能补齐批新命名入宪"
```

### Task 2: macOS 本地化键入表

设计稿本地化键清单（macOS 12 键，全量一次入表；后续任务只消费不新增键）。

**Files:**
- Modify: `macos/Sources/AirLane/UI/AirLaneLocalization.swift`（`simplifiedChinese` 表新增 12 行）

**Interfaces:**
- Produces（键 → 中文，值按设计稿本地化键清单一字不差；插值键表值存模板、消费端 `replacingOccurrences(of:)` 替换——C3 定案详见 Step 1）：`Clipboard image received from \(sender)`、`Clipboard image sent to \(names)`、`No sendable content in the clipboard`、`Copy text or an image on this Mac, then send it again.`、`Image too large to sync`、`Queued`、`Sending to \(n) devices...`（显式键，禁止复用 `Sending to ` 前缀模式）、`Send target: \(n) devices`、`\(succeeded)/\(count) devices succeeded`、`Transfer cancelled while queued`、`Row selected`、`Row not selected`（C1 改名：原拟 `Selected`/`Not selected` 与既有「Selected:已选择」消费点（`AirLaneLocalization.swift:373`，设置页+设备行两处）撞键，改名后零耦合；值仍为「已选中/未选中」）。
- 既有键处置预登记（任务 6 执行）：`No text in the clipboard` / `Copy text on this Mac, then send it again.` 若 grep 确认仅 sendClipboard 无文本分支消费，任务 6 替换为内容无关新键后**删除旧两键**；若另有消费点则保留，回执记录。

- [ ] **Step 1: 入表**（12 键写入 simplifiedChinese。**插值键机制（C3 定案）**：表值存模板——`\(sender)`/`\(names)`/`\(n)`/`\(succeeded)`/`\(count)` 占位形态原样入表；本地化表无既有插值机制，消费端以 `replacingOccurrences(of:)` 逐占位替换，5 个插值键的落地路径见任务 5/6/14/15/16 消费说明）

- [ ] **Step 2: 构建验证**

Run: `cd macos && swift build` + 六 SelfTests
Expected: 零 error 全绿（纯数据表新增，无行为变化）。

- [ ] **Step 3: 提交**

```bash
git add macos/Sources/AirLane/UI/AirLaneLocalization.swift
git commit -m "feat(macos): 图片剪贴板与多选队列本地化键入表"
```

**阶段一回执清单**：锚点复核表（含偏差记录）、NAMING 新小节 diff、本地化 12 键入表 diff、`swift build` + 六 SelfTests 结果、零行为变化确认（无代码逻辑改动）。

---

## 阶段二：功能一图片剪贴板同步（macOS 先行定锚，Windows 对齐）

### Task 3: RuntimeCore 图片剪贴板判定与 64MB 上限（TDD）

设计稿「负载与判定约定」表 + 双端一致表「图片剪贴板·接收判定」行。**判定核心下沉 AirLaneRuntimeCore**（SelfTest 可达 = 设计稿验收硬项；`isClipboardImagePayload` 落点调整见任务 1）。

**前置核实（I4，先于写测试）**：查官方 LocalSend release 版本剪贴板图片负载形态（设计稿关注点 1 待核实项）——若定位到官方既定形态**且不在本任务判定集**，停下上报协调席裁定（判定集扩不扩、怎么扩由裁定定，不得自主扩）；一并复核文本判定集是否需联动（官方文本形态存在版本差异，AirLane 双口径已兼容，维持现状除非核实推翻）。核实结论（查了哪个 release、有无既定形态）写入任务回执。

**Files:**
- Create: `macos/Sources/AirLaneRuntimeCore/ClipboardPayloadRules.swift`
- Test: `macos/Tests/AirLaneRuntimeCoreSelfTests/main.swift`

**Interfaces:**
- Produces:
  - `public enum ClipboardPayloadRules`（纯静态，`import Foundation`）：
    - `public static let clipboardImageByteLimit: Int64 = 64 * 1024 * 1024`（67108864；接收判定与发送侧预检共用；双端同值见 Windows 任务 9）
    - `public static func isClipboardImagePayload(fileName: String, mimeType: String, byteSize: Int64) -> Bool`——全部条件：`byteSize > 0` 且 `<= clipboardImageByteLimit`；MIME（分号前、trim、`lowercased()`）== `image/png` 或 `image/jpeg`；文件名（lastPathComponent、`lowercased()`）命中三形态：`clipboard.png` ／ `clipboard-image.` + `png|jpg|bmp|gif` 扩展 ／ `mac_clipboard_` 前缀 + 非空纯数字中段 + `.png` 后缀（兼容既有 `Mac_Clipboard_<epoch>.png`，位数不设限——epoch 秒/毫秒位数不同）。文件名与 MIME 判定大小写不敏感。
  - 会话级单文件条件**不入本函数**（`files.count == 1` 由 HTTPTransferServer 侧判，见任务 5）——函数只做负载级判定，单一职责。
- 消费预告：任务 5（HTTPTransferServer 会话级检查调用）、任务 4/6（发送侧预检用常量）。

- [ ] **Step 1: 写失败测试**

`AirLaneRuntimeCoreSelfTests` 新增 `testClipboardImagePayloadRules()`（挂进 main 调用列表），断言矩阵：
- 命中：`clipboard.png`+`image/png`；`clipboard-image.png/jpg/bmp/gif`；`Mac_Clipboard_1699999999.png`；大写形态 `CLIPBOARD.PNG`、`Clipboard-Image.JPG`（大小写不敏感）；MIME `image/jpeg`；MIME 带参数 `image/png; charset=binary`；
- 不命中：普通图片 `photo.png`；MIME `application/octet-stream`；`clipboard.txt`；`mac_clipboard_abc.png`（中段非数字）；`mac_clipboard_.png`（中段空）；`byteSize == 0`；`byteSize == clipboardImageByteLimit + 1`（越界）；`clipboard-image.jpeg`（扩展集不含 jpeg——设计稿字面四扩展）；`.txt` + text/plain。
- 常量断言：`clipboardImageByteLimit == 67_108_864`。

- [ ] **Step 2: 跑到失败**

Run: `cd macos && swift run AirLaneRuntimeCoreSelfTests`
Expected: 编译 FAIL（类型不存在）。

- [ ] **Step 3: 最小实现**

新建 `ClipboardPayloadRules.swift` 按 Interfaces 实现（纯函数，无 UI/网络 import）。

- [ ] **Step 4: 跑到通过**

Run: `cd macos && swift build && swift run AirLaneRuntimeCoreSelfTests`
Expected: build 零 error；`AirLaneRuntimeCoreSelfTests passed`（新用例 + 既有全绿；后续任务同此口径不再重复写）。

- [ ] **Step 5: 提交**

```bash
git add macos/Sources/AirLaneRuntimeCore/ClipboardPayloadRules.swift macos/Tests/AirLaneRuntimeCoreSelfTests/main.swift
git commit -m "feat(macos): 图片剪贴板负载判定与 64MB 上限入 RuntimeCore"
```

### Task 4: ClipboardService 图片写回、新文件名与发送侧预检

设计稿「双端实现要点 macOS」节 + 数据流图。含「仅本机自测」回环 case 落位（AutomationSupport，NSPasteboard 原语级）。

**Files:**
- Modify: `macos/Sources/AirLane/Service/ClipboardService.swift`（`setContent(pngData:)` 重载）
- Modify: `macos/Sources/AirLane/Service/ClipboardSender.swift:27-36`（文件名换新约定）
- Modify: `macos/Sources/AirLane/main.swift:3026-3045`（onNewImage 回调加 64MB 预检 + 超限通知）
- Test: `macos/Tests/AirLaneAutomationSupportSelfTests/main.swift`（回环原语 case，环境变量门控）

**Interfaces:**
- Consumes: `ClipboardPayloadRules.clipboardImageByteLimit`（任务 3）；`NotificationService` 既有通知方法；`RecentDeliveryGate`（既有）。
- Produces:
  - `ClipboardService.setContent(_ pngData: Data)` 重载：`clearContents` + `setData(pngData, forType: .png)` + 写后 changeCount 进 `suppressedChangeCounts` 队列（容量 8 截断同文本侧 75-84）+ `lastChangeCount` 更新——抑制机制与文本共用。
  - `ClipboardSender.sendImage` 文件名 `Mac_Clipboard_<epoch>.png` → **`clipboard.png`**（双端自动同步统一形态；MIME/会话结构零改动；兼容判定集已含旧形态，任务 3）。
  - onNewImage 回调（main.swift:3026）预检：`pngData.count > clipboardImageByteLimit` → 不发送 + 通知「图片过大未同步」（`Image too large to sync` 键，走 notificationsEnabled 门控）+ 诊断日志；未超限走既有自动发送链路。
  - AutomationSupportSelfTests 新增 `testPasteboardImageWriteRoundTrip()`：**环境变量 `AIRLANE_SELFTEST_PASTEBOARD=1` 门控**，未设置时 print 跳过原因并 PASS（CI/沙箱跳过口径）；设置时验证 NSPasteboard 原语回环契约——写 `setData(png, .png)` 后 changeCount 递增、读回 bytes 相等、同数据二次写后 `RecentDeliveryGate` 同签名命中（抑制+去重双机制的原语级验证）。case 注释如实标注：本机实跑会覆写系统剪贴板。

- [ ] **Step 1: 写失败测试**（AutomationSupport 回环 case，先写门控骨架 + 断言，未设变量时跳过路径绿、门控逻辑编译依赖新断言函数）

- [ ] **Step 2: 实现三处改动**（重载/文件名/预检；预检位置在 onNewImage 消费处而非 ClipboardService 内——通知与静默语义编排归 app 层）

- [ ] **Step 3: 跑到通过**

Run: `cd macos && swift build` + 六 SelfTests
Expected: 零 error 全绿；未设 `AIRLANE_SELFTEST_PASTEBOARD` 时回环 case 打印 skipped 且 SelfTests 整体 PASS。

- [ ] **Step 4: 本机自测实跑（协调席或本机执行时）**

Run: `AIRLANE_SELFTEST_PASTEBOARD=1 swift run AirLaneAutomationSupportSelfTests`
Expected: 回环 case 实跑通过（写回→changeCount→读回→去重门命中）。此步**不入施工任务**（macOS 域会话禁设环境变量跑真剪贴板场景归协调席本机自测），写进阶段回执清单交协调席执行。

- [ ] **Step 5: 提交**

```bash
git add macos/Sources/AirLane/Service/ClipboardService.swift macos/Sources/AirLane/Service/ClipboardSender.swift macos/Sources/AirLane/main.swift macos/Tests/AirLaneAutomationSupportSelfTests/main.swift
git commit -m "feat(macos): 剪贴板图片写回与新文件名约定及发送侧预检"
```

### Task 5: 接收会话图片短路写回与图片通知

设计稿「双端实现要点 macOS」节：`isClipboardImagePayload` 判定 + **会话级单文件检查落实在 `finalizeReceiverSession`**（整会话单文件才走短路）+ `setOnImageReceived` 接线 + 图片专用文案；ask 档与文本同弹确认（`shouldAcceptIncomingTransfer` 无特判，现状直接沿用）。

**Files:**
- Modify: `macos/Sources/AirLane/Service/HTTPTransferServer.swift`（`finalizeReceiverSession` 1580 区 + 图片回调）
- Modify: `macos/Sources/AirLane/main.swift:3149-3155` 旁（`setOnImageReceived` 接线）
- Modify: `macos/Sources/AirLane/Service/NotificationService.swift`（图片通知方法，若既有方法形态不匹配）

**Interfaces:**
- Consumes: `ClipboardPayloadRules.isClipboardImagePayload`（任务 3）；`triggerTextReceived`/`setOnTextReceived` 既有模式（HTTPTransferServer:3149 形态）；`ClipboardService.setContent(pngData:)`（任务 4）。
- Produces:
  - `finalizeReceiverSession` 图片短路分支（**在既有逐文件循环之前**）：`session.files.count == 1 && ClipboardPayloadRules.isClipboardImagePayload(fileName:mimeType:byteSize:)` 命中 → 读暂存文件 Data → 不落盘（不进 `publishWithoutOverwrite`）→ `triggerImageReceived(data)` → 清理暂存（`removeItem`，与文本短路同款）→ return。不命中 → 走既有普通文件接收路径**零改动**。
  - **文本侧零改动护栏**：既有 `isClipboardPayload` 逐文件判定与短路行为原样保留（设计稿明文「本批不动文本侧」——多文件会话中的 clipboard.txt 仍逐文件短路写回）。
  - `setOnImageReceived`（HTTPTransferServer 回调注册，形态对齐 `setOnTextReceived`）+ `triggerImageReceived`。
  - main.swift 接线：`setOnImageReceived` → `clipboardService.setContent(pngData)` → 通知（`Clipboard image received from \(sender)` 键，notificationsEnabled 门控；**插值落地（C3）**：模板值经 `localized(...)` 取出后以 `replacingOccurrences(of:)` 把 `\(sender)` 占位替换为发送方显示名）。接收确认：`shouldAcceptIncomingTransfer` 消费点无特判（现状语义，代码不动，回执记录确认）。

- [ ] **Step 1: 实现短路分支与回调**（按 Interfaces；图片分支插在文件循环前，会话级单文件条件先判）

- [ ] **Step 2: 文本侧零改动核对**

Run: `cd macos && git diff macos/Sources/AirLane/Service/HTTPTransferServer.swift` 人工核对 `isClipboardPayload` 函数体与文本短路分支未被动（diff 只含新增图片分支/回调）；再跑六 SelfTests 全绿。

- [ ] **Step 3: 提交**

```bash
git add macos/Sources/AirLane/Service/HTTPTransferServer.swift macos/Sources/AirLane/main.swift macos/Sources/AirLane/Service/NotificationService.swift
git commit -m "feat(macos): 接收会话图片剪贴板短路写回与图片通知"
```

（说明：判定逻辑已在任务 3 SelfTest 锁定；本任务是 app target 接线，验收口径=构建+SelfTests 回归+文本侧零改动核对+短路路径不落盘的代码评审。完整「sendImage→写回→抑制不再发」链路归实机项，见验收口径汇总。）

### Task 6: 发送剪贴板入口文本图片双路径

设计稿「双端实现要点 macOS」节手动入口条：`sendClipboard()` 改「先文本、无文本查图片」双路径，空剪贴板文案改内容无关措辞。

**Files:**
- Modify: `macos/Sources/AirLane/main.swift:3735-3746`（sendClipboard 双路径）
- Modify: `macos/Sources/AirLane/Service/ClipboardService.swift`（抽「读当前图片为 PNG」方法，若既有探测逻辑不可复用）
- Modify: `macos/Sources/AirLane/UI/AirLaneLocalization.swift`（旧键处置：删除或保留，按 grep 结果）

**Interfaces:**
- Consumes: `ClipboardSender.sendImage`（既有；文件名已换 clipboard.png）；`ClipboardPayloadRules.clipboardImageByteLimit`；本地化键 `No sendable content in the clipboard` / `Copy text or an image on this Mac, then send it again.` / `Image too large to sync` / `Clipboard image sent to \(names)`（**插值落地（C3）**：模板值以 `replacingOccurrences(of:)` 把 `\(names)` 占位替换为目标名拼接串，拼接分隔符沿用 sendClipboard 既有 separator 形态）。
- Produces:
  - `sendClipboard()` 双路径：先 `string(forType: .string)`（既有）；无有效文本 → 取剪贴板图片（`data(forType: .png)`，无则 `.tiff` 经既有 TIFF→PNG 转码——复用 ClipboardService 探测路径抽出的读取方法）→ 有图且 ≤64MB：按现状多目标形态（withTaskGroup，任务 15 才收敛统一管道）逐目标 `sendImage`，通知 `Clipboard image sent to \(names)`；超限：通知 `Image too large to sync` 不发送；两者皆无：通知空剪贴板两键（内容无关措辞）。
  - 旧键处置：grep `No text in the clipboard` / `Copy text on this Mac, then send it again.` 消费点——仅本处则替换并从 simplifiedChinese 表删除旧两键；另有消费点则保留旧键、回执记录。

- [ ] **Step 1: 实现双路径**（含图片读取方法抽取；预检与超限通知对齐任务 4 口径）

- [ ] **Step 2: 构建验证 + 旧键处置核对**

Run: `cd macos && swift build` + 六 SelfTests；`grep -rn "No text in the clipboard\|Copy text on this Mac" macos/Sources/` 确认处置结果。
Expected: 零 error 全绿；旧键按 grep 结果处置并在回执记录。

- [ ] **Step 3: 提交**

```bash
git add macos/Sources/AirLane/main.swift macos/Sources/AirLane/Service/ClipboardService.swift macos/Sources/AirLane/UI/AirLaneLocalization.swift
git commit -m "feat(macos): 发送剪贴板入口文本图片双路径"
```

**阶段二 macOS 侧回执点（并行交底口径，I3）**：任务 3–6 完成回执（判定矩阵全绿 + 文本侧零改动核对 + 回环 case 本机自测待协调席执行 + 锚点漂移记录）经协调席确认后：协调席**同批生成功能一与功能二三的 Windows 任务书（任务 7–9 与 18–21 底稿一并交底——语义依据是定稿设计稿，不必等阶段四产物）**；macOS 域随即**并行推进任务 10–13**（与 Windows 侧并行）。阶段二总回执以双端功能一结果为验收记录。

### Task 7 (Win): IClipboardProbe 图片读写扩展与 CF_DIBV5 选型报备

设计稿「双端实现要点 Windows」第一条 + 关注点 7。**锚点基线 `feature/m2b-windows@0dabb54`；文件路径以该工作树实测为准（macOS 主工作树 windows/ 目录为旧状态，不作锚点来源）。**

**Files（文件名以设计稿锚点为事实源，路径 0dabb54 实测）:**
- Modify: `IClipboardProbe`（接口）+ `WindowsClipboardProbe`（Win32 实现）
- Modify: `docs/superpowers/specs/2026-12-10-m3a-feature-completion-design.md`（「决策记录」章新增选型报备行——M4 定案落点；Windows 工作树上提交，双分支合流时合并）
- Test: 对应 Windows 测试项目新增 probe 契约测试（fake 注入）

**改动面 / 产出:**
- `IClipboardProbe` 扩展 `TryGetImageAsync` / `TrySetImageAsync`（已入宪）：
  - 读：优先注册 PNG 格式（`RegisterClipboardFormat("PNG")`）直接取 PNG 字节；回退 CF_DIBV5 → PNG 转码（WIC，选型见定案 4）。
  - 写：`SetClipboardData` CF_DIBV5（PNG 解码 BGRA → `BITMAPV5HEADER`）+ 可选附注册 PNG 格式；写后序列号抑制复用现有队列。
  - 返回形态对齐既有 probe 三方法风格（Try 语义 + 流/字节数组）。
- **选型报备**：按定案 4（M4 定案落点）写入设计稿「决策记录」章新增行——报备内容含 WIC vs WinRT BitmapDecoder 对比（候选/选定/理由/影响面四要素）、读侧注册 PNG 优先的理由、若实施中改选 WinRT 需如实回写。

**验收（自动化可锁）:**
- `dotnet build` 零 error；
- fake probe 注入的契约单测：编排方（任务 8 的监听器/自动同步）以 fake probe 断言「读图片 → 获得流与签名」「写图片 → 调用写路径」的接口契约（Win32 本体不单测，真机行为归统一验证清单实机项）；
- 设计稿「决策记录」章含本任务新增的选型报备行（四要素齐全）。

**命名对照:** `TryGetImageAsync` / `TrySetImageAsync`（已入宪）。**本地化键:** 无。

### Task 8 (Win): ClipboardWatcher 双探测与自动图片同步

设计稿「双端实现要点 Windows」第二、三条 + 定案 3。锚点基线同上（`ClipboardTextWatcher.cs` / `AutoClipboardSync.cs` / `AutoClipboardSyncGateway` 为 0dabb54 文件）。

**Files（同上口径）:**
- Modify: `ClipboardTextWatcher.cs` → 改名 `ClipboardWatcher`（文件与类名；文本+图片双探测）
- Modify: `AutoClipboardSync.cs`（图片分支）+ 设置 store（新键）+ 设置页（开关 UI）
- Test: 双探测编排 fake probe 单测

**改动面 / 产出:**
- 监听器扩双探测：既有 3 秒轮询 + 文本探测保留；新增图片探测（`TryGetImageAsync`）→ 图片签名（字节数+哈希）过 `RecentDeliveryGate` → `onImage` 事件；写回序列号抑制复用现有队列。
- `AutoClipboardSync` 图片分支：读图 → **64MB 预检**（超限不发 + 通知 `ImageTooLargeToSync`）→ `SendStreamItem("clipboard.png", image/png)` → 逐台静默发送（失败不阻断，对齐文本既有形态）。
- **门控开关（定案 3）**：并列新键 `ClipboardImageSyncEnabled`（已入宪），不扩展 `ScreenshotSync` 语义；目标设备沿用 `ClipboardSyncTargetFingerprints` 同一列表；设置页开关 UI 对齐 `ClipboardSyncEnabled` 既有形态；文本开关挂 `ClipboardSyncEnabled` 不动。
- 双开关形态对应 macOS（文本 `isAutoClipboardSyncEnabled` / 图片 `isAutoScreenshotSyncEnabled`），**形态对应而非同名同构**（设计稿口径，不做「统一开关」表述）。

**验收（自动化可锁）:**
- `dotnet build` 零 error；
- fake probe 单测：图片探测触发 → 自动同步发送调用（文件名 `clipboard.png` + MIME `image/png` 断言）；超限不发且通知路径触发；图片开关关闭不发送；文本路径回归不受影响；
- grep：`ClipboardTextWatcher` 旧名零残留（改名彻底）。

**命名对照:** `ClipboardWatcher`、`ClipboardImageSyncEnabled`（已入宪）。**本地化键:** `ImageTooLargeToSync`。

### Task 9 (Win): 剪贴板图片接收写回

设计稿「双端实现要点 Windows」第四条 + 双端一致表「图片剪贴板·接收判定/写回/接收确认」行。锚点：`TransferPresentation.cs:6-10` `IsTextTransfer`、`IncomingTransferCoordinator.cs:36-42` Allow 档短路、`91-110` `AcceptTextInBackgroundAsync`（0dabb54 基线）。

**前置核实（I4，先于写测试）**：与 macOS 任务 3 同口径——查官方 LocalSend release 版本剪贴板图片负载形态，若发现官方既定形态**且不在本任务判定集**，停下上报协调席裁定（不自主扩判定集）；核实结论写入任务回执（Windows 席与 macOS 席的核实结论在阶段二回执对齐，判定集双端口径以设计稿为准）。

**Files（同上口径）:**
- Modify: `TransferPresentation.cs`（新增图片判定）+ `IncomingTransferCoordinator.cs`（图片分支+写回）
- Modify: resw（zh-CN/en-US 值，任务 21 补其余四语言）
- Test: 图片判定单测 + 写回编排 fake 测试

**改动面 / 产出:**
- `IsTextTransfer` 旁新增 `IsClipboardImageTransfer`（与 macOS 同口径独立实现）：**整会话单项**（`items is [var item]` 单项口径对齐）+ MIME `image/png`/`image/jpeg` + 文件名形态匹配（`clipboard.png` / `clipboard-image.<png|jpg|bmp|gif>` / `Mac_Clipboard_<数字>.png`）+ ≤64MB，大小写不敏感。
- **64MB 常量**：Windows 侧独立常量（与判定同文件，如 `ClipboardImageByteLimit`，内部常量不入宪）；**双端同值**——值写死 `67108864`，与 macOS `clipboardImageByteLimit` 相等（合流核对门禁，见任务 22）。
- Allow 档：图片判定命中 → 后台接收旁路（`AcceptTextInBackgroundAsync` 旁图片分支）→ 读暂存/落盘文件 → 写回剪贴板（经 `AutoClipboardSyncGateway` 带抑制）→ 图片专用通知；ask 档 overlay 接受后同样写回（对齐文本「接受即写板」语义）；写回失败通知 `ClipboardImageWriteFailed`。
- 不命中：走普通文件接收现有路径零改动。

**验收（自动化可锁）:**
- `dotnet build` 零 error；`dotnet test` 不低于基线；
- 判定单测：三形态命中 / 普通图片不命中 / 大小越界不命中 / 多项会话不命中 / 大小写不敏感 / `clipboard-image.jpeg` 不命中（与 macOS 矩阵同口径）；
- 写回编排 fake 测试：命中 → 写回路径调用（经 Gateway 带抑制断言）→ 通知触发；ask 档接受后写回。

**命名对照:** 无新增（判定函数为 Windows 内部实现，非公共 API 命名面）。**本地化键:** `NotificationClipboardImageReceived`、`ClipboardImageWriteFailed`、复用 `ClipboardImage` 既有键。

**阶段二回执清单**：双端功能一落地——macOS 任务 3–6（判定矩阵、文本侧零改动核对、回环 case 本机自测结果、旧键处置）+ Windows 任务 7–9（build/test 结果、选型报备、改名 grep、双端判定矩阵口径一致性比对记录）；双端 64MB 值核对（67108864 各自回执自查，合流终核对）；遗留点如实记录。统一验证清单实机项（三向互发矩阵、回环风暴）随本批 issue 归档（见验收口径汇总）。

---

## 阶段三：功能二三地基 RuntimeCore 下沉

### Task 10: OutboundTransferQueue 出站会话队列调度器（TDD）

设计稿「队列模型」节 + I5 可测性要求 + 命名清单。K=3（对齐 macOS 单会话内 3 并发 upload 既有常量；不做配置面）。

**Files:**
- Create: `macos/Sources/AirLaneRuntimeCore/OutboundTransferQueue.swift`
- Test: `macos/Tests/AirLaneRuntimeCoreSelfTests/main.swift`

**Interfaces:**
- Produces:
  - `public actor OutboundTransferQueue`：
    - `public init(sessionLimit: Int = outboundSessionLimit)`
    - `public func submit(_ work: @Sendable () async -> Void) async -> OutboundQueueTicket`——执行单元提交：inFlight < sessionLimit 时立即启动，否则入队（`queued`）；任一单元结束（work 返回或抛出）即出队下一个。
    - `public func registerCancelHandler(_ ticket: OutboundQueueTicket, _ handler: @Sendable () async -> Void) async`——inFlight 单元注册取消句柄（FileSender 会话执行中注册，指向本地中断 + `POST /cancel` 的既有 cancelTransfer 路径）。
    - `public func cancel(_ ticket: OutboundQueueTicket) async -> OutboundCancelOutcome`——取消分档：**queued（未启动）→ 从队列移除、不调 work、不调取消句柄**（远端会话不存在，不发 cancel——协议语义，取消分档表）；**inFlight → 调用已注册取消句柄**（尽力而为）；未知/已结束 → `.unknown`。`OutboundCancelOutcome`（removedFromQueue / forwardedCancel / unknown）。
    - 排队与终态出队语义：**执行单元**粒度（Review Focus 3——多选 N 组 = N 执行单元；组内 candidates fallback 在单元内，record 语义不动）。
  - `public let outboundSessionLimit: Int = 3`（模块级或 enum 常量；已入宪）。
- 消费预告：任务 12（FileSender 接线）、任务 11（coordinator 注入同一队列实例——K 全局约束）。

- [ ] **Step 1: 写失败测试**

`testOutboundTransferQueueScheduling()`（挂进 main 列表）：fake 执行闭包用 `CheckedContinuation` 手动控制开始/结束，断言：
- K=3：提交 3 个单元立即开始（并发计数峰值 3）；第 4 个提交后处于 queued（其 fake 未被调）；
- 1 个单元完成后第 4 个开始（出队 FIFO）；
- `cancel` queued 项 → `removedFromQueue` 且该项 work 永不被调、后续单元照常出队；
- `cancel` inFlight 项 → `forwardedCancel` 且注册的取消句柄被调；
- `cancel` 未知 ticket → `unknown`；
- 并发上限断言贯穿全程（峰值 ≤3）。

- [ ] **Step 2: 跑到失败** → 编译 FAIL（类型不存在）。

- [ ] **Step 3: 最小实现**（actor + 队列数组 + inFlight 集合；work 抛错同样视为结束出队——失败隔离语义）

- [ ] **Step 4: 跑到通过**（build + AirLaneRuntimeCoreSelfTests 全绿）

- [ ] **Step 5: 提交**

```bash
git add macos/Sources/AirLaneRuntimeCore/OutboundTransferQueue.swift macos/Tests/AirLaneRuntimeCoreSelfTests/main.swift
git commit -m "feat(macos): 出站传输队列调度器入 RuntimeCore"
```

### Task 11: MultiTargetSendCoordinator 多目标编排（TDD）

设计稿「会话模型」节（每台独立标准会话 / 并行受队列约束 / 失败隔离 / 三态汇总）+ I5 闭包注入。

**Files:**
- Create: `macos/Sources/AirLaneRuntimeCore/MultiTargetSendCoordinator.swift`
- Test: `macos/Tests/AirLaneRuntimeCoreSelfTests/main.swift`

**Interfaces:**
- Produces:
  - `public struct SendBatchTarget: Sendable, Hashable`（`key: String` + `displayName: String`——设备组键与展示名）；
  - `public enum SendBatchOutcomeKind: String, Sendable { case allSucceeded, partiallySucceeded, allFailed }`（对齐 Windows `SendBroadcastSummary` / `BroadcastOutcomeKind` 三态先例）；
  - `public struct SendBatchSummary: Sendable, Equatable`（`kind` + `succeededCount` + `totalCount` + `failedTargets: [SendBatchFailure]`（key/displayName/failureCode 字符串））；
  - `public struct SendBatchResult: Sendable`（`summary` + `launchedSessionIDs: [UUID]`——executor 正常返回的会话 ID 集合，dropZone 批次聚合消费（任务 17））；
  - `public final class MultiTargetSendCoordinator: Sendable`（或 struct）：`init(queue: OutboundTransferQueue)`；`func sendToTargets(_ targets: [SendBatchTarget], executor: @Sendable (SendBatchTarget) async throws -> UUID) async -> SendBatchResult`——每 target 一个执行单元 `queue.submit`（并行受 K 约束）；单 target 抛错不阻断其余（失败隔离，捕获进 `failedTargets`）；`failureCode` 从 Error 提取的闭包参数或既定协议（app 层传 `FileSender.failureCode(from:)` 闭包，计划定：`init(queue:failureCodeResolver:)` 注入，SelfTest 注入 fake resolver）。
  - executor 签名返回 UUID：FileSender.sendFiles 返回的会话 ID（组内 fallback 完成后的最终会话，见任务 12/15 接线）；抛错时该 target 的会话 ID 不进 launchedSessionIDs（失败即终态，不参与进行中聚合）。
- 消费预告：任务 15（sendToSelectedGroups 薄壳组装）。

- [ ] **Step 1: 写失败测试**

`testMultiTargetSendCoordinatorOutcomes()`：
- 3 target fake executor（1 抛错）→ `partiallySucceeded` + `succeededCount == 2` + `failedTargets` 恰含失败 key 与注入的 failureCode；
- 全成功 → `allSucceeded`；全失败 → `allFailed` + failedTargets 全量；
- 并发约束：与 Task 10 实例共用队列，fake executor 并发计数峰值 ≤ K（多目标编排受队列约束实证）；
- `launchedSessionIDs` == 成功 target 的返回 ID 集合。

- [ ] **Step 2: 跑到失败** → 编译 FAIL。

- [ ] **Step 3: 最小实现**（TaskGroup 汇聚各执行单元结果；每单元内部走 queue.submit——注意避免 TaskGroup 与队列双重并发语义冲突：单元并发完全由队列约束）

- [ ] **Step 4: 跑到通过**

- [ ] **Step 5: 提交**

```bash
git add macos/Sources/AirLaneRuntimeCore/MultiTargetSendCoordinator.swift macos/Tests/AirLaneRuntimeCoreSelfTests/main.swift
git commit -m "feat(macos): 多目标发送编排器入 RuntimeCore"
```

### Task 12: FileSender PIN 策略参数与队列接线薄壳化

设计稿「PIN 语义（落实路径）」+「重试」+ 队列模型「出站会话调度」+「FileSender 保留薄壳」。

**Files:**
- Modify: `macos/Sources/AirLane/Service/FileSender.swift`
- Modify: `macos/Sources/AirLane/main.swift`（组装接线：FileSender 持队列 + coordinator 实例）

**Interfaces:**
- Consumes: `OutboundTransferQueue`（任务 10）；`TransferCoordinator.register/transition/requestCancellation`（原样复用，状态机零改动）。
- Produces:
  - `enum PinPromptPolicy: String, Sendable { case prompt, failFast }`（已入宪）：
    - `sendFiles` / `sendData` / `sendImage` 增参 `pinPolicy: PinPromptPolicy = .prompt`——**默认 prompt = 单选现状零行为变化**（401 弹 `onPinRequired` 重试一次）；
    - `.failFast`：`performDirectTransfer` 的 401 处理分支（锚点 `FileSender.swift:354-364`；426 区是 `resolvePeerPin` 定义区，勿混）不调 `onPinRequired` 直接抛错——多选失败的归类零改动（既有 401→`pin_rejected` failureCode 路径 703 覆盖）。
  - 出站经队列：`sendFiles`/`sendData`/`sendImage` 注册 TransferRecord（`queued`——TransferStatus 既有 case，转换已合法）→ `queue.submit` 执行单元（单元内走既有 send/performDirectTransfer，状态转 `preparing` 等）→ 单元结束出队。
  - 取消分档接线：`cancelTransfer`（锚点 194-206）查会话阶段——队列内未启动 → `queue.cancel` 得 `removedFromQueue` → 本地 `finishCancelled`（**不发远端 cancel**）；执行中 → 现行为（本地令牌 + URLSession invalidateAndCancel + `sendRemoteCancellation` POST /cancel，锚点 712-735）。执行单元内 `registerCancelHandler` 指向现行为路径。
  - `retry(record)`（锚点 168-187）：起新会话**入队尾**（不插队，经同一 `queue.submit`）；文本=内存 payload 重发、文件=源路径重读存在性校验（现状语义不变）；图片剪贴板不可重试（无 retrySpec，`sendData` 锚点 152-154 现状即如此，不动）。
  - `FileSender.onProgress` 单回调**本任务不废弃**（任务 17 统一处理 dropZone 消费）。

- [ ] **Step 1: 实现策略参数与队列接线**（按 Interfaces；默认参数路径行为逐一核对现状不变）
- [ ] **Step 2: 构建验证 + 回归**

Run: `cd macos && swift build` + 六 SelfTests
Expected: 零 error 全绿。单选 401 弹 PIN 行为为实机回归项（入统一验证清单，见汇总）；代码评审核对 `.prompt` 默认路径 diff 零行为变化。

- [ ] **Step 3: 提交**

```bash
git add macos/Sources/AirLane/Service/FileSender.swift macos/Sources/AirLane/main.swift
git commit -m "feat(macos): FileSender 会话策略参数与队列接线薄壳化"
```

### Task 13: selectedDeviceGroupKeys v3 键与迁移（TDD 纯函数）

设计稿「macOS UI」节 + 关注点 9 + 定案 2。

**Files:**
- Create: `macos/Sources/AirLaneRuntimeCore/DeviceSelectionMigration.swift`
- Modify: `macos/Sources/AirLane/main.swift:272-284`（属性集合化+迁移）、`1089-1098`（targetGroupsForCurrentSelection 读集合）
- Test: `macos/Tests/AirLaneRuntimeCoreSelfTests/main.swift`

**Interfaces:**
- Produces:
  - `public enum DeviceSelectionMigration`（已入宪）：`static func migratedKeys(v3Value: [String]?, legacyValue: String?) -> [String]`——v3 数组非 nil 且非空 → 原样返回；否则 legacy 值非 nil → `[legacyValue]`（**含 `"broadcast"` 原样入集合**，广播键是合法成员）；两者皆无 → `[]`。返回 nil 语义区分留给调用方（回写 v3 + 清 v2 的动作在 main.swift）。
  - main.swift：`var selectedDeviceGroupKeys: Set<String>`（didSet 持久化写 `selected_device_group_keys_v3` 数组，含/不含 `"broadcast"` 均原样存）；init 闭包走 `DeviceSelectionMigration` + 迁移命中回写 v3 + `removeObject` v2 键（定案 2）。
  - `targetGroupsForCurrentSelection()` 改读集合：集合含 `broadcastSelectionKey` → 全部在线组（现状 broadcast 分支语义）；否则集合 ∩ 在线组（保持组排序、空集返回空）。**自动同步目标 = 菜单多选集合**（设计稿「与剪贴板自动同步的组合」节——现有语义扩展，onNewContent/onNewImage 消费同一函数）。
  - 旧 `selectedDeviceGroupKey` 属性：**本任务暂保留为派生/过渡**（部分消费点在任务 14 切换），任务 14 收口时决定删除或派生化（回执记录终态）。
  - selection 恢复逻辑（`main.swift:1059-1078` 单选恢复/重映射）：对集合逐键做失效清理（组消失则从集合移除）——保留恢复语义、适配集合，具体适配在任务 14 消费点切换时一并处理并回执。

- [ ] **Step 1: 写失败测试**（`testDeviceSelectionMigration()`：v3 非空原样 / v3 nil+legacy "abc" → ["abc"] / v3 nil+legacy "broadcast" → ["broadcast"] / v3 nil+legacy nil → [] / v3 空数组+legacy "abc" → ["abc"]）
- [ ] **Step 2: 跑到失败** → 编译 FAIL
- [ ] **Step 3: 最小实现 + main.swift 接线**（注意 `preferredTargetID`（278-284）等 didSet 副作用的集合化适配——副作用语义保留，触发条件改为集合变化时；如有无法等价适配的点，如实回执上报）
- [ ] **Step 4: 跑到通过**（build + 六 SelfTests）
- [ ] **Step 5: 提交**

```bash
git add macos/Sources/AirLaneRuntimeCore/DeviceSelectionMigration.swift macos/Sources/AirLane/main.swift macos/Tests/AirLaneRuntimeCoreSelfTests/main.swift
git commit -m "feat(macos): 菜单设备多选集合 v3 键与迁移"
```

**阶段三回执清单**：队列调度/多目标编排/迁移三组 SelfTests 全绿（含并发上限与取消分档断言）；FileSender prompt 默认路径零行为变化核对记录；锚点漂移记录；遗留点（selection 恢复适配细节、旧属性终态决定）如实记录。

---

## 阶段四：macOS 多选与队列 UI 收敛

### Task 14: 菜单设备行多选勾选与目标摘要

设计稿「macOS UI（菜单设备行多选）」节 + 无障碍条。

**Files:**
- Modify: `macos/Sources/AirLane/UI/DeviceMenuItemView.swift`（勾选态+VoiceOver）
- Modify: `macos/Sources/AirLane/UI/ActionMenuItemView.swift`（发送动作摘要副标题）
- Modify: `macos/Sources/AirLaneConsoleSupport/StatusMenuRowPlan.swift` + `StatusMenuSnapshot`（集合口径）
- Modify: `macos/Sources/AirLane/UI/StatusMenuController.swift` / `main.swift`（快照填充与点击接线）
- Test: `macos/Tests/AirLaneConsoleSupportSelfTests/main.swift`（状态矩阵用例更新）

**Interfaces:**
- Consumes: `selectedDeviceGroupKeys`（任务 13）；本地化键 `Row selected` / `Row not selected`（C1 改名后键，值「已选中/未选中」，与既有「Selected:已选择」消费点零耦合）/ `Send target: \(n) devices`（**插值落地（C3）**：模板值以 `replacingOccurrences(of:)` 把 `\(n)` 占位替换为目标数；单台呈现设备名不走插值）。
- Produces:
  - **点击行为定案**：点击设备行 = **切换该组键进/出集合**（多选互不排斥）；不再触发既有单选连接验证流（connecting 转圈呈现保留在行状态模型 `StatusMenuDeviceRowState.connecting`，本批点击不触发它——原「选为发送目标」的可达性确认职责移交发送时失败隔离兜底；此语义变化记入回执与统一验证清单核对项）。无障碍 customAction 维持现状形态（**M3 口径**：动作名 = 行标题 `row.title` 现状即如此，不新增本地化键、不因 toggle 语义改名），仅执行动作改为 toggle 勾选（与点击行同一路径）。
  - `StatusMenuSnapshot.selectedGroupKey: String` → `selectedGroupKeys: Set<String>`（集合口径；`broadcastRow(isCurrentTarget:)` = 集合含 broadcastKey；设备行 `.current` 状态规则 = `selectedGroupKeys.contains(groupKey)`（呈现行 = 非冲突单行或主候选行）；canForget 矩阵中 `selectedGroupKey == key` 的条件同步集合化（含集合含该键即可忘记口径保持）。
  - broadcast 行 = 「全部设备」快捷全选：勾选它 → 集合置 `["broadcast"]`（全选意图，其他成员清除）；取消勾选 → 集合为空。
  - 设备行勾选态呈现：复用菜单批「当前目标行尾对勾」形态（多行可并存）；VoiceOver `accessibilityLabel` 追加 `localized(isSelected ? "Row selected" : "Row not selected")`（C1 改名键）。
  - 发送动作摘要：菜单「发送剪贴板 / 发送文件…」动作行显示当前目标摘要——集合含 broadcast → `Send target: \(n) devices`（n=在线组数）；单台 → 设备名；多台 → `Send target: \(n) devices`。`ActionMenuItemView` 增可选副标题参数承载（实现形态由执行定，键已入表）。
  - ConsoleSupportSelfTests 状态矩阵用例更新为集合口径（**保持菜单批用例的其余断言不变**——只改 selectedGroupKey 相关断言为集合形态：多行勾选并存、broadcast 行选中、空集合无勾选；新增摘要行口径用例）。
  - 旧 `selectedDeviceGroupKey` 收口：全部快照/点击消费点切换到集合后，属性派生化（`selectedDeviceGroupKeys.count == 1 ? first : broadcast` 之类）或删除——以最小 diff 定，回执记录终态；selection 恢复逻辑（任务 13 遗留）一并切换。

- [ ] **Step 1: 更新 ConsoleSupportSelfTests 到集合口径（先红）**
- [ ] **Step 2: 实现 StatusMenuSnapshot/RowPlan 集合化**
- [ ] **Step 3: 跑到通过**（ConsoleSupportSelfTests 全绿）
- [ ] **Step 4: app 层接线**（DeviceMenuItemView 勾选态/点击 toggle/VoiceOver、StatusMenuController 快照填充、摘要行、旧属性收口）+ build + 六 SelfTests 全绿
- [ ] **Step 5: 提交**

```bash
git add macos/Sources/AirLane/UI/DeviceMenuItemView.swift macos/Sources/AirLaneConsoleSupport/StatusMenuRowPlan.swift macos/Sources/AirLane/UI/StatusMenuController.swift macos/Sources/AirLane/main.swift macos/Tests/AirLaneConsoleSupportSelfTests/main.swift macos/Sources/AirLane/UI/ActionMenuItemView.swift
git commit -m "feat(macos): 菜单设备行多选勾选与目标摘要"
```

### Task 15: 四路发送收敛统一管道与三态汇总

设计稿「会话模型」节（发送管道统一）+「与剪贴板自动同步的组合」+ 三态汇总（macOS 新增部分成功态）。

**Files:**
- Modify: `macos/Sources/AirLane/main.swift`（新增 `sendToSelectedGroups` 薄壳；四处消费点收敛：`3766-3818` sendClipboard / `3841-3854` chooseFilesToSend / `2764+2905-2916` didPerformDrop / `2999-3045` onNewContent+onNewImage）

**Interfaces:**
- Consumes: `MultiTargetSendCoordinator`（任务 11）、`FileSender`（任务 12，pinPolicy 参数）、`sendFilesWithFallback`（组内 fallback 既有函数 2722-2762）、`targetGroupsForCurrentSelection`（任务 13）。
- Produces:
  - `func sendToSelectedGroups(...)`（已入宪）：统一多目标发送入口薄壳——按 payload 形态（文本 `sendData`/文件 `sendFiles`/图片 `sendImage`）构造 targets（`SendBatchTarget` 集合）+ executor 闭包（**组执行单元**：组内 candidates 串行 fallback 即 `sendFilesWithFallback` 语义——逐候选独立 TransferRecord 现状保留），调 coordinator.sendToTargets 返回 `SendBatchResult`。
  - **PIN 策略入参**：单目标（targets.count == 1）→ `pinPolicy: .prompt`（现状弹窗）；多目标 → `.failFast`（不逐台弹、401→pin_rejected 该台失败继续——对齐 Windows 广播先例 `UseSendTransfer.cs:286-292`）。
  - **四处收敛**（全部改调 sendToSelectedGroups）：
    - sendClipboard：文本/图片双路径（任务 6 形态）经管道；图片通知 `Clipboard image sent to \(names)`；
    - chooseFilesToSend：文件 payload 经管道；
    - didPerformDrop：文件 payload 经管道（for-await 串行废除）；**批次句柄透传给 dropZone 聚合**（`SendBatchResult.launchedSessionIDs`，任务 17 消费；本任务先保留现状 dropZone 进度呈现）；
    - 自动同步 onNewContent/onNewImage：经管道 + **静默失败语义**（不弹通知，只诊断日志与控制台活动——设计稿明文；成功也不弹自动通知，维持文本自动同步现状）。
  - **三态汇总通知**（非静默路径）：全成（沿用既有形态如 `Clipboard sent to \(names)` / `Files sent` 活动记录）；**部分成功**（新键 `\(succeeded)/\(count) devices succeeded`，`Sending to \(n) devices...` 键用于发起时状态行）；全败（沿用既有失败通知形态）；取消排队 `Transfer cancelled while queued` 键入活动/通知文案（任务 16 消费同键）。**插值落地（C3）**：`\(names)`/`\(n)`/`\(succeeded)`/`\(count)` 四类占位均按任务 2 定案——模板值经 `localized(...)` 取出后 `replacingOccurrences(of:)` 逐占位替换；任务 6 的 `Clipboard image sent to \(names)` 同机制。
  - 通知仅 `notificationsEnabled` 门控（现状口径）。

- [ ] **Step 1: 实现薄壳与四处收敛**（每处收敛保持既有前置校验/空目标提示行为；`Queued` 计数呈现归任务 16）
- [ ] **Step 2: 收敛核对门禁**

Run: `cd macos && swift build` + 六 SelfTests；`grep -n "withTaskGroup\|for group in targets" macos/Sources/AirLane/main.swift`
Expected: 零 error 全绿；五处消费点（sendClipboard/chooseFilesToSend/didPerformDrop/onNewContent/onNewImage）函数体内并行原语清零（grep 命中处均为 sendToSelectedGroups 内部或无关函数，人工核对记录）。
- [ ] **Step 3: 提交**

```bash
git add macos/Sources/AirLane/main.swift
git commit -m "feat(macos): 四路发送收敛统一多目标管道与三态汇总"
```

### Task 16: 传输队列呈现与排队取消分档

设计稿「macOS UI（现有传输面的扩展）」节：菜单传输卡 queued 行 + 设置窗 queued 取消 + 重试入队。

**Files:**
- Modify: `macos/Sources/AirLaneConsoleSupport/StatusMenuRowPlan.swift`（`StatusMenuTransferCard` 带状态）+ `macos/Tests/AirLaneConsoleSupportSelfTests/main.swift`
- Modify: `macos/Sources/AirLane/UI/TransferProgressMenuView.swift`（queued 行渲染）
- Modify: `macos/Sources/AirLane/main.swift`（快照填充传状态；设置窗取消接线分档）+ `macos/Sources/AirLane/UI/AirLaneSettingsView.swift`（queued 项呈现）

**Interfaces:**
- Consumes: `TransferStatus.queued`（既有 case）；任务 12 cancelTransfer 分档；本地化键 `Queued` / `Transfer cancelled while queued` / `Sending to \(n) devices...`（前两者为非插值键直取表值；`Sending to \(n) devices...` 若在本任务呈现层复用（如聚合发起态行），`\(n)` 占位按任务 2 C3 机制替换）。
- Produces:
  - `StatusMenuTransferCard` 增 `isQueued: Bool`（或 status 字段——以最小改动定，回执记录）；queued 行渲染：百分比区显示 `localized("Queued")`、进度条 0（不显示无效进度）；进行中行现状不变；卡尾聚合「还有 N 个传输」现状已支持。
  - 设置窗 `activeTransfers`：queued 项展示排队态 + 取消按钮（**对 queued 项走本地取消分档**——cancelTransfer 内任务 12 已分档，UI 只透传；取消后活动/通知用 `Transfer cancelled while queued` 键）；重试按钮现状（`retryTransfer` 4317 → retry 入队尾，任务 12 已改，UI 不变）。
  - ConsoleSupportSelfTests：queued 行口径用例（isQueued 行渲染数据齐全、卡尾聚合计数含 queued 行）。

- [ ] **Step 1: 写失败测试**（ConsoleSupport queued 用例）→ 红
- [ ] **Step 2: 实现**（行模型 + 视图 + 快照填充 + 设置窗）
- [ ] **Step 3: 跑到通过**（build + 六 SelfTests 全绿）
- [ ] **Step 4: 提交**

```bash
git add macos/Sources/AirLaneConsoleSupport/StatusMenuRowPlan.swift macos/Tests/AirLaneConsoleSupportSelfTests/main.swift macos/Sources/AirLane/UI/TransferProgressMenuView.swift macos/Sources/AirLane/main.swift macos/Sources/AirLane/UI/AirLaneSettingsView.swift
git commit -m "feat(macos): 传输队列呈现与排队取消分档"
```

### Task 17: dropZone 批次聚合进度与多会话互串修复（TDD 纯函数）

设计稿「macOS UI」dropZone 条 + 关注点 8 + 定案 5；修掉 `FileSender.onProgress` 单回调多会话互串缺陷。

**Files:**
- Create: `macos/Sources/AirLaneRuntimeCore/TransferBatchProgress.swift`
- Modify: `macos/Sources/AirLane/main.swift:2891`（废弃 setOnProgress 消费）+ `2149-2181`（handleRuntimeEvent 聚合驱动）+ didPerformDrop 批次句柄（任务 15 透传）
- Test: `macos/Tests/AirLaneRuntimeCoreSelfTests/main.swift`

**Interfaces:**
- Consumes: `SendBatchResult.launchedSessionIDs`（任务 11/15）；`runtimeTransfersByID`（main.swift:45）；`RuntimeEventHub.transferChanged`（事件驱动，按 ID）。
- Produces:
  - `public enum TransferBatchProgress`（已入宪）纯函数：`static func aggregate(records: [TransferRecord]) -> (transferredBytes: Int64, totalBytes: Int64)?`——过滤终态 record；任一非终态 record `totalBytes <= 0` → 返回 nil（**降级信号**）；否则求和（transferredBytes 用 `min` 上限截断语义沿用 TransferDomain 既有计算属性口径）。
  - dropZone 聚合驱动：`handleRuntimeEvent`（transferChanged）中，若事件 transfer.id ∈ 活跃批次 ID 集合 → 重算 `aggregate`（批次 ID ∩ runtimeTransfersByID）→ 更新 dropZone 进度；`aggregate` 返回 nil 或批次活跃会话数为 0 但未终态（事件缺失）→ **降级单焦点行**（定案 5：取该批次最新有进度事件的会话单独呈现 + 排队计数文案 `Sending to \(n) devices...`/`Queued`；单焦点行 UI 落点——**M6 口径**：执行时按 dropZone 现有单进度条组件（`DropZoneWindow` 的 `RoundedProgressView`/`progressBar` 呈现路径）补锚实现，不新造组件）；批次全部终态 → 按三态 showSuccess/showError（部分成功态文案）。
    > 口径定案回写（2026-12-10 批末评审 P2-A5）：聚合驱动以实现口径为准——isDropBatchRunning 期间新到达的 outgoing dropZone 会话即入批；launchedSessionIDs 仅日志对账（覆盖组内 fallback 换候选新 record）。
  - **互串修复**：删除 main.swift:2891 `fileSender.setOnProgress`（didPerformDrop 内单回调消费——多会话后设者覆盖缺陷根除）；**保留 main.swift:3172 `transferServer.setOnProgress`**（接收侧另一链路，Review Focus 5）。
  - `FileSender.onProgress` 声明（76）与内部消费（539/603）：dropZone 消费清零后评估保留必要性——若无其他消费方则移除声明与回调链（薄壳化收尾），回执记录终态。

- [ ] **Step 1: 写失败测试**（`testTransferBatchProgressAggregation()`：多 record 求和 / 终态过滤 / 任一 totalBytes 0 → nil / 空集合 → nil / transferredBytes 截断）
- [ ] **Step 2: 跑到失败** → 编译 FAIL
- [ ] **Step 3: 最小实现 + main.swift 接线**（聚合驱动 + 降级 + 2891 废弃）
- [ ] **Step 4: 跑到通过 + 误伤护栏**

Run: `cd macos && swift build` + 六 SelfTests；`grep -n "setOnProgress" macos/Sources/AirLane/main.swift`
Expected: 零 error 全绿；仅剩 `transferServer.setOnProgress`（3172 区）命中。
- [ ] **Step 5: 提交**

```bash
git add macos/Sources/AirLaneRuntimeCore/TransferBatchProgress.swift macos/Tests/AirLaneRuntimeCoreSelfTests/main.swift macos/Sources/AirLane/main.swift macos/Sources/AirLane/Service/FileSender.swift
git commit -m "feat(macos): 拖放批次聚合进度与多会话互串修复"
```

**阶段四回执清单**：ConsoleSupport 集合口径与 queued 用例全绿；四路收敛 grep 门禁结果；onProgress 误伤护栏 grep 结果；点击行为语义变化（连接验证移交失败隔离）记录；旧属性收口终态记录；锚点漂移记录。

---

## 阶段五：Windows 多选队列与门禁收口

（任务 18–21 为 Windows 域任务卡——协调席生成任务书的事实源底稿；锚点基线 `feature/m2b-windows@0dabb54`，路径以该工作树实测为准。）

### Task 18 (Win): 发送页设备卡多选勾选

设计稿「Windows UI（发送页设备卡多选）」节 + 定案 6。锚点：`SendPage.cs:190-220`（点卡即发）、`SendDevicesCard`、CheckBox 先例 `SendSettingsSection.cs:64-99`（`ClipboardSyncTargetFingerprints` 指纹集合 + ToggleFingerprint）。

**Files（0dabb54 基线）:**
- Create: `SendTargetsSelection`（发送页多选集合会话态——已入宪；ViewModel/状态类）
- Modify: `SendDevicesCard`（设备卡勾选框）+ `SendPage.cs`（「发送到已选 N 台」按钮）
- Modify: resw（zh-CN/en-US 值）
- Test: 多选状态层单测（fake 设备列表）

**改动面 / 产出:**
- 设备卡右上 CheckBox 勾选（形态参照 SendSettingsSection CheckBox 先例）：勾选 = 加入群发集合（**会话内状态、不入设置持久化**——发送页是即时操作面，设计稿明文）；广播按钮保留（全选快捷 + BroadcastConfirmDialog 确认）。
- **事件隔离（定案 6）**：核实步骤先行——看 SendPage.cs 设备卡点击实现形态（独立控件 Click → 天然隔离；自绘统一命中区 → 命中矩形判定，CheckBox 区内只 toggle 不触发即发）。点卡即发保留（单台快捷路径）。
- 设备区底部「发送到已选 N 台」按钮：`SendTargetSelection` 键（选中集合非空且有待发内容时可用）、空态提示 `SendTargetSelectionEmpty`。
- 点卡与勾选并存：勾选状态下点卡体仍即发单台（互不干涉）。

**验收（自动化可锁）:** `dotnet build` 零 error；`SendTargetsSelection` 状态层单测（toggle/集合维护/与点卡即发状态隔离的接口契约）；UI 命中隔离行为归统一验证清单实机项（点勾选区 10 次零即发）。

**命名对照:** `SendTargetsSelection`（已入宪）。**本地化键:** `SendTargetSelection`、`SendTargetSelectionEmpty`。

### Task 19 (Win): OutgoingTransferQueue 队列化发送与多选群发

设计稿「队列模型」「取消」节 + 「发送会话（Windows）」现状锚点。锚点：`LocalSendNode.cs:428-500` SendAsync、`400-419` CancelTransferAsync、`UseSendTransfer.cs`（StartItemsAsync busy 锁 / StartBroadcastAsync 串行 / `286-292` PIN 注释锚点 / `16-39` SendBroadcastSummary）。

**Files（0dabb54 基线）:**
- Create: `OutgoingTransferQueue`（已入宪；K=3 同语义）
- Modify: `UseSendTransfer.cs`（busy 锁解除为队列；多选群发编排；广播并入队列化并行）
- Test: 队列调度与取消分档单测（发送执行器假注入——I2）+ 多选编排单测

**改动面 / 产出:**
- `OutgoingTransferQueue`（**发送执行器注入——I2 定案**：队列以闭包/接口注入发送执行器，测试注入假执行器、生产注入 `LocalSendNode.SendAsync` 包装，与 macOS `OutboundTransferQueue` 同构——`LocalSendNode` 为 sealed 不可 fake 继承，不走 fake node 路线）：同一时刻最多 K=3 个进行中出站会话，超出 queued 等待、终态出队；**取消分档**（与 macOS 同语义）：queued = 本地取消（远端会话不存在不发 cancel）；进行中 = 本地中断 + `TryCancelRemoteAsync`（POST /cancel，既有）。
- **busy 锁解除为队列**：`StartItemsAsync` 不再因单会话阻塞 UI 发起（busy 锁移除/改造为「发起即入队」）；同批内容重复发送由队列排队消化。
- **多选群发**：Task 18 的「发送到已选 N 台」→ N 台经队列并行（每台独立标准会话 prepare-upload → upload → cancel，独立 transferId/进度/终态）；单台失败/被拒/**PIN 不弹**（`OutgoingTransferResult.PinRequired` 按该台失败继续——`UseSendTransfer.cs:286-292` 广播先例锚点，多选入口沿用）。
- **广播改并行**：`StartBroadcastAsync` 逐台串行 for 循环改为经同一队列化编排（并行受 K 约束）——对齐设计稿「群发会话模型（双端共同语义）」与双端一致表「多选·会话=每台独立 SendRequest，并行」；`SendBroadcastSummary` 三态汇总（全成/部分 n/N/全败，既有 `16-39`）复用于多选结果。
- 结果三态汇总通知：部分成功**复用既有 `SendBroadcastPartial` 键**（值与本批原拟新键逐字相同：`{success}/{count} 台设备成功` / `{success}/{count} devices succeeded`）——I1 裁决不新增 `SendPartialComplete` 键，Windows 键清单 11→10。

**验收（自动化可锁）:** `dotnet build` 零 error；**假执行器注入单测**（I2——不 fake `LocalSendNode`，sealed 不可继承）——队列 K 内并行/超限 queued/终态出队；queued 取消=本地终态且假执行器的 cancel 路径**未被调**、进行中取消=cancel 路径被调；多选编排多台并行、单台 PinRequired 失败不阻断、三态汇总正确。

**命名对照:** `OutgoingTransferQueue`（已入宪）。**本地化键:** 无新增（部分成功复用既有 `SendBroadcastPartial`——I1 裁决）。

### Task 20 (Win): 进行中的传输列表区与 overlay 焦点行分工

设计稿「Windows UI」节 + 定案 1。锚点：`SendPage.cs`（发送卡/设备卡区）、`OutgoingOverlayUpdate`（overlay 单会话呈现）。

**Files（0dabb54 基线）:**
- Modify: `SendPage.cs`（「进行中的传输」列表区——定案 1 落点：发送卡与设备卡之间）
- Modify: overlay 逻辑（焦点行语义边界）
- Modify: resw（zh-CN/en-US 值）
- Test: 列表区数据层单测（若 UI 层可测）

**改动面 / 产出:**
- 「进行中的传输」列表区（`TransfersInProgress` 键）：每行 = 设备名 + 进度条 + 取消按钮；queued 行显示排队态（`TransferQueued` 键）；形态对齐 macOS 设置窗 activeTransfers 列表。
- **焦点行分工（定案 1）**：overlay 焦点行 = 最后一次**前台主动操作**（点卡即发/多选发送/广播确认）触发的会话，呈现单会话进度 + 该台取消，终态后消失不滞留；列表区 = **全量**出站会话（含自动同步静默触发、排队、非焦点进行中）；后台新会话不抢占焦点行；两层不重复计数（焦点会话在列表区也有行）。
- queued 取消：列表区取消按钮对 queued 行走本地取消（`TransferCancelQueued` 键——按钮/动作文案）。

**验收（自动化可锁）:** `dotnet build` 零 error；焦点行与列表区的数据分流逻辑单测（前台触发→焦点、后台触发→仅列表、终态→焦点行清空——可测的 ViewModel 层契约）；呈现细节归统一验证清单实机项。

**命名对照:** 无新增。**本地化键:** `TransfersInProgress`、`TransferQueued`、`TransferCancelQueued`。

### Task 21 (Win): 六语言键补齐与测试收口

设计稿本地化键清单（Windows 11 键）+ 验收口径第 2 条。

**Files（0dabb54 基线）:**
- Modify: `windows/src/AirLane.App/Strings/{zh-CN,en-US,fr-FR,es-ES,ja-JP,ko-KR}/App.resw`（10 键 × 6 语言——I1 裁决后键数）

**改动面 / 产出:**
- 10 键六语言全量（I1 裁决后键数 11→10）：`ClipboardImage`（复用既有键——核实已在表则不重复写入）、`NotificationClipboardImageReceived`、`NotificationClipboardImageSent`、`ImageTooLargeToSync`、`SendTargetSelection`、`SendTargetSelectionEmpty`、`TransferQueued`、`TransfersInProgress`、`TransferCancelQueued`、`ClipboardImageWriteFailed`——部分成功文案复用既有 `SendBroadcastPartial`（任务 19），不新增键。zh-CN/en-US 值按设计稿表一字不差；fr-FR/es-ES/ja-JP/ko-KR 随批翻译补齐（语义对齐 zh/en，不自创措辞域）。
- Windows 测试收口：`dotnet build` 零 error；`dotnet test` 不低于基线 + 本批新增测试合计（任务 7/8/9/18/19/20 的单测归口统计，[TestMethod] 合计口径沿用 m2a）。

**验收（自动化可锁）:** 六 resw 键完整性 grep（每键六文件均存在、值非空）；build/test 结果。

**命名对照:** 无。**本地化键:** 全部 10 键（本任务收口；部分成功走既有键复用——I1）。

### Task 22: 双端门禁收口与实机项清单归档（macOS 域收口任务，无代码改动、无 commit）

**Files:** 无（产出核对与清单文本，随回执流转、过程产物不入库；若门禁发现残留需修复，修复按对应任务返工另行 commit）。

- [ ] **Step 1: macOS 全量闸门终跑**

Run: `cd macos && swift build`；六 SelfTests 逐个实跑；`grep -rn "AirSend\|Tonarink" macos/`（例外口径见 Global Constraints）；`grep -rn "67108864\|64 \* 1024 \* 1024" macos/Sources/`
Expected: 零 error、六 SelfTests 全绿、品牌残留零新增、64MB 常量唯一落点（ClipboardPayloadRules）。

- [ ] **Step 2: 汇总双端回执与交叉核对项**

- Windows 域回执汇总（由协调席从 Windows 执行席收集）：`dotnet build`/`dotnet test` 结果、六语言键完整性 grep、`ClipboardTextWatcher` 旧名零残留、64MB 常量值（应为 67108864，与 macOS 同值——**双端同值终核对**）、选型报备落档。
- 遗留点汇总（各阶段回执中的遗留点归口）。

- [ ] **Step 3: 产出统一验证清单追加实机项清单（列全，供协调席随本批 issue 归档）**

1. Mac↔Win / Mac↔Mac / Win↔Win 图片剪贴板互发写回（三向矩阵，设计稿验收口径原项）
2. 双向同开图片同步 5 分钟无回环风暴（设计稿原项；macOS 侧 AutomationSupport 回环 case 本机自测已先行覆盖原语层）
3. 多选群发 N 台实测（含一台关机 = 部分成功态呈现；设计稿原项）
4. 队列压测：多选 5 台 + 大文件，观察排队/取消/重试链路（设计稿原项）
5. 与官方 LocalSend 客户端互通：AirLane 剪贴板图片 → 官方端（预期：当普通文件保存、不写回——如实记录，不算缺陷；设计稿原项，**实施时先查官方 release 版本确认一次官方剪贴板图片负载形态**——设计稿关注点 1 的待核实项，确认结果写入本项勾销记录）
6. 单选 401 弹 PIN 回归（策略参数默认路径零行为变化；Review Focus 4）
7. macOS 手动「发送剪贴板」图片路径（复制图片 → 菜单发送 → 对端收到写回；任务 6）
8. macOS 菜单设备行多选交互（勾选/取消/广播全选/摘要行/VoiceOver 勾选态朗读；任务 14；含点击行不再触发连接验证的语义变化核对）
9. Windows 设备卡勾选与点卡即发的事件隔离（点勾选区 10 次零即发、点卡体正常即发；任务 18 定案 6）
10. Windows「进行中的传输」列表区与 overlay 焦点行分工（前台/后台会话分流、焦点终态消失；任务 20 定案 1）
11. dropZone 多目标拖发聚合进度与降级回退（正常聚合 + 制造事件缺失场景看单焦点行回退；任务 17 定案 5）
12. queued 会话取消（双端：排队中取消立即消失、无远端 cancel 副作用、对端无幽灵会话；任务 16/19）
13. 官方端文本判定集复核（关注点 1：确认官方版本形态后一并复核，结果记录；AirLane 双口径已兼容）

**阶段五回执清单（= 本批完工回执）**：双端全量闸门结果（macOS Step 1 全项 + Windows 汇总全项）；64MB 双端同值核对；实机项 13 条清单交付协调席归档；各阶段遗留点终表。

---

## 验收口径汇总

**本批完成 = 三功能双端全部落地 + 自动化闸门全绿 + 统一验证清单追加实机项清单（上列 13 条）。**

自动化闸门（双端，逐阶段执行、收口终跑）：

1. macOS：`swift build` 零 error + 六 SelfTests 全绿 + 新增自测 case 全绿：
   - 图片负载判定矩阵（`testClipboardImagePayloadRules`，任务 3）
   - 图片写回回环原语 case（`testPasteboardImageWriteRoundTrip`，任务 4，**「仅本机自测」**：环境变量门控、CI/沙箱跳过、协调席本机实跑）
   - 队列调度（`testOutboundTransferQueueScheduling`：K 内并行/超限 queued/出队/取消分档，任务 10）
   - 多选编排（`testMultiTargetSendCoordinatorOutcomes`：并行受约束/失败隔离/三态含部分成功，任务 11）
   - v3 键迁移（`testDeviceSelectionMigration`，任务 13）
   - 批次聚合（`testTransferBatchProgressAggregation`：求和/终态过滤/降级信号，任务 17）
   - ConsoleSupport 集合口径与 queued 行用例（任务 14/16，更新既有状态矩阵用例）
2. Windows：`dotnet build` 零 error + `dotnet test` 不低于基线 + 新增：probe 图片读写契约（fake）、图片判定矩阵、多选编排（发送执行器假注入——I2，不 fake `LocalSendNode`）、队列调度与取消分档（任务 7/8/9/18/19）
3. 残留门禁：品牌/上游痕迹 grep 零新增（词表沿用既有口径，双端各自工作树）；`ClipboardTextWatcher` 旧名零残留（改名）；五处并行原语清零（任务 15）；onProgress 误伤护栏（任务 17）；64MB 双端同值核对（67108864）
4. 队列调度器与多选编排位于 AirLaneRuntimeCore（library target）——SelfTest 直接注入 fake 断言调度与汇总行为，不依赖 FileSender 网络栈（设计稿 I5，任务 10/11 落实）

实机项：本批不设实机门；13 条实机项随本批 issue 归档、统一验证时逐项勾销（任务 22 Step 3 全清单）。

---

## 执行方式（既定）

- macOS 域（任务 1–6、10–17、22）：本会话派代理逐任务推进（subagent-driven-development 或 executing-plans，由派发方选定）；每任务独立提交、独立验证；全程 `feature/m2b-macos` 主工作树。
- Windows 域（任务 7–9、18–21）：协调席以本计划任务卡为事实源底稿生成 Gitee issue 任务书，交 Windows 执行席在 `feature/m2b-windows` 推进；**7–9 与 18–21 同批生成交底**（I3——语义依据是定稿设计稿，不必等阶段四产物；实际派发时序仍由协调席控制）。
- 阶段回执制：五阶段每阶段末回执（门禁命令结果 + 验收物 + 遗留点）经协调席确认后进下一段；自动化闸门逐阶段执行。**跨域并行（I3）**：macOS 域任务 3–6 回执后即可并行推进任务 10–13（与功能一 Windows 侧并行）；阶段二总回执以双端结果为验收记录。
- 实机验证：全部归统一验证清单（13 条），协调席随本批 issue 归档；本批零打包零真机操作（禁 build.sh 纪律不变）；「仅本机自测」回环 case 由协调席本机执行并回执结果。
- 卡壳/契约疑点（设计稿与本计划出入、锚点语义漂移、实现与命名清单冲突）一律停下上报协调席，不擅自改契约。

---

## 给协调席的关注点（计划评审回执固化，7 条）

1. **官方剪贴板图片负载形态待核实**（设计稿关注点 1）：任务 3 与任务 9 均含前置核实步骤——若发现官方既定形态且不在判定集，上报协调席裁定（不自主扩判定集）；官方文本形态版本差异（数字名 vs UUID 名）维持双口径兼容，除非核实推翻（联动复核文本判定集）。核实结论写入对应任务回执，双端在阶段二回执对齐。
2. **设备行点击语义变化**：多选 toggle 取代既有「点击=选为发送目标+连接验证（转圈）」，connecting 呈现保留在行状态模型但点击不再触发，可达性确认移交发送时失败隔离兜底——**完工回执向 BOSS 显式报告此语义变化**（实机核对项 8 一并核对）。
3. **选型报备落点（M4 定案）**：CF_DIBV5/WIC 选型报备写入设计稿「决策记录」章新增行，不进 NAMING.md（命名宪章不承载选型）；由任务 7 在 Windows 工作树提交回写，双分支合流时合并。
4. **K=3 权衡**（设计稿关注点 4）：`outboundSessionLimit`/`OutgoingTransferQueue` 并发上限 3 对齐 macOS 单会话 3 并发 upload 既有常量；多目标+多文件场景的吞吐/公平可在实测后调整常量（不做配置面）——调常量属后续批微调，须同步 SelfTest 断言。
5. **设备组粒度已定**（设计稿关注点 5）：勾选粒度=设备组（fingerprint 合并组），组内多地址候选 fallback 保留逐候选独立 record，无更细粒度需求——本计划全部按组粒度实现。
6. **overlay 分工已裁**（设计稿关注点 6 的方案已由本计划定案）：焦点行 vs 列表区分工边界见定案 1（任务 20 落实），不再留待实施时方案评审。
7. **菜单批用例集合化不破坏护栏**：`StatusMenuSnapshot.selectedGroupKey` → `selectedGroupKeys` 只改 selectedGroupKey 相关断言为集合形态，菜单批其余断言（行序/去重/命中/计数/胶囊）原样不动——属口径升级而非回归破坏；任务 14 的用例改造 diff 在阶段四回执单独列出供协调席核对。
