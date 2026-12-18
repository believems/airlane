# M3-0.3b macOS 域打磨批设计（挂账小修归拢）

> 基线：`feature/m2b-macos@17568ed`（macOS 主工作树）。范围来自 backlog
> IL1SBJ 定档项（macOS 小修合集 + 菜单批遗留 + 菜单批返工评审 P2 移交
> 两件）。协调席增补（2026-12-10）：第 10 项排队取消文案判据（0.3a
> 批末评审 P2-A2）与稿末「评审观察项挂账」附录（P2-A1/A3/A4/A6/A7/
> B1，只记录不实施）；P2-A5 由协调席另派回写笔处理 0.3a 文档，不在
> 本稿。全部现状锚点为基线 commit 实读（禁旧稿转述）；读不到的项
> 如实标「现状待核实」。
>
> 修订回写（2026-12-10，评审「修后可以」+BOSS 四裁决拍板）：
> BOSS 四裁决入决策记录——①项五形态=子菜单+首项行主体、②项 7a 升级
> 正式实施（Finder 揭示）、③项三保留 `auto_update_enabled` 键、④web
> share auto-accept 完成无系统通知=有意静默
> （④已于 2026-12-12 翻案为方案B，见决策记录 #11）；评审 P1×5——项六附带
> 发现改写（fullAccess 档照发完成通知，真静默在 web share auto-accept
> 短路）、项 7b 以横幅 SVG 实证锚点定案为 contingent 目视项、项五主案
> 按裁决①重写（行模型下沉 ConsoleSupport）、项一验收 grep 拆分、
> 项五自测口径改语义断言；评审 P2×7——六处行号修正、项二死码清单补
> isRequesting 消费点、项三/四删除面点名 manualCheckUpdate、项十边角
> 语义显式声明、项 8a 装机实测终裁提醒、chevron 依赖系统 submenu
> 箭头、引用文件名补日期前缀。

## 意图

0.3b macOS 域打磨批：把 M3 期间挂账的呈现级小修归拢成一批清掉。**打磨
的定义**——不改协议、不扩功能面、不动传输语义：修呈现口径不一、清
死码与无效 UI、补键盘可达、消编译警告、固化已达标的判定口径。与
0.3a（功能补齐）相对，本批全部为「对齐既有定稿形态」的收尾动作。

**边界**：

- 协议面零扩展（LocalSend v2.2 标准内）；传输语义零改动
- 项实质是功能变更而非打磨的，如实标「升级待裁决」留协调席，不擅自扩
- Windows AutoSave 清理（IL1SBJ Windows 域）不在本稿——独立任务书
  自包含
- 验证模式沿用 0.3a 定档：自动化闸门为主，实机项随本批 issue 归档、
  统一验证时逐项勾销

## 决策记录（拟定经评审「修后可以」+BOSS 四裁决回填，2026-12-10）

| # | 决策 | 结论 |
|---|---|---|
| 1 | 设置页设备行徽标口径 | 布尔口径统一：设备行徽标改用 `isOnline`（Live/Offline），删时间口径 `settingsLastSeenLabel`；与图标淡化、信任行徽标同阈值同键 |
| 2 | DropZone 九处本地化 | 通道已闭环（`setStatusText` 内部统一本地化，十处调用全命中）；唯一残留是 `RequestOverlayView` 硬编码中文标题，且整条请求浮层链为零调用死码——**删死码链** |
| 3 | 设置窗更新区收窄 | 恒 Disabled 构建不假装可配：删「Auto-check」开关与「Check for Updates」按钮两行，保留 Launch at login；分组名改「Startup」；**存储键 `auto_update_enabled` 保留不清（BOSS 裁决③：清键属行为变更级不做）** |
| 4 | UpdateService 瘦身 | 删零外部引用成员（三计算属性 `isUpdateReady`/`isAvailable`/`unavailableReason` + 死回调链 `onStatusChange` + `installUpdate` + 随项 3 联动的 `checkUpdate`/`showUnavailableAlert`，唯一外部引用点 `manualCheckUpdate` 随项 3 删）；保留全部活面 |
| 5 | 纯键盘星标与关闭 | **BOSS 裁决①：子菜单+首项行主体**——设备行挂子菜单，首项=切换选择，收藏/取消收藏、忘记设备随列；两级回车全原生（行回车=展开子菜单、子菜单首项回车=切换选择并关菜单）；鼠标点行主体仍勾选不变；行模型下沉 AirLaneConsoleSupport |
| 6 | 多文件剪贴板通知 | 现状已达标（通知判据自引入即带会话级单文件约束）——本项零行为改动，把判定抽入 RuntimeCore 纯函数加自测防回归 |
| 7 | 横幅回调 | 通知横幅点击正文：完成类通知**补 Finder 揭示（BOSS 裁决②：升级正式实施项，交互补全级；复用 revealInFinder）**，剪贴板/失败通知维持无动作；横幅飞机尺寸 0.165→0.175＝**contingent 目视项（已定案）**——是否回调由 BOSS 统一验证目视横幅后定，归统一验证清单，本批不实施 |
| 8 | 菜单批遗留三件 | E 节码位：官方文档核实 6/7（回写留实施批，**以 Windows 席位装机实测为最终依据**）；鸡-蛋：维持观察（实机验收定夺）；渲染键 init：注释明确（自测已钉语义） |
| 9 | settle 警告清理 | `@discardableResult` 标注（对齐 `installIfReady` 先例），返回值保留 |
| 10 | 排队取消文案判据 | `FileSender.cancelTransfer` 返回 `OutboundCancelOutcome`（复用既有枚举），main.swift 文案判据改用返回值；判据函数入 RuntimeCore 加自测 |
| 11 | web share auto-accept 完成通知 | **BOSS 裁决④（2026-12-12 翻案，方案B）：发 Web 专属系统通知**——web share auto-accept 短路完成的会话发 Web 专属通知（标题「已从网页接收」/EN "Received from Web browser"，正文数量+大小，Show in Finder 复用完成通知机制；剪贴板形态会话镜像协议分支剪贴板通知，见项六），文案区隔对象=Web 来源 vs 设备来源（**BOSS 2026-12-12 定夺：统一文案为有意设计**——确认管线浏览器上传 alias 恒 "Web browser"、"Received from \(sender)" 插值命中精确键，两路同标题；实体设备恰名 "Web browser" 的理论误伤接受）；notificationsEnabled 总开关与协议/浏览器确认准入路径的通知行为不变（见项六附带发现） |
| 12 | 双端通知分类对齐·分歧② | **BOSS 裁决（2026-12-13 拍板）：多文件混带 clipboard.txt 逐文件写回以 Mac 既有语义为基准**——Windows 侧修齐以对齐（Windows 批在途）；Mac 侧零改动 |
| 13 | 双端通知分类对齐·分歧③ | **BOSS 裁决（2026-12-13 拍板）：ask 档非剪贴板 Web 完成统一 WebShare 分类门控与 Web 模板**——ask 档确认管线浏览器上传完成改走 webShare 门控与 Web 专属正文（与 auto 短路路及 Windows 端两路对齐；非 Web 仍 transferResult 门控，剪贴板形态 clipboardSync 分支不动；分流与模板正文单源 `WebShareCompletionNotice`，Web 来源标记＝合成对端 alias 恒 `WebShareServer.webPeerAlias`；e112a49 落地，门控接线由评审背书+统一验证活体项覆盖） |
| 14 | 混带/全判据剪贴板文本会话写回补通知·方向 B | **BOSS 裁决（2026-12-13 拍板）：Mac 补通知（方向 B）**——多文件会话剪贴板文本判据命中的逐文件写回（#12 写回语义基准保留，写回静默不变）在会话完成时发 clipboardSync 专用单发（postClipboardTextReceived 通道、正文=末次命中文本预览、无 Finder 动作，与单文件形态同口径）；会话完成通用通知计数从 request.fileCount 改落盘项数（完成载荷带出 savedFileCount，含分歧③ WebShare 模板 count 字段）；零落盘项（全判据会话）抑制通用完成面不发「N 项」误导通知（剪贴板专用单发承载）。形态分派单源 `IncomingCompletionNoticeDecision` 纯函数＋回归测试，协议 ask/Allow 两路与 Web auto 短路路同汇消费（全矩阵见 IL2G97 节点 #52810187）；追裁（BOSS 2026-12-13 回执定夺，方向 B 呈现一致性推论）：console 去向口径与通用面 size 槽同族落盘口径——有剪贴板写回记「Written to clipboard」（复用既有字面量）、纯普通记「Saved to Downloads」，判据同 decision 单源；通用面 size＝落盘项字节和（`savedTotalBytes`，与 savedFileCount 同源集合），count/size 对称，混带不再含已删剪贴板项字节 |
| 15 | 单文件剪贴板图片形态终裁 | **BOSS 裁决（2026-12-13 拍板）：Win 改齐 Mac**——单文件剪贴板图片形态双端分歧（Mac=写回+删暂存+零落盘零入账，`HTTPTransferServer.swift:1652-1665`；Win 设备侧=写回+文件保留+历史入账），设备侧 Win 改齐 Mac 会话级短路形态（写回+删源+不入史+零落盘计数，专用单发维持）；Mac 零改动已终态；依据＝终态矩阵②字面（写回 PNG+不落盘）+双端对齐；Win 设备侧两入口改齐批另派（跨端对照评审佐证） |
| 16 | Web auto 单文件剪贴板单发通知分类终裁 | **BOSS 裁决（2026-12-14 拍板）：Win 改齐 ClipboardSync**——Web auto 单文件剪贴板单发（文本/图片）分类归 ClipboardSync；依据＝终态矩阵①字面（clipboardSync 单发恰一条）收口+Mac 基线（finalize 短路无来源判别）+范畴归位（剪贴板写回通知≠Web 文件完成通知，WebShare 分类语义域限 Web 文件完成面）；裁决动机＝用户可见后果（「剪贴板同步」开关跨端同效）；Win 三处门控（单文件文本负载事件/preview 补读/单文件图片）微批另派；Mac 零改动 |
| 17 | Win prepare 短路官方对齐终裁 | **BOSS 裁决（2026-12-14 拍板）：官方对齐终裁「精准拆 text/*」**——Win prepare 短路精准拆 text/* 右支（非剪贴板文本带 preview 恢复上传落盘）；依据＝官方三源查证（preview＝接收方确认弹窗展示摘要（官方 createMessagePreview：文本≤16KB 全文、>16KB/null；官方注释「预览限制不影响传输内容」）；内容必经 upload；204 仅「接受集合为空」）；剪贴板三元组短路保留（AirLane 内部优化零兼容面——该文件名形态仅 AirLane 发送方构造）；Mac 零改动（admitUpload 无 prepare 短路即官方兼容形态）；Win 微批另派 |
| 附录 | 0.3a 评审 P2 观察项 | 只记录不实施（六条逐条锚点+理由+触发条件），随稿归档 |

## 现状锚点总表（基线 17568ed 实读）

| 项 | 锚点（file:line） | 现状定性 |
|---|---|---|
| 1 设置页徽标 | `AirLaneSettingsView.swift:2358`（设备行徽标）、`:2486`（信任行徽标）、`main.swift:526-536`（statusLabel 生成）、`:561`/`:580`（isOnline 数据源）、`:235`（deviceOnlineTimeout=75）、`StatusMenuController.swift:67-69` | 本地化通道闭环（SettingsBadge 内走 AirLaneText）；缺陷＝口径不一：设备行时间口径（6/60s 阈值）vs 信任行布尔口径（75s）；离线时图标已灰而徽标仍显示「N 分钟前」 |
| 2 DropZone 九处 | `DropZoneWindow.swift:778-779`（通道）、`main.swift:1260/1262/1265/2314/2320/2706/3033/3128/3188/3499`（十处调用）、`DropZoneWindow.swift:691`（「接收文件」硬编码中文）、`:849-862`（askUser/prepareForReceive 转发零调用） | 九处挂账已被 2fc1b1e 批闭环；残留＝RequestOverlayView 标题硬编码中文，且整条请求浮层链为死码（接收确认已走系统通知+NSAlert 双通道） |
| 3 更新区收窄 | `AirLaneSettingsView.swift:1208-1242`（三行）、`UpdateService.swift:83-86`（makeUpdaterController 恒 Disabled、savedAutoUpdate 参数丢弃） | updater 恒 Disabled：自动检查开关无实效、检查按钮必弹「无法更新」 |
| 4 UpdateService 瘦身 | `UpdateService.swift:10/16-18/20-22/24-26/50-61/63-70/72-79` | 三计算属性+死回调链+两方法零外部引用（`checkUpdate` 随项 3 转零引用） |
| 5 纯键盘星标 | `DeviceMenuItemView.swift:358-397`（鼠标三路）、`:447-465`（VoiceOver 三操作）、`StatusMenuController.swift:175-179`（设备行无 action）、`ActionMenuItemView.swift:4-6/171-175`（action 行键盘原生+mouseUp 转发先例） | 纯键盘路径不存在（回车在无 action item 上无响应）；菜单稿 12 节已定档记遗留——本批勾销 |
| 6 多文件剪贴板通知 | `main.swift:2604-2611`（isIncomingClipboardTextRequest，fileCount==1）、`:2627-2654`（完成通知消费）、`HTTPTransferServer.swift:1582-1595`（图片会话级短路）、`:1608`（文本逐文件短路）、`:3466-3472`（rememberIncomingRequest 与档位无关）、`:2506-2507`（fullAccess 准入恒真）、`HTTPTransferServer.swift:1080-1082`（web share auto-accept 短路）、`WebShareServer.swift:363`（autoAccepted 源） | 通知判据自 ae8acc7 引入即带会话级单文件约束——backlog 目标行为已成立；fullAccess 档照发完成通知；web share auto-accept 短路完成发 Web 专属通知（BOSS 裁决④ 2026-12-12 翻案，方案B，决策记录 #11） |
| 7 横幅回调 | `NotificationService.swift:217-234`（点击分派）、`:225-230`（仅 incoming 类别处理正文点击）、`design-assets/airlane-wide-banner.svg:34`（scale(0.165)） | 完成类通知点击正文无响应（default: break）；横幅飞机 0.165＝SVG 资产外置缩放（4c8a92b 定稿补偿），非 Swift 代码参数——contingent 目视项 |
| 8a E 节码位 | `2026-12-09-ui-alignment-design.md:111-117`（末七行 Windows 列语义名、码位空）、`b25e145`（回写提交） | 官方文档核实：六语义有码位，HourGlass 官方集合无此 glyph 名 |
| 8b 鸡-蛋观察项 | `main.swift:1903-1911`（挂载）、`:2054`（挂载触发点，beginDropZonePreview 内）、`:2010`（卸载，clearTransientDragState） | 拖放目标挂载由拖放会话监测触发，极快拖放存在漏接窗口——返工评审 P2-1 原口径维持（实机验收定夺） |
| 8c 渲染键 init | `main.swift:5342-5346`（init 静默丢参）、`:5757-5766`（自测已钉等价语义） | P2-2：badgeText==nil 时 appearanceName 被丢弃；自测已覆盖该语义 |
| 9 settle 警告 | `main.swift:2559`、`NotificationService.swift:41-52` | 实证：`result of call to 'settle(modalAccepted:)' is unused`（触碰重编即现）；决策经 continuation 流转，返回值在调用点冗余 |
| 10 排队取消文案判据 | `main.swift:4674-4702`（cancelTransfer，wasQueued 快照判据 `:4680`）、`FileSender.swift:252-262`（outcome 内部消费不外抛）、`OutboundTransferQueue.swift:19-23`（OutboundCancelOutcome） | 取消发起时快照判文案，与队列出队启动存在窄竞态：实际走远端 cancel 却呈现「已取消排队中的传输」 |

## 项一：设置页设备行徽标口径统一

**现状**（实读）：

- 设备行徽标 `SettingsBadge(title: device.statusLabel)`（`AirLaneSettingsView.swift:2358`）：statusLabel 由 `settingsLastSeenLabel`（`main.swift:526-536`）生成——「Live」（<6s）/「Ns ago」（<60s）/「Nm ago」，时间口径、阈值 6/60s。
- 信任行徽标 `SettingsBadge(title: peer.isOnline ? "Online" : "Offline")`（`AirLaneSettingsView.swift:2486`）：布尔口径，`isDeviceOnline`＝lastSeen ≤ 75s（`StatusMenuController.swift:67-69`，常量 `deviceOnlineTimeout=75`，`main.swift:235`）。
- 本地化已闭环：SettingsBadge 内部走 `AirLaneText`（`AirLaneSettingsView.swift:3715`）→ `localized`；「Online/Offline/Live」为既有键（表 375/376/377），「s ago/m ago」为既有模式（`AirLaneLocalization.swift:170-172/77-79`）。IL1SBJ 挂账的「本地化」缺口已被设置面文案批（a7b1644）与 2fc1b1e 覆盖。
- **缺陷＝口径不一**：同一设备（同时出现在设备页与信任页）在 60–75s 窗口呈现「1 分钟前」（设备行）+「在线」（信任行）；>75s 时图标已灰（`AirLaneSettingsView.swift:2320`，tint 由 isOnline 驱动）而徽标仍显示「3 分钟前」——徽标与图标淡化判定不同源。

**改动决策**：

- 设备行徽标改用布尔口径：`SettingsBadge(title: device.isOnline ? "Live" : "Offline")`——`AirLaneSettingsDeviceSummary.isOnline` 字段已存在（`main.swift:561` 赋值），数据面零改动。
- 删 `settingsLastSeenLabel`（`main.swift:526-536`，唯一消费点 `:557`）及 `AirLaneSettingsDeviceSummary.statusLabel` 字段（`AirLaneSettingsWindowController.swift:25`）；设备行摘要构造（`main.swift:545-566`）同步收窄。
- 时间细节不进徽标（徽标是状态位；设备行已有副题与元信息 chips 承载细节）。`AirLaneRelativeTimeFormatter` 的时间呈现（控制台活动等其他消费点）不动。
- 两页同阈值（75s）同键（Live/Offline），与图标淡化判定同源。

**验收**：

- 自动化：`swift build` 零警告零 error；六 SelfTests 全绿；grep 拆两条——`grep -rn 'settingsLastSeenLabel' macos/Sources/AirLane` 零命中；`grep -n 'statusLabel' macos/Sources/AirLane/UI/AirLaneSettingsWindowController.swift` 零命中（设置摘要字段口径）。`DropZoneWindow.statusLabel`（`UI/DropZoneWindow.swift:148`，DropZone 状态文字通道）为同名异义成员，**保留不动**。
- 实机项（归档，统一验证勾销）：同一设备两页对照（在线/Live 一致、离线/Offline 一致、图标淡化与徽标同拍）；中文态徽标呈现「在线/离线」。

**命名/键**：零新命名；零新键（复用 `Live`/`Offline` 既有键）。

## 项二：DropZone 状态文字本地化（setStatusText 九处）

**现状**（实读，backlog 挂账的九处已闭环）：

- 通道：`setStatusText(_:)` 内部统一走 `AirLaneLocalization.localized`（`DropZoneWindow.swift:778-779`，2fc1b1e 引入）。
- 调用点（main.swift 十处；挂账时九处，0.3a 新增多目标路径两处形态后为十）：`:1260` "Broadcast to All"（表 338）、`:1262` "Send to X"（模式 48-50）、`:1265` "Target Offline (Select another)"（表 339）、`:2314` "Sending to \(n) devices..."（表 562+C3 占位替换）、`:2320` "Queued"（表 561）、`:2706` "Receiving from X..."（模式 54-57）、`:3033` "Requesting..."（表 340）、`:3128` 单目标 "Sending to X..."（模式 54-57）/多目标已本地化串再入通道无害、`:3188` "Sent!"（表 341）、`:3499` "Saved!"（表 342）——**全部命中，零缺键**。
- 内部文案：`:320` "Preparing..."（表 413）、`:446` "Sent!"、`showError`（`:488`，消息经 `:500` 赋值走 localized）——两处调用（`main.swift` didPerformDrop 的 "Drop files only" 表 279 / "Device Offline" 表 280）均命中。
- **唯一残留**：`RequestOverlayView` 标题 `NSTextField(labelWithString: "接收文件")`（`DropZoneWindow.swift:691`）硬编码中文（英文态漏译）。
- **该残留位于死码链上**：整条请求浮层链零外部调用——`DropZoneContentView.startRequest`（`:245`）/`awaitRequestAction`（`:259`）/`showRequest`（`:275`）/`completeRequest`（`:280`）/`prepareForReceive`（`:299`）、`DropZoneWindow.askUser`（`:849-859`，唯一活入口候选）与 `prepareForReceive`（`:860-862`）转发层在 main.swift 全零调用；接收确认已走系统通知+NSAlert 双通道（`main.swift:2537` 起 requestIncomingTransferDecision，与 DropZone 无关）。

**改动决策**：

- **删除死码链**：`RequestOverlayView` 类（`DropZoneWindow.swift:687-765` 区）、DropZoneContentView 的 startRequest/awaitRequestAction/showRequest/completeRequest/prepareForReceive 与 `requestView`（`:149`）/`requestContinuation`（`:160`）/`isRequesting` 状态位及其全部消费点（`:169/:216`，`DropZoneWindow.swift:795-796` 转发属性、`:825` show/hide 护栏、`:1191-1192` hide 防御日志、`:358-359` continuation 安全释放段）、DropZoneWindow 转发层（`askUser`/`prepareForReceive`）、setupUI 的 Request Overlay 段（`:921-927`）。死码无行为可保——删除为代码卫生（对齐最终形态纪律），接收确认路径零触碰。
- 状态文字通道（十处调用）零改动——本项对九处挂账的处置即「核实闭环+清残留」。

**验收**：

- 自动化：`swift build`+SelfTests 全绿；`grep -rn 'RequestOverlayView\|startRequest\|awaitRequestAction\|showRequest\|askUser\|\bisRequesting\b' macos/Sources` 零命中（2026-12-10 协调席：isRequestingInBackground 为活成员保留，无词边界口径误命中）。
- 实机项（归档）：接收确认弹窗与通知行为与基线一致（双通道不受影响）。

**命名/键**：零新命名零新键。

## 项三：设置窗更新区收窄

**现状**（实读）：

- 「Startup & Updates」页（`AirLaneSettingsView.swift:1208-1242`）三行：Launch at login（`:1209-1220`，键 356/357）、Auto-check for updates（`:1222-1233`，键 358/359）、Check for Updates 按钮（`:1235-1242`，键 360）。
- updater 恒为 Disabled：`makeUpdaterController` 无条件返回 `DisabledUpdaterController`（`UpdateService.swift:83-86`），`savedAutoUpdate` 参数被丢弃（`:84`，`_ = savedAutoUpdate`）——开关与按钮在当前构建恒无实效（按钮必弹「Updates Unavailable」，`UpdateService.swift:55-57/72-79`）。
- 配置面：`isAutoUpdateEnabled`（`main.swift:156-163`，UserDefaults 键 `auto_update_enabled`）、快照字段（`:810`）、设置动作（`:5084-5086`）、启动接线（`:2752`）。

**改动决策**：

- 设置窗删两行：Auto-check 开关与 Check for Updates 按钮；Launch at login 保留。分组名「Startup & Updates」→「Startup」（新键，替换消费点 `AirLaneSettingsView.swift:492`）。
- 快照字段 `autoUpdateEnabled` 与设置动作 `setAutoUpdateEnabled`/`checkForUpdates`（快照结构 `AirLaneSettingsWindowController.swift:122+`/Actions 与 main.swift 接线 `:929-930` 闭包）连带删；`manualCheckUpdate`（`main.swift:5303-5305`，`:5304` 为 `UpdateService.checkUpdate` 唯一外部引用）随之删除。
- **存储键保留（BOSS 裁决③）**：`isAutoUpdateEnabled` 属性、UserDefaults 键 `auto_update_enabled`、启动接线（`:2752`，`configureAutoUpdate` 保留）不动——清键属行为变更级不做；存量用户偏好不清、为未来启用更新保留最小管道。Windows 侧 AutoSave 字段清理与迁移是 Windows 域独立任务书的事；macOS 侧本批只收 UI，不动存储。
- About 页 Version 行（`AirLaneSettingsView.swift:1304`）保留。

**验收**：

- 自动化：构建+SelfTests；`grep -rn 'Auto-check for updates\|Check for Updates\|autoUpdateEnabled\|setAutoUpdateEnabled\|manualCheckUpdate' macos/Sources/AirLane` 设置面零残留（isAutoUpdateEnabled 私有属性与存储键保留除外）。
- 实机项（归档）：更新页呈现单行+分组名「启动」；中英两态。

**命名/键**：零新命名；新键 1（"Startup"→「启动」）。

## 项四：UpdateService 瘦身

**现状**（实读，零外部引用逐成员 grep 实证）：

- 三计算属性（backlog「三成员」口径）：`isUpdateReady`（`UpdateService.swift:16-18`）、`isAvailable`（`:20-22`）、`unavailableReason`（`:24-26`）——外部零引用（内部 55/65/75 用的是 `updater.` 直连，不经 wrapper）。
- 死回调链：`onStatusChange`（`:10`）零设置者；init 内 onChange 接线（`:30-32`）永不被触发（`DisabledUpdaterController.updateStatus` 恒 false 不变）。
- `installUpdate()`（`:63-70`）零外部引用；`checkUpdate(explicit:)`（`:50-61`）的唯一外部引用＝`manualCheckUpdate`（`main.swift:5304`，函数体 `:5303-5305`），随项 3 删设置动作后转零引用；`showUnavailableAlert`（`:72-79`）只被两者调用，随删。

**改动决策**：

- 删：三计算属性、`onStatusChange`+init 接线、`installUpdate`、`checkUpdate`、`showUnavailableAlert`、`makeUpdaterController` 的 `savedAutoUpdate` 死参数（签名收窄为无参）。
- 保留（活面，全部有外部引用）：`shared`、`updater`、`currentVersion`（`main.swift:823`）、`savedAutoUpdatePreference`（`main.swift:157`）、`autoUpdateDefaultsKey`（`main.swift:159`）、`configureAutoUpdate`（`main.swift:160/:2752`）、`init`。
- **保行为不变契约**：删除面全为零引用死码或随 UI 收窄联动转死的成员；对外活面（currentVersion/配置读写/启动接线）签名与行为零变化。项 3 与项 4 同批实施（checkUpdate 的死活依赖项 3 先行）。

**验收**：

- 自动化：构建+SelfTests；`grep -n 'isUpdateReady\|isAvailable\|unavailableReason\|onStatusChange\|installUpdate\|checkUpdate' macos/Sources/AirLane/Service/UpdateService.swift` 零命中（AirLaneUpdater 库 target 的 `UpdateStatus`/协议成员不动）。

**命名/键**：零新命名零新键。

## 项五：菜单纯键盘触发星标与关闭

**现状**（实读）：

- 设备行/广播行菜单项 title 置空、**无 action**、representedObject 挂 actionKey（`StatusMenuController.swift:175-179` 注释锚点）——键盘方向键可高亮（`DeviceMenuItemView.isRowHighlighted` 读 `enclosingMenuItem?.isHighlighted`，`DeviceMenuItemView.swift:220-222`，高亮行关闭按钮可见），但**回车无响应**（无 action 的 item 键盘确认不派发任何事件）；星标/关闭的触发仅鼠标（`mouseUp` 三路命中，`:358-397`）与 VoiceOver（customActions 三操作，`:447-465`）。
- 菜单稿 12 节定档「纯键盘本批不做，记入遗留台账」；IL1SBJ 本项即该遗留的勾销。
- 机制先例（勘误章实证）：视图项的**键盘等价/回车走 NSMenu 原生 action 路径**、鼠标点击不自动派发 action（`ActionMenuItemView.swift:4-6` 注释+`:171-175` mouseUp 转发先例；`c4f8dcc`）。

**改动决策**（BOSS 裁决①：子菜单+首项行主体）：

- **设备行挂 NSMenuItem 标准子菜单**，项序：首项=切换选择（切换该组勾选）、收藏/取消收藏、忘记设备（canForget 条件下）——子菜单行走带图标行形态（复用 `ActionMenuItemView`），文案复用既有键（Favorite/Unfavorite/Forget device，切换选择动作名用行标题先例口径）。
- **两级回车全原生**：设备行回车=展开子菜单（NSMenu 原生 submenu 键盘行为）；子菜单项回车=触发该项 action 并关菜单（与动作行先例 `ActionMenuItemView` 同构）。「切换选择」走 action 关菜单；**鼠标路径不变**——点设备行主体仍为原位勾选、菜单保持打开（视图 mouseUp 三路派发零改动，与子菜单 action 互不串扰）。
- **VoiceOver**：设备行挂 submenu 后，VoiceOver 默认激活走 action（关菜单路径）——customActions 三操作不回归列**实机项（归统一验证）**；行朗读与三操作实现零改动。
- **行模型下沉 AirLaneConsoleSupport**（P1-5）：`DeviceRowSubmenuAction` 枚举+行模型构建函数（输入 isFavorite/canForget，输出子菜单项序列的语义 kind）落 ConsoleSupport；app 渲染层（StatusMenuController）按 kind 查本地化表与图标产出行。**自测断言语义 kind**（收藏态翻转项序、canForget 缺省时项集合、首项恒为切换选择），文案不进自测（由 app 渲染层查表）。
- **chevron 依赖 NSMenu 系统 submenu 右箭头，不自绘 chevron 槽位**（P2-6：副题尾部不挤占，行宽 296 布局零改动）；若实机发现视图项的系统箭头不绘，回退自绘 chevron——列实机观察项归统一验证。

**验收**：

- 自动化：构建+SelfTests；新增 ConsoleSupport 自测 case——`DeviceRowSubmenuAction` 行模型构建（首项恒切换选择、isFavorite 翻转项序断言 kind、canForget 缺省时项集合）。
- 实机项（归档，统一验证勾销）：键盘路径逐项——方向键高亮设备行、回车展开子菜单、子菜单首项回车=切换选择并关菜单、收藏/忘记子菜单项回车触发（原位翻转/移除行）；鼠标路径不回归（点行主体勾选菜单保持打开、星标原位翻转、关闭高亮行出现）；VoiceOver 默认激活与 customActions 三操作；chevron 系统右箭头在视图项上实际绘制（不绘则按回退方案升级）。

**命名/键**：1 名（`DeviceRowSubmenuAction`，ConsoleSupport 枚举+行模型构建函数）；键零新增（复用 Favorite/Unfavorite/Forget device）。

## 项六：多文件会话夹带剪贴板负载的通知口径

**现状**（实读）：

- 通知判据 `isIncomingClipboardTextRequest`（`main.swift:2604-2611`）自引入（ae8acc7 剪贴板通知批）即带 **fileCount == 1 会话级约束**：多文件会话夹带 clipboard.txt 时不走剪贴板专用通知，落回文件完成通知（`:2655-2672`，Show in Finder 形态）。
- 控制台活动 detail 同口径（`main.swift:3490-3495`：isClipboardText 判据同函数）。
- 图片侧：接收短路是会话级单文件（`HTTPTransferServer.swift:1582-1595`），通知以 `recentIncomingClipboardImage` 槽位为信号（`main.swift:2644`）——多文件会话不短路不写槽位，不误发。
- 文本**写回**仍是逐文件短路（`HTTPTransferServer.swift:1608-1620`，多文件会话中的 clipboard.txt 也写回剪贴板）——既有取舍，0.3a 已定档「不动文本侧」，本批维持。
- **结论：backlog 目标行为（多文件夹带→不发剪贴板通知）现状已成立，本项零行为改动。**

**改动决策**：

- 把文本请求形态判定（fileCount==1 + clipboard.txt/10–13 位数字名 .txt）从 main.swift 私有方法抽入 `ClipboardPayloadRules`（`AirLaneRuntimeCore`，与既有 `isClipboardImagePayload` 对称的纯函数），main.swift 消费改为调它——**判定口径固化+可测**，行为零变化。
- 附带发现（P1-1 勘正，随裁决④定案）：**fullAccess 档照发完成通知**——`rememberIncomingRequest` 在 `setOnTransferRequest` 闭包的 accepted 分支调用（`main.swift:3466-3472`），与接收档位无关（fullAccess 准入恒真，`incomingRequestAdmission` `.fullAccess` 返回 `.some(true)`，`main.swift:2506-2507`）。确认管线之外的路径＝**web share auto-accept 短路**：浏览器上传在 `autoAccepted` 时直接放行（`HTTPTransferServer.swift:1080-1082`，不构造 TransferRequest、不调 `onTransferRequest`，故 `pendingIncomingRequest` 为 nil），`autoAccepted` 源自 web share 设置的 autoAccept（`WebShareServer.swift:363` `prepareUploadForWebShare(autoAccepted:)`）。**BOSS 裁决④（2026-12-12 翻案，方案B）：该短路完成的会话发 Web 专属系统通知**——接收会话完成回调携带会话来源标记（admitUpload 短路准入时写入会话记录、完成回调带出），app 层在无 TransferRequest 记录且标记为真时按形态分派：**剪贴板形态**（图片暂存位非空；或完成载荷命中 `ClipboardPayloadRules.isClipboardTextRequest` 会话级单文件判据且文本暂存非空）镜像协议分支剪贴板通知——图片正文=字节数、文本正文=预览，来源槽位固定 "Web browser"（与确认管线浏览器剪贴板上传走协议分支的呈现一致），且入口预消费图片暂存位（否则残留泄漏到下次协议会话误发剪贴板图片通知），不发文件通知；**文件形态**发 Web 专属通知（标题「已从网页接收」/EN "Received from Web browser"，正文数量+大小，Show in Finder 复用完成通知机制）。**文案区隔对象=Web 来源 vs 设备来源（BOSS 2026-12-12 定夺，决策记录 #11）：统一文案为有意设计**——确认管线的浏览器上传（alias 恒 "Web browser"，"Received from \(sender)" 插值命中精确键）与短路路径同用「已从网页接收」/"Received from Web browser"，实体设备恰名 "Web browser" 的理论误伤接受；协议与浏览器确认准入路径的通知行为不变（决策记录 #11）。

**验收**：

- 自动化：RuntimeCoreSelfTests 新增 case——单文件 clipboard.txt 命中/数字名命中/多文件不命中/非 txt 不命中/超长 stem 不命中。
- 实机项：无（零行为改动）。

**命名/键**：候选 1 名（`ClipboardPayloadRules.isClipboardTextRequest`，RuntimeCore 纯函数）；键零新增。

## 项七：通知横幅点击回调

**双线**（任务书口径与 backlog 原文口径并列，评审均已定案）：

**7a 接收横幅点击回调缺口（BOSS 裁决②：升级正式实施项）**：

- 现状：`handleNotificationResponse`（`NotificationService.swift:217-234`）对 `UNNotificationDefaultActionIdentifier`（点击横幅正文）只处理 incoming 类别（`:225-230`，focusAlert 聚焦确认弹窗）；**transferCompleted/clipboardText/failed 三类通知点击正文均落 default: break（`:231-232`）无响应**——完成类通知有「Show in Finder」按钮兜底，但正文点击无动作；剪贴板文本与失败通知完全不可交互。
- 决策（正式实施）：transferCompleted 类别点击正文＝`revealInFinder`（复用既有按钮同一路径 `:236-243`，零新逻辑——点按钮与点正文行为一致是系统通知惯例）；剪贴板文本通知（无落盘文件可揭示）与失败通知**维持无动作**（无明确动作语义不强造，如实记录）。userInfo 的 revealPaths 机制不动。定性＝交互补全级（无新面、无协议变更、复用既有动作路径）。

**7b 横幅飞机尺寸回调（backlog 原文口径，contingent 目视项已定案）**：

- 现状（评审定案锚点）：实证锚点＝`design-assets/airlane-wide-banner.svg:34` `scale(0.165)`——4c8a92b（图标定稿换源重导）提交信息定档「横幅外置缩放 0.165 为定稿几何包围盒补偿，使飞机落位 footprint 与原版一致」；资产非 Swift 代码，macos/Sources 与 `StatusItemSilhouette.swift` 无此参数（状态栏剪影为 18pt 画布 SVG 全幅等比，与此无关）。
- 定性：**contingent 目视项（已定案）**——是否回调 0.165→0.175 由 BOSS 统一验证目视横幅后定，归统一验证清单，本批不实施。

**验收**：

- 7a：自动化以代码评审（分派逻辑复用既有路径）；实机项（归档，统一验证勾销）：完成通知点正文＝Finder 揭示（与点按钮一致）、incoming 点正文＝聚焦弹窗（现状）、剪贴板/失败点正文＝无动作。
- 7b：无（本批不实施）；统一验证清单——横幅飞机落位目视（是否回调由 BOSS 定）。

**命名/键**：零新命名；键零新增。

## 项八：菜单批遗留三件

**8a E 节 Windows 列码位核实**（IL1SBJ 挂账，#IL1RQV b25e145 留空项）：

- 现状：`2026-12-09-ui-alignment-design.md:111-117` 末七行 Windows 列为 Segoe Fluent 语义名（Refresh/PowerButton/HourGlass/Stop/FavoriteStar/FavoriteStarFill/Cancel/CheckMark），码位空（b25e145 回写时定档「码位由 Windows 席位核实后填，不凭印象写」）。
- **本稿核实结论**（微软官方 Segoe Fluent Icons 文档，learn.microsoft.com，2026-12-10）：Refresh＝U+E72C、PowerButton＝U+E7E8、Stop＝U+E71A、FavoriteStar＝U+E734、FavoriteStarFill＝U+E735、Cancel＝U+E711、CheckMark＝U+E73E；**HourGlass 官方集合未见此 glyph 名**——等待语义在 Segoe Fluent 中最接近的是 Clock（U+E917）/Stopwatch（U+E916）/Processing（U+E9F5），官方页对尾部区段存在截断（EC19 之后未能全量核对），Windows 席位装机实测兜底后定案。
- 交叉事实：CheckMark（U+E73E）与既有行「完成 Success」同码位——语义对应成立（同字形）。既有 17 行码位（含 `\uE701` 在接收/网络两行重复出现）不属本批核实范围，不动。
- 决策：回写落点＝E 节末七行 Windows 列（回写动作留实施批——本批纪律「开发中不改其他文档」）；等待确认行由 Windows 席位在三个候选 glyph 中定夺（或全集合实测另定），回写时一并填码位。**本稿核实结论为文档级预填，以 Windows 席位装机实测为最终依据**（官方页尾部区段截断的局限由实测兜底）。

**8b 拖放挂载鸡-蛋观察项**（菜单批返工评审 P2-1）：

- 现状锚点：`mountTransientDropTargetViewIfNeeded`（`main.swift:1903-1911`，DropTargetView 挂到 statusItem.button）；挂载由拖放会话监测路径触发（`beginDropZonePreview` 内 `:2054`——Dock AX 拖放开始/临近监测激活才挂）；卸载配对 `clearTransientDragState`（`main.swift:2010`）。
- 鸡-蛋结构：直接拖到状态栏按钮需要 DropTargetView 已挂载，而挂载依赖拖放会话已开始被监测——极快拖放（监测事件到达前松手到按钮上）可能漏接。
- 处置：**维持 P2-1 原口径**——实机验收漏接则修（挂载提前到 leftMouseDown），不漏则关闭。归档实机项：多次极快拖放至状态栏按钮，观察 FileLogger DragSession 日志有无漏接（`DropTargetView.draggingEntered` 无日志即未投递）。

**8c StatusItemIconRenderState.init 收紧**（返工评审 P2-2）：

- 现状锚点：init（`main.swift:5342-5346`）`self.appearanceName = badgeText == nil ? nil : appearanceName`——badgeText==nil 时静默丢弃 appearanceName 实参（调用方传了也无效）。设计上外观仅参与带角标渲染键（无角标态走系统着色）。
- 自测已钉语义：`:5757-5766` 断言「badgeText==nil 时不同外观等价 / 带 badgeText 时不同外观不等价 / 显式 nil 传参等价」。
- 决策：**注释明确**（P2-2 两策中的轻策）——init 文档注释写明「appearanceName 仅在 badgeText 非 nil 时参与渲染键等价判定（无角标态走系统着色），badgeText==nil 时实参被有意丢弃」；参数结构与调用点不动（语义已被自测钉死，API 形态收紧收益低）。备选（评审可升）：参数结构化（badge 与外观合并为单一可选参数组），三处调用点随改。

**验收**：8a 回写动作随实施批（本稿交核实结论表）；8b 归档实机项；8c 构建零警告+既有自测语义维持（`:5757-5766` 不回归）。

**命名/键**：零新命名零新键。

## 项九：settle 警告清理

**现状**（实证）：`main.swift:2559:21: warning: result of call to 'settle(modalAccepted:)' is unused`（触碰重编即现，debug/release 同源）。`settle(modalAccepted:) -> Bool`（`NotificationService.swift:41-52`）返回先到先得裁决结果（decision ?? modalAccepted），而调用方 `requestIncomingTransferDecision` 的决策已经 continuation 流转（`awaitDecision` 挂起、settle 内 resume）——返回值在调用点冗余，0.3a PIN 双通道路径遗留。

**改动决策**：`@discardableResult` 标注 `settle`（对齐同文件先例 `PendingUpdateInstaller.installIfReady`，`UpdateStatus.swift:47`）；返回值语义保留（双通道裁决结果，供未来调用方使用），调用点零改动。

**验收**：`swift build`（重编 main.swift 后）零警告零 error；行为零变化（SelfTests 全绿）。

**命名/键**：零新命名零新键。

## 项十：排队取消文案判据改 queue.cancel 返回值（0.3a 评审 P2-A2，协调席增补）

**现状**（实读）：

- `cancelTransfer(id:)`（`main.swift:4674-4702`）：`wasQueued = record.direction == .outgoing && record.status == .queued`（`:4680`）取**取消发起时的 record 快照**；Task 内 `await fileSender.cancelTransfer(record.id)` 后按 wasQueued 发「已取消排队中的传输」活动+通知（`:4687-4700`）。
- `FileSender.cancelTransfer`（`FileSender.swift:252-262`）内部已消费分档结果 `await queue.cancel(ticket)` 的 `OutboundCancelOutcome`（`.removedFromQueue` / `.forwardedCancel` / `.unknown`，`OutboundTransferQueue.swift:19-23`），但**不外抛**。
- **竞态定性**：取消发起时记录为 queued，`await` 期间队列出队启动（会话进入 prepare/upload）→ `queue.cancel` 返回 `.forwardedCancel` 走远端 cancel 路径，但 wasQueued 快照仍为 true → 文案呈现「已取消排队中的传输」与实际取消路径不符（窄窗口＝取消调用与队列出队之间）。

**改动决策**：

- `FileSender.cancelTransfer` 返回 `OutboundCancelOutcome`（复用既有 public 枚举，零新类型）；`FileSender.cancelCurrentTransfer`（`:242-245`）转发返回值。**边角语义**：guard 失败路径（`activeTransfers` 无该 id，`FileSender.swift:253`）返回 `.unknown`——与「未知/已结束的凭据无从取消」的既有枚举语义对位。
- main.swift `cancelTransfer(id:)` 文案判据改用返回值：`if outcome == .removedFromQueue`（删 `:4680` 快照判据；入站取消不经 FileSender 维持既有路径）。**行为等价性显式声明**：非 `.removedFromQueue` 分支（forwardedCancel/unknown）零本地文案发布、依赖既有取消回调链（performInFlightCancellation 的 onCancelled/失败汇总呈现）收尾——与现状行为等价，仅排队取消文案的判据来源由快照改为返回值。
- 判据判定抽为 `OutboundCancelOutcome.isQueuedCancellation`（一行 switch 扩展成员，RuntimeCore）——文案判据来源有自测锚点。

**验收**：RuntimeCoreSelfTests 新增 case（`isQueuedCancellation` 三分档断言）；`OutboundCancelOutcome` 分档语义既有用例不回归；构建+SelfTests 全绿。实机项：排队项取消文案与实际路径一致（漏斗窄竞态以代码判据修正保障，不再依赖快照时序）。

**命名/键**：候选 1 名（`OutboundCancelOutcome.isQueuedCancellation`）；键零新增（「Transfer cancelled while queued」既有键不变）。

## 验收口径（自动化闸门）

1. `cd macos && swift build`：零 error 零 warning（main.swift 触碰重编验证项九；Release 配置同验一次）。
2. 六个 SelfTest 逐个实跑（executableTarget 口径，AGENTS.md）：`swift run AirLaneRuntimeCoreSelfTests`、`AirLaneUpdaterSelfTests`、`AirLaneDragHandoffSelfTests`、`AirLaneAutomationSupportSelfTests`、`AirLaneConsoleSupportSelfTests`、`AirLaneDiscoverySupportSelfTests`——全绿；新增 case：
   - `ClipboardPayloadRules.isClipboardTextRequest`（单文件命中×2 形态/多文件不命中/非 txt 不命中）
   - `OutboundCancelOutcome.isQueuedCancellation`（三分档，含 guard 失败路径 `.unknown` 语义）
   - `DeviceRowSubmenuAction` 行模型构建（ConsoleSupport：首项恒切换选择、isFavorite 翻转项序断言语义 kind、canForget 缺省时项集合；文案由 app 渲染层查表不入自测）
3. 残留门禁（AGENTS.md 三件自查 + 本批专项）：
   - `grep -rn 'RequestOverlayView\|startRequest\|awaitRequestAction\|showRequest\|askUser\|\bisRequesting\b' macos/Sources` 零命中（项二；2026-12-10 协调席：isRequestingInBackground 为活成员保留，无词边界口径误命中）
   - `grep -rn 'settingsLastSeenLabel' macos/Sources/AirLane` 零命中；`grep -n 'statusLabel' macos/Sources/AirLane/UI/AirLaneSettingsWindowController.swift` 零命中（项一；DropZoneWindow.statusLabel:148 保留）
   - `grep -n 'isUpdateReady\|isAvailable\|unavailableReason\|onStatusChange\|installUpdate\|checkUpdate\|showUnavailableAlert' macos/Sources/AirLane/Service/UpdateService.swift` 零命中（项四）
   - 设置面 `grep -rn 'Check for Updates\|Auto-check for updates\|setAutoUpdateEnabled\|manualCheckUpdate' macos/Sources/AirLane` 零残留（项三；isAutoUpdateEnabled 私有属性与存储键保留除外）
   - 过程词族/临时代号零残留（AGENTS.md 最终形态纪律）
4. **实机项（本批不设门，随 issue 归档、统一验证勾销）**：设置页双页徽标一致性（项一）；更新页收窄呈现+两语言（项三）；纯键盘两级回车逐项——行回车展开子菜单/子菜单首项回车切换选择并关菜单/收藏与忘记子菜单回车触发+鼠标路径不回归+VoiceOver 默认激活与 customActions（项五）；chevron 系统右箭头在视图项上实际绘制（项五，不绘则回退自绘）；完成通知点正文 Finder 揭示（项 7a）；极快拖放鸡-蛋观察（项 8b）；接收确认双通道不回归（项二）；排队取消文案一致性（项十）；横幅飞机落位目视（项 7b，是否回调 0.165→0.175 由 BOSS 定）。

## 不做的部分（明确排除）

- 协议面与传输语义零改动（本批全部为呈现/代码卫生/可达性/警告）
- 横幅飞机尺寸 0.165→0.175（项 7b：contingent 目视项已定案——归统一验证清单由 BOSS 目视后定，本批不实施）
- 文本剪贴板多文件短路写回（既有取舍，0.3a 已定档不动）
- Windows 域全部（AutoSave 清理独立任务书；Windows 侧 web 接收通知同口径跟进另行派件）
- E 节回写动作（实施批做；本稿只交核实结论，最终以 Windows 席位装机实测为依据）
- 0.3a 评审 P2 观察项（附录六条，只记录不实施）；P2-A5 由协调席另派回写笔处理，不在本稿
- 队列/多选行为语义（并发上限、批次句柄对象化等，观察项触发条件出现前不动）

## 新命名入宪预告清单（先入宪后入库）

| 命名 | 端 | 含义 |
|---|---|---|
| `OutboundCancelOutcome.isQueuedCancellation` | mac | 排队取消判据扩展成员（removedFromQueue=true，其余 false）——排队取消文案/通知的判据来源（项十） |
| `ClipboardPayloadRules.isClipboardTextRequest` | mac | 剪贴板文本请求形态判定纯函数（会话级单文件 + clipboard.txt/10–13 位数字名 .txt，与既有 isClipboardImagePayload 对称；项六固化） |
| `DeviceRowSubmenuAction` | mac | 设备行子菜单动作枚举+行模型构建函数（AirLaneConsoleSupport；输入 isFavorite/canForget 输出子菜单项序列的语义 kind——首项切换选择、收藏/取消收藏、忘记设备；项五，BOSS 裁决①形态） |

- 全部为技术标识（英文直白），符合宪章「结构换航空、动作直白」；零航空隐喻词。
- 项一/二/三/四/七/八/九零新命名（删码与复用既有）。实施若与上表出入，以实施时入宪为准。

## 本地化键清单（macOS 双语表：英文键→中文）

**机制口径说明**：macOS 域本地化为 `AirLaneLocalization` 双语表（zh-Hans/en，
英文键→中文值）；六语言（fr-FR/es-ES/ja-JP/ko-KR）是 Windows resw 体系口径，
macOS 域无此机制——本清单按 macOS 实际机制列键，六语言扩展不在本批范围。

**新增候选（3 键）**：

| 键（英文原文） | 中文 | 触发条件 |
|---|---|---|
| `Startup` | 启动 | 项三分组名替换（Startup & Updates → Startup） |
| `Received from Web browser` | 已从网页接收 | Web 来源上传完成通知标题（统一文案，BOSS 2026-12-12 定夺，决策记录 #11）：auto-accept 短路直取精确键；确认管线浏览器上传 "Received from \(sender)" 插值命中精确键——两路同文案（剪贴板形态会话走剪贴板通知文案，不走此键） |
| `Web browser upload · \(count) · \(size)` | 网页上传 · \(count) · \(size) | Web 上传 auto-accept 短路完成通知正文（数量+大小，\(count)/\(size) 占位经 replacingOccurrences 落地；确认管线正文为 senderAlias 直拼不走此键，剪贴板形态会话镜像协议分支剪贴板通知不走此键） |

**复用（零新增）**：项一 `Live`/`Offline`（表 377/376）；项二全通道既有键
（Broadcast to All/Send to/Target Offline (Select another)/Sending to
\(n) devices.../Queued/Receiving from/Requesting.../Sent!/Saved!/Preparing.../
Drop files only/Device Offline）；项五 `Favorite`/`Unfavorite`/`Forget device`
（表 463/464/465）；项十 `Transfer cancelled while queued`（表 565）。

## 留给评审的关注点 / 待核实项（评审+四裁决后仅剩实机类开放项）

1. **项 8a HourGlass 码位终裁**：Segoe Fluent 官方集合无此 glyph 名（页面尾部区段截断）——Windows 席位装机实测三候选（Clock E917/Stopwatch E916/Processing E9F5）或另定语义；全部末七行码位以装机实测为最终依据。
2. **项 8b 鸡-蛋实机验收**：极快拖放至状态栏按钮是否漏接——漏接则修（挂载提前到 leftMouseDown），不漏则关闭（返工评审 P2-1 原口径）。
3. **项 7b 横幅飞机落位目视**：0.165（`airlane-wide-banner.svg:34`）是否回调 0.175——BOSS 统一验证目视后定，本批不实施。
4. **项五 chevron 实机观察**：NSMenu 系统 submenu 右箭头在视图项上是否实际绘制——不绘则回退自绘 chevron 槽位（归统一验证）。

## 附录：0.3a 评审观察项挂账（P2，只记录不实施）

> 0.3a macOS 域批末评审 P2 观察级结论归档（协调席 2026-12-10 移交）；
> 逐条锚点为基线 17568ed 实读复核，仅记录触发条件与修法方向，本批
> 零实施。P2-A5（聚合驱动口径与计划差异）由协调席另派回写笔处理
> 0.3a 文档，不在此列。

| # | 锚点（file:line） | 观察 | 触发条件 | 修法方向 |
|---|---|---|---|---|
| P2-A1 | `MultiTargetSendCoordinator.swift:126-149`（dispatch：withCheckedContinuation `:130` + 内层 Task `:131-147`） | continuation 只由 executor 完成路径 resume；外层任务取消时 continuation 悬挂（内层 Task 不感知取消） | 当前无取消路径，不可触发；引入批次超时/强制中止时显现 | withTaskCancellationHandler 或 AsyncStream 回流 |
| P2-A3 | `main.swift:3445-3455`（setOnTextReceived/setOnImageReceived 写单槽位）+ `:2627-2654`（postIncomingTransferCompletedNotification 消费即清） | `recentIncomingClipboardText/Image` 单槽位，多剪贴板会话并发到达时完成通知消费交错（文本/图片通知可能张冠李戴） | 两个剪贴板负载会话交错完成（窄并发窗口） | 后续批按 transferID 关联暂存数据 |
| P2-A4 | `main.swift:2999`（didPerformDrop）+ `:3040-3042`（批次句柄单份重置：isDropBatchRunning/dropBatchSessionIDs/dropBatchFocusSessionID） | 第二拖放批次启动时重置单份句柄，第一批聚合进度被踩 | 用户在批次进行中再次拖放 | 句柄对象化（每批次独立实例） |
| P2-A6 | `FileSender.swift:252-262`（cancelTransfer 直调）+ `OutboundTransferQueue.swift:51-54/59-70`（registerCancelHandler/cancel 转发） | 队列侧取消句柄与直调双路径同指 performInFlightCancellation；双调幂等由 `active.cancelled` 标记（`FileSender.swift:267`）成立，维护面双份 | 两条取消路径并存即持续（无故障表现） | 后续评估收口单路 |
| P2-A7 | `MultiTargetSendCoordinator.swift:92-113`（failedTargets 归类）+ `FileSender.swift:282-293`（finishQueuedCancellation → resumeResult failure(CancellationError)） | 用户取消 queued 项经 executor 抛 CancellationError 归入 failedTargets——三态汇总把用户取消呈现为「失败」 | 用户取消排队项即显现 | 呈现语义（取消单列 vs 归失败）产品定夺，后续批 |
| P2-B1 | `DeviceRowTitleWidth.swift:20`（cellHorizontalPadding=4，NSTextFieldCell 系统内边距渲染探针实证值） | 系统版本漂移时回退折算口径与诊断对账失真 | macOS 版本更新改变 cell 内边距（4pt 不再成立） | 维持现状；漂移时 DeviceRowTitleDiagnostics 条件 2（度量超帧宽）报错兜底，重新探针 |

## 已知边界注记（并发单槽位）

入站请求暂存（`pendingIncomingRequest`）与剪贴板文本/图片暂存
（`recentIncomingClipboardText/Image`）均为 AppDelegate 单槽位：
并发入站会话交错时，完成通知与控制台活动 detail 按最近一次「在途
协议会话」的形态呈现，与完成事件本体错位。该错位不落盘、不丢数
据、单会话串行路径零影响；协议层并发多入站会话成型后按会话 ID 关
联收口（对齐附录 P2-A3 方向）。此为已知边界而非缺陷——后续批次
观察到该形态时，不应误判为本打磨批引入的回归。
