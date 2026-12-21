# 命名宪章 — AirLane 品牌与航空系

产品名 **AirLane**：Air + Lane，Lane 又暗藏 LAN（局域网），一语三关；中文语境
可称「空航」。只作品牌层——产品名、仓名、文档标题、App 显示名。组件与角色
用航空系隐喻，**结构换航空、动作保持直白**：发送、接收、取消、配对等动作词
与技术语义不用隐喻，保证一眼看懂。

## 组件命名映射

| 面 | 航空系定名 | 技术标识（代码/目录/API 用） |
|---|---|---|
| 设备发现层（UDP 组播） | 塔台 | `tower`（模块）/ `discover`（动作） |
| 组播 announce 消息 | 信标 | `announce` |
| 设备注册（POST /register） | 航班报备 | `register` |
| HTTP 服务层 | 航站楼 | `terminal`（模块）/ `server` |
| 一次传输会话 | 航班 | `session` / `flight`（UI 显示） |
| 文件传输 | 摆渡 | `transfer` |
| 传输历史 | 航班日志 | `history` |
| 接收确认 / PIN 验证 | 落地许可 | `approval` / `pin` |
| 设备身份（证书+指纹） | 航空执照 | `identity` / `fingerprint` |
| 菜单栏常驻入口 | 塔台信标位 | `MenuBarExtra` |
| 主窗口（历史/设置） | 航站楼大厅 | `MainWindow` |
| 剪贴板/文本互传 | 空邮 | `clipboard` |
| Web 分享菜单地址行（点击复制链接） | — | `WebShareAddressMenuItemView` |

## macOS 状态栏菜单组件

状态栏菜单视觉统一引入的命名，全部为技术标识（英文直白），无航空隐喻词；
`WebShareAddressMenuItemView` 已在上表登记，不重复列出。

- 菜单纯逻辑（库 target）：`MenuMetrics`、`ReceiveStatusTint`、`StatusMenuSnapshot`、`StatusMenuRow`、`StatusMenuRowPlan`、`StatusMenuDeviceGroup`、`StatusMenuDeviceCandidate`、`StatusMenuDeviceRowModel`、`StatusMenuDeviceRowState`、`StatusMenuCardLayout`、`StatusMenuAction`、`StatusMenuWebShareMode`、`StatusMenuTransferCard`
- 菜单视图（app target `UI/`）：`BrandHeaderMenuItemView`、`ReceiveStatusCapsuleView`、`ActionMenuItemView`、`FooterMenuItemView`、`BroadcastMenuItemView`
- 状态栏按钮域（app target `main.swift`）：`StatusItemBadge`（状态栏按钮角标：计数语义 + 圆点/胶囊位图合成，按钮零子视图）、`StatusItemIconRenderState`（状态栏图标渲染键：showDot/角标文本/带角标外观的变化检测早退）
- 承载与扩展成员：`StatusMenuController.swift`（菜单构建模块文件）、`refreshOpenMenuRowStates()`（菜单打开期间的行状态原位刷新入口）、`ReceivePolicy.menuStatusTextKey` / `ReceivePolicy.menuStatusTint`（接收策略到菜单胶囊呈现的映射扩展成员）、`StatusMenuRowPlan.sendTargetSummary(...)` / `StatusMenuRowPlan.SendTargetSummary`（发送动作行目标摘要口径纯函数与承载枚举：空集合隐藏/单台设备名/N 台设备，M3-0.3a 任务 14）

## M3-0.3a 功能补齐批命名

M3-0.3a 三功能批（图片剪贴板同步 / 多选群发 / 传输队列）新增命名，合计
21 名（macOS 15 + Windows 6），全部为技术标识（英文直白），无航空隐喻词
（transfer/queue/cancel/retry/selection 均直白）。`isClipboardImagePayload`
落点定案：判定核心入 `AirLaneRuntimeCore` 纯函数（SelfTest 可达），
`HTTPTransferServer` 持会话级单文件检查并调用（行使设计稿「以实施时
入宪为准」弹性条款）。

### macOS 域（AirLaneRuntimeCore / app target）

| 名称 | 类别 | 中文说明 | 航空隐喻 |
|---|---|---|---|
| `isClipboardImagePayload` | RuntimeCore 纯函数 | 图片剪贴板负载判定（MIME/文件名形态/大小上限，大小写不敏感） | — |
| `ClipboardPayloadRules` | RuntimeCore enum | 剪贴板负载判定规则与常量承载 | — |
| `clipboardImageByteLimit` | RuntimeCore 常量 | 图片剪贴板 64MB 字节上限（接收判定与发送侧预检共用，双端同值 67108864） | — |
| `setContent(pngData:)`（重载） | app · ClipboardService 方法 | 剪贴板图片写回（PNG 写入系统剪贴板，序列号抑制与文本共用） | — |
| `selectedDeviceGroupKeys`（复数）/ 存储键 `selected_device_group_keys_v3` | app · 属性 + UserDefaults 键 | 菜单设备多选勾选集合（v3 键，迁移自单选 v2 键） | — |
| `DeviceSelectionMigration` | RuntimeCore enum 纯函数 | 多选集合 v3 键迁移纯函数 | — |
| `OutboundTransferQueue` | RuntimeCore actor | 出站会话队列调度器（并发上限 K=3、取消分档，fake 可注入，FileSender 薄壳化） | — |
| `MultiTargetSendCoordinator` | RuntimeCore 编排器 | 多选群发多目标编排（并行派发/失败隔离/三态汇总，闭包注入传输执行器） | — |
| `SendBatchSummary` | RuntimeCore struct | 批次三态汇总（全成/部分成功/全败，对齐 Windows `SendBroadcastSummary` 先例） | — |
| `SendBatchOutcomeKind` | RuntimeCore enum | 批次结果三态枚举 | — |
| `SendBatchResult` | RuntimeCore struct | 批次结果（三态汇总 + 已启动会话 ID 集合） | — |
| `sendToSelectedGroups` | app · main.swift 函数 | 统一多目标发送入口薄壳（四处并行形态收敛点） | — |
| `outboundSessionLimit` | 常量 | 出站会话并发上限（值为 3，不做配置面） | — |
| `PinPromptPolicy` | app · FileSender 策略枚举 | 会话级 PIN 策略（prompt 弹窗重试一次 / failFast 直接失败不弹） | — |
| `TransferBatchProgress` | RuntimeCore enum 纯函数 | 拖放批次聚合进度纯函数（字节求和/终态过滤/降级信号） | — |

### Windows 域

| 名称 | 类别 | 中文说明 | 航空隐喻 |
|---|---|---|---|
| `ClipboardWatcher` | Windows · 监听器类 | 剪贴板监听器（`ClipboardTextWatcher` 扩图片后改名，文本+图片双探测） | — |
| `TryGetImageAsync` | Windows · IClipboardProbe 方法 | 剪贴板图片读取（注册 PNG 格式优先，回退 CF_DIBV5 转码） | — |
| `TrySetImageAsync` | Windows · IClipboardProbe 方法 | 剪贴板图片写入（CF_DIBV5 + 可选附注册 PNG 格式） | — |
| `OutgoingTransferQueue` | Windows · 队列调度器 | 出站会话队列调度器（与 macOS `OutboundTransferQueue` 同语义，K=3） | — |
| `SendTargetsSelection` | Windows · 发送页会话态 | 发送页设备多选勾选集合（会话内状态，不入设置持久化） | — |
| `ClipboardImageSyncEnabled` | Windows · 设置存储键 | 图片剪贴板同步开关（与文本 `ClipboardSyncEnabled` 并列，目标沿用同一指纹列表） | — |

## M3-0.3b 打磨批命名

M3-0.3b macOS 域打磨批新增命名，合计 5 名（macOS 3 名 + Windows 伴生改名 2 名），全部为技术标识（英文直白），
无航空隐喻词。本批为打磨批，其余各项零新命名（删码与复用既有）。

| 名称 | 类别 | 中文说明 | 航空隐喻 |
|---|---|---|---|
| `OutboundCancelOutcome.isQueuedCancellation` | RuntimeCore 扩展成员 | 排队取消判据（`removedFromQueue` 为 true，其余 false）——排队取消文案/通知的判据来源（项十） | — |
| `ClipboardPayloadRules.isClipboardTextRequest` | RuntimeCore 纯函数 | 剪贴板文本请求形态判定（会话级单文件 + clipboard.txt/10–13 位数字名 .txt，与既有 `isClipboardImagePayload` 对称；项六固化） | — |
| `DeviceRowSubmenuAction` | ConsoleSupport 枚举+纯函数 | 设备行子菜单动作语义（首项切换选择、收藏/取消收藏、忘记设备；输入 isFavorite/canForget 输出子菜单项序列的语义 kind；项五 BOSS 裁决①形态） | — |
| `OnSegmentedLoaded` | Windows 伴生改名（原 `OnAutoSaveLoaded`） | ReceivePage Access Segment 加载回调（AutoSave 卡删除后仅剩 Access 引用，原名误导） | — |
| `RestoreSegmentedLayout` | Windows 伴生改名（原 `RestoreAutoSaveLayout`） | ReceivePage Segment 布局恢复辅助（同上） | — |
注记：协调席 2026-12-10 批准（0.3b Windows AutoSave 任务书 W2 伴生件），Windows 执行席按任务书批准口径直接改，合流时与本宪对账。

## 菜单视觉修复批命名

菜单视觉修复批（设备行名称宽度口径 + 状态栏底图剪影）新增命名，全
部为技术标识（英文直白），无航空隐喻词。

| 名称 | 类别 | 中文说明 | 航空隐喻 |
|---|---|---|---|
| `DeviceRowTitleWidth` | ConsoleSupport enum 纯函数 | 设备行名称帧宽口径（显式字体度量宽 → ceil → 夹逼 [1, 118]：上限为对勾与副题保底、下限为零宽占位） | — |
| `DeviceRowTitleDiagnostics` | app · UI 诊断 enum | 设备行名称宽度诊断日志（显式度量与 intrinsicContentSize 对账 + 度量超帧宽 + 非预期字符三条件，正常路径静默，读数走 FileLogger） | — |
| `StatusItemSilhouette` | ConsoleSupport enum | 状态栏底图：定稿 app 图标两块三角机翼单色剪影模板图（SVG 1024 画布坐标等比换算 18pt、@2x 36px 烘焙、isTemplate 保系统着色与角标分治；尾迹弧在菜单栏尺度不可读不纳入） | — |

## DropZone 收发分向批命名

DropZone 收发分向批（收发并发方向语义混淆修复）新增命名 1 名，
技术标识（英文直白），无航空隐喻词；状态前缀 ↓/↑ 与方向图标为语言
无关符号，不走本地化键。

| 名称 | 类别 | 中文说明 | 航空隐喻 |
|---|---|---|---|
| `DropZoneTransferDirection` | app · UI 枚举 | DropZone 面板收发方向呈现态（idle/receiving/sending）：单槽状态标签的方向消歧口径——进行中与成功文案带 ↓/↑ 前缀、图标随方向切换 arrow.down/arrow.up.doc，进度与终态呈现按方向路由 | — |

## DropZone 面板归属定案

DropZone 面板为拖放批次专属呈现面：批次进行中单批独占（重入拖放拒
绝），批内会话按 `dropBatchSessionIDs` 归属路由；非拖放出站会话（剪
贴板/截图自动同步、菜单发送）的完成反馈归各自通知/控制台活动链路，
不占用面板。面板被接收会话占用时，拖放批次的终态与降级进度同样不覆
盖面板，改走通知/控制台活动链路（对齐接收侧终态兜底形态）。

## DropZone 批代归属批命名

DropZone 批代归属批（批次会话不变式收口）新增命名 4 名，全部为技术
标识（英文直白），无航空隐喻词。

| 名称 | 类别 | 中文说明 | 航空隐喻 |
|---|---|---|---|
| `dropBatchScope` | app · main.swift 属性 | 当前拖放批次批代 token（didPerformDrop 生成、批次收尾清空，非 nil ⟺ 批次进行）：DropZone 面板挂点（接受/取消回调门、事件桥入批）以「source 为 dropZone 且 token 匹配当前批」判会话归属，批外 dropZone 会话（控制台重试）不误入当前批 | — |
| `batchScope` | app · FileSender 会话字段 | 会话批代 token（SendContext/ActiveTransfer 构造透传）：发送入口携当前批 UUID，重试与批外路径为 nil——批外 dropZone 会话凭 nil 自然排除出批 | — |
| `cancelBatchTransfers(scope:)` | app · FileSender 方法 | 批次取消（按 token 圈定批内全部活跃/排队会话逐笔取消，逐会话走 cancelTransfer 同一分档路径）：多目标批的取消语义是整批收束，非批路径维持 cancelCurrentTransfer 单会话取消 | — |
| `sessionBatchScope(of:)` | app · FileSender 查询 | 会话批代 token 查询（事件桥消费）：transferChanged 事件不带 token，新出现 dropZone 出站会话是否入聚合集合由本查询判定 | — |

## Web 接收通知批命名

Web 接收通知批（web share auto-accept 短路完成发 Web 专属系统通知＋
分歧③ ask 档统一 WebShare 分类）新增命名 3 名，技术标识（英文直
白），无航空隐喻词。

| 名称 | 类别 | 中文说明 | 航空隐喻 |
|---|---|---|---|
| `TransferCompletionContext` | app · HTTPTransferServer 载荷 struct | 接收会话完成回调载荷（会话 ID/成败/消息/来源标记/文件摘要）：Web share auto-accept 短路准入的会话不驱动接收决策回调、无 TransferRequest 记录，其完成通知的文案与揭示路径由本载荷提供 | — |
| `WebShareCompletionNotice` | app · Service/WebShare 纯函数 enum | Web 来源文件完成通知的来源分流与 count/size 模板正文单源（webShare/transferResult 按合成对端 alias 分流＋中英文模板插值；分歧③＝m3b 决策记录 #13，e112a49 落地） | — |
| `WebShareServer.webPeerAlias` | app · Service/WebShare 常量 | Web 合成对端别名（Web share 注册与上传注入的固定 alias，完成通知来源分流的唯一可判信号——合成指纹与真 peer 同形态不可判） | — |

## 发版前收口批命名（M3b）

（落点分支 feature/m2b-macos）

| 名称 | 类别 | 中文说明 | 航空隐喻 |
|---|---|---|---|
| `UserActionLog` | ConsoleSupport enum | 用户动作日志门面（动作名+时间戳一行落盘走 FileLogStore 同仓同轮转；门控开关注入，store 注入供自测隔离） | — |
| `logUserAction(_:)` | app · main.swift helper | 用户动作日志单一入口（菜单动作端点/入站裁决 settle/设置开关变更接入；发布最小字段口径，仅动作名） | — |
| `airlane.ui.operation-log.v1` | UserDefaults 键 | 操作日志开关持久化键（循 airlane.ui.language.v1 先例，无值默认开，GUI 侧单一真相源；RuntimeConfiguration.operationLogEnabled 为配置镜像字段：变更点写 UserDefaults→镜像→persist，启动对齐读 UserDefaults→覆写镜像→persist） | — |
| `activateAppBeforeModalPanel()` | app · UI/AppActivation.swift 全局函数 | 面板弹出前请求激活（原 AppDelegate 私有方法共享化收敛散落裸激活点，名称沿用） | — |
| `launchAtLoginEnabledCache` / `refreshLaunchAtLoginStatusCache()` | app · main.swift | 开机启动态缓存与后台回填（SMAppService 同步 XPC 离开主线程；启动回填一次+变更点失效回填） | — |
| `settingsWindowRefreshCoalesceWorkItem` / `settingsWindowRefreshCoalesceInterval` | app · main.swift | 设置窗快照刷新合并窗口（300ms trailing coalesce；forceRefresh 直刷 bypass） | — |
| `transferByteFormatter` | app · main.swift | 传输记录字节串共享格式化器（ByteCountFormatter 主线程共享单一实例，快照构建逐记录复用，免逐条创建） | — |
| `isDiagnosticsResultPresented` / `dismissDiagnosticsResult` | app · 快照字段 + store action | 诊断结果 sheet 呈现位与关闭动作（状态页总览胶囊与设置诊断工具区行双入口同链，经快照/actions 透传，设置窗内模态不锁全 app） | — |
| `SettingsDiagnosticsResultPanel` | app · UI/AirLaneSettingsView sheet 面板 | 诊断结果面板（七项健康检查深色卡片复用 SettingsDiagnosticRow+「上次诊断」时间行+关闭按钮+运行中态行） | — |
| `launchAtLoginStatusGeneration` | app · main.swift | 开机启动态回填代数序号（快切防乱序覆盖：后台 XPC 回填仅最新代数写缓存） | — |
| `FileLogStore.persistSynchronously(_:)` / `UserActionLog.recordSynchronously(_:isEnabled:store:now:)` | ConsoleSupport | 退出路径同步落盘通道（POSIX O_APPEND 内核原子追加直写当前日志，quit 动作日志不随进程终止静默丢失；仅退出路径使用） | — |

## 分歧②清零批命名（Mac 补通知·方向 B）

（落点分支 feature/m2b-macos；m3b 决策记录 #14，BOSS 2026-12-13 拍板）
新增命名 6 名，技术标识（英文直白），无航空隐喻词。

| 名称 | 类别 | 中文说明 | 航空隐喻 |
|---|---|---|---|
| `IncomingCompletionNoticeDecision` | app · Service 纯函数 struct | 接收会话完成通知的形态决策单源（剪贴板专用单发与通用完成面的并发关系；输入剪贴板文本/图片命中+落盘项数，输出 clipboardNotice 与 filesNoticeCount 两正交槽；协议 ask/Allow 两路与 Web auto 短路路同汇消费） | — |
| `IncomingCompletionNoticeDecision.resolve(hasClipboardText:hasClipboardImage:savedFileCount:)` | app · 纯函数决策入口 | 混带/全判据命中即发剪贴板单发（与单文件形态同口径）；通用面计数取落盘项数；零落盘抑制通用面（剪贴板单发承载） | — |
| `ConsoleActivityDetail` / `IncomingCompletionNoticeDecision.consoleActivityDetail` | app · 纯函数内嵌枚举+派生计算属性 | 控制台去向口径（与剪贴板单发同源判据：有写回记剪贴板去向、纯普通记落盘去向，通知面与控制台面同决策单源不漂移；计算属性形态消除镜像存储槽） | — |
| `TransferCompletionContext.savedFileCount` | app · HTTPTransferServer 载荷字段 | 落盘项数（剪贴板短路写回项不计入，与 fileCount 差值即写回未落盘项数）：通用完成面计数口径，失败会话恒 0 | — |
| `TransferCompletionContext.savedTotalBytes` | app · HTTPTransferServer 载荷字段 | 落盘字节和（与 savedFileCount 同源集合）：通用完成面 size 槽对称口径，失败会话恒 0 | — |
| `postIncomingClipboardTextNotice` / `postIncomingClipboardImageNotice` | app · main.swift 通知 helper | 协议会话剪贴板专用单发（clipboardSync 分类门控：文本正文=末次命中文本预览、图片正文=字节数，均无 Finder 动作） | — |

## Intel 可用性批命名

（落点分支 feature/m2b-macos；Intel 可用性设计稿
docs/superpowers/specs/2026-12-14-intel-usability-design.md 六表 +
实施新增，按笔同步入宪）

| 名称 | 类别 | 中文说明 | 航空隐喻 |
|---|---|---|---|
| `airlane.ui.effects.v1` | UserDefaults 键 | 界面模糊特效开关用户值（airlane.ui.*.v1 族，appearance 先例同族；无值=编译期架构智能默认） | — |
| `AirLaneVisualEffectsPreference` | app · UI 门面 enum | 界面模糊特效偏好门面（AirLaneAppearance 同构：smartDefaultEnabled 编译期常量 #if arch(arm64) 定档 / effectiveValue 用户值覆盖解析 / resetToSmartDefault 清值回落） | — |
| `AirLaneVisualEffectsSource` | app · UI 枚举 | 特效生效来源（smartDefault / userValue）：设置行呈现三形文案与快照字段 | — |
| `airLaneEffectsEnabled` | SwiftUI EnvironmentKey | effectsEnabled 注入设置树的自定义环境键（@Environment 取值，reduceMotion 同构形态，AirLaneSettingsView 根部单点注入） | — |
| `SettingsVisualEffectsRow` | app · UI/AirLaneSettingsView 私有视图 | 特效开关设置行（SettingsToggleRow 同构族：生效态文案三形 + 恢复智能默认次级入口） | — |
| `SettingsEntranceMotionGate` | ConsoleSupport 纯函数 enum | 设置窗入场动效调度判据单源（reduceMotion 或特效关任一命中即不调度入场动画、不投递 settle 通知） | — |
| `AirLaneSettingsEntranceFilterSweep` | app · UI/AirLaneSettingsWindowController enum | settled 入场滤镜剔除纯函数面（gaussianBlur 描述 + inputRadius ∈ (0, 0.01] 判据、从 layer.filters 数组剔除，static 形态供 CALayer 构造回归） | — |
| `airlane.ui.silent-launch.v1` | UserDefaults 键 | 静默启动用户值（airlane.ui.*.v1 族；无值默认开=纯菜单栏冷启动，显式关=启动尾部直显设置窗） | — |
| `AirLaneSilentLaunchPreference` | app · UI 门面 enum | 静默启动偏好门面（特效门面同构：无值默认开 / object(forKey:) 存在性判别 / setUserValue / resetToSmartDefault） | — |
| `SettingsSilentLaunchRow` | app · UI/AirLaneSettingsView 私有视图 | 静默启动开关设置行（SettingsToggleRow 同构族） | — |
| `TransferListenPortFallback` | DiscoverySupport 纯函数 enum | 传输监听备选端口状态机（EADDRINUSE 判别/候选链推进 nextStep/重试冷却判定/announce port 回写值——终态 nil 停发失效宣告） | — |
| `candidateListenPorts(randomHighPort:)` | app · HTTPTransferServer static 函数 | 传输监听备选候选序列（与子网探测 candidateProbePorts 对偶：53318→53319→53317+随机高位一次取值，随机位注入供回归断言） | — |
| `TransferServerHealthSnapshot.effectivePort` | app · 健康快照字段 | 实际监听端口（备选生效后非首选值；终态 nil——诊断行展示与 main 侧宣告回写的消费源） | — |
| `transferListenError` | app · main.swift 属性 | 传输监听终态失败可见化文案（webShareListenError 同范式三呈现位：菜单行/设置页警告行/控制台活动） | — |
| `StatusMenuSnapshot.transferListenError` / `StatusMenuRow.transferListenFailure` | ConsoleSupport 快照字段+行 case | 菜单呈现位扩展（失败行点击 openSettingsWindow 为处置入口，走既有差分刷新管线） | — |
| `UDPDiscoveryService.setAnnouncedPort` | app · Service 方法 | 实际监听端口回写入口（announce/register DTO 的 port 字段取值；nil=终态停发） | — |
| `handleListenerFailure` / `startHTTPSListener` / `startPlainCompatListener` | app · HTTPTransferServer 私有方法 | 监听失败处置（备选链触发点）与监听构造/起动分层（HTTPS 构造与 plain 候选循环分流） | — |
| `SettingsEntranceRasterizationPolicy` | ConsoleSupport 纯函数 enum | 设置窗栅格化生命周期决策单源（v3 时序：windowWillShow 首帧静态栅格 true / entranceAnimationLive 动画期 false / pageWillChange 换页 live 串 false / entranceDidSettle 与 entranceQuiesced 恢复 true——effectsEnabled 不差异化目标值，开关只影响控制器调度层事件可达性；供控制器与回归矩阵共用） | — |
| `entranceAnimationLive` / `entranceQuiesced` | ConsoleSupport · Event 枚举成员 | v3 新事件：开窗首帧栅格后的 live 动画期转换（仅特效开态调度）与静态静默届满恢复（0.3 秒延迟定时，特效关态换页的唯一恢复路径） | — |
| `transitionToLiveRasterization` / `restoreRasterizationAfterQuiescence` / `cancelRasterizationTimers` | app · 控制器私有方法 | v3 调度：live 期转换定时、静默恢复定时与竞争取消（settle 先到取消在途定时，cancelPreviousPerformRequests 惯例） | — |
| `settingsEntranceBlur(enabled:radius:)` | app · UI 私有 View extension | 入场 blur 条件挂载（D 案）：静态直通态整个 .blur 修饰符不上树（零 CAFilter 挂树，深色单栅乘数大削），动画态照常挂 | — |
| `NSAppearanceDarkMatchCache` | app · UI 私有缓存类 | matchesDarkAppearance 判别结果缓存（name rawValue 键+锁保护：bestMatch 跨 objc 桥探测高频，同名外观判别结果恒定进程周期缓存安全） | — |
| `onWindowRebuildRequested` | app · 控制器回调 | F3 换页重建窗请求（selectCategory 页面变更通知到达发起，参数为旧窗 frame 记忆——main.swift 持窗生命周期经此请求关旧窗重建） | — |
| `rebuildSettingsWindow(preservingFrame:)` | app · main.swift 方法 | F3 换页重建窗执行（摘旧控制器回调防中间态→close→新建路径→frame 记忆复位→makeKeyAndOrderFront；新窗直渲最终页无闪烁） | — |
| `showSettingsWindow(preservingFrame:)` | app · 控制器方法 | 显示设置窗的 frame 保持参数形态（重建路径传旧窗 frame 不跳位；默认 nil 走居中——菜单/reopen/静默入口零语义变化） | — |
| `cancelPendingCompositorRequests` | app · 控制器方法 | 窗重建前挂起合成请求清空（栅格化定时与 settle 剔除 perform 一并取消——防 NSObject perform 延长旧控制器生命周期） | — |
| `prewarmOffscreen(preservingFrame:)` | app · 控制器方法 | F3.1 热切换预渲（新窗 offscreen：frame 复位+v3 首帧栅格置位+整窗强渲——预渲后上屏瞬时呈现已渲内容） | — |
| `makeSettingsWindowController()` | app · main.swift 方法 | 设置窗控制器构造段（快照+Actions 装配+回调接线，不含挂主属性与上屏——ensure 复用路径与热切换预建路径共用） | — |
| `fallbackCloseAndRebuild(preservingFrame:)` | app · main.swift 方法 | 关后建保底路径（热切换预建异常形态退回——不卡死） | — |
| `airLaneSettingsPageWillChange` | Notification.Name | TAB 切页通知（AirLaneSettingsView.selectCategory 投递、AirLaneSettingsWindowController 消费复位栅格化——视图层到控制器层的切页复位通道，settle 通知的对偶事件） | — |
| `TransferListenFailureKind` | app · main.swift enum | 传输监听终态失败分类（portsBusy/receiverFailed 二形判据）：菜单短文案与设置页处置指引按类派生键，banner 触发点按 listenerState 对全耗尽常量判定归类（实施批评审 P2-1） | — |
| `HTTPTransferServer.allListenPortsUnavailableState` | app · 常量 | 全候选耗尽终态的 listenerState 单源值：main 侧终态失败二形分类的判定锚（与散串比对防漂移，实施批评审 P1 配套） | — |
| `establishOutboundIdentity()` | app · main.swift 方法 | 出站身份支后台化收口（getP12Data 后 loadCredential 经 Task.detached 跑并发执行器、凭据/指纹回 MainActor 接线——主线程证书 XPC 零占用的单一入口，restartNetworkingStack 三调用点共用） | — |
| `AirLaneSettingsFlatBackdropView` | app · UI 私有视图 | 特效关态纯色窗底层（draw 解析 windowBackgroundColor 动态色，非 26 分支与毛玻璃同位互斥显隐——跨窗采样零成本） | — |
| `AirLaneSettingsGlassContainer.applyVisualEffectsMaterial(effectsEnabled:debugForceFlat:)` | app · UI 容器方法 | 窗底材质随特效开关重估（开态毛玻璃/关态纯色互斥显隐；控制器 configureWindowBackgroundBlurIfNeeded 收口，开窗与快照订阅两入口共用） | — |

## Intel 可用性批 debug 判别键（非用户面）

（二轮深查定案配套：默认 false 零行为差；Intel 复测仍卡时的三形态交叉定位——A 仅 forceRasterize 开＝卡顿消失则栅格化位图缓存关键（件 1 有效面）；B 仅 forceFlat 开＝卡顿消失则毛玻璃跨窗采样关键（件 2 有效面）；C 两键同开仍卡＝残留面另查。写法：`defaults write <bundle-id> <键> -bool true`）

| 键 | 语义 |
|---|---|
| `airlane.debug.rasterize.forceEnabled` | 栅格化判别键：SettingsEntranceRasterizationPolicy.targetRasterization 注入位恒 true（无视事件与特效开关） |
| `airlane.debug.windowMaterial.forceFlat` | 窗材质判别键：AirLaneSettingsGlassContainer 强制纯平窗底（跳过毛玻璃） |

## 1.1 Mac 域批命名（批次呈现与紧凑 HUD）

1.1 Mac 域批（发送进度可见化+紧凑 HUD 胶囊）新增命名，全部为技术
标识（英文直白），无航空隐喻词。

| 名称 | 类别 | 中文说明 | 航空隐喻 |
|---|---|---|---|
| `OutboundBatchPresenter` | app · UI/OutboundBatchPresenter 类 | 出站批次呈现生命周期 presenter（拖放与菜单发起两入口共管道）：单槽批次句柄（批代 token/会话集/接受位）、8 秒宽限后台化与 120 秒安全网计时器、接受/取消回调接线、聚合进度相位守卫刷新与收尾三态呈现——批次归属按批代 token 判据（source 不作判据） | — |
| `FloatingBatchProgressSurface` | app · UI 协议 | 悬浮批次进度呈现载体协议（成员与载体公共 API 同名同签）：presenter 经协议驱动载体不绑定类型，现役载体为 TransferHUDWindow，DropZoneWindow 保留 conformance 供换附 | — |
| `OutboundBatchPresenterHost` | app · UI 协议 | presenter 的宿主接线面（批次聚合输入对账/会话归属查询/批内取消通道/回调注册/菜单联动与控制台兜底），AppDelegate 实现供自测注入替身 | — |
| `OutgoingMenuBatchStart` | app · main.swift 枚举 | 菜单发起入口的悬浮批次起批结果（notPresented 窗已开不弹/rejected 单槽被拒/presented(scope) 已起批），scopeForSendPipeline 给发送管道取批代 token | — |
| `TransferHUDWindow` | app · UI/TransferHUDWindow 类 | 传输进度紧凑 HUD 胶囊（音量 HUD 式非激活 NSPanel，280×72）：出站批次经 FloatingBatchProgressSurface 协议驱动、接收会话经专属接口驱动（宽限/终态自隐独立路径），全胶囊热区可点收起、预览期呈现抑制 | — |
| `FloatingPanelAnchoring` | app · UI 共享件枚举 | 悬浮面板锚定几何单源（clamp/屏幕判定/锚点解析）：dropZone 大窗与 HUD 胶囊同锚同钳，落放切换不跳位 | — |
| `TransferHUDCapsuleBackdropKind` | app · UI 材质判定枚举 | HUD 胶囊底形态纯函数判定：特效关态纯色退化（flat）、开态毛玻璃按外观深浅取材（hudWindow/menu） | — |
| `beginBatch(_:)` / `finishBatch(_:)` | app · presenter 生命周期 | 起批（登记句柄/落初始相位/起双计时器，返回批代 token，批次进行中返回 nil＝单槽拒绝）与收尾（计时器收口/句柄清空/三态呈现+控制台兜底） | — |
| `ingestOutgoingTransferEvent(_:isNewTransfer:)` | app · presenter 事件桥 | 事件桥成员收集：批次进行期间新出站会话按批代 token 归属入批并重算聚合进度，批外会话（token 为 nil）不入 | — |
| `showIncomingTransferStarted(_:under:)` / `showIncomingCompletion(success:message:under:)` | app · HUD 接收会话接口 | 接收会话呈现开始（宽限计时起点，每会话一个）与终态（恒 re-show+成功 1.2 秒/失败 3 秒自隐）——接收 grace 独立路径，与发送批次件互不复用 | — |
| `dismissDropZonePreview()` / `restoreDropZonePreviewReadiness()` | app · main.swift 收口 | 拖放预览退场统一收口（大窗退场后兑现被抑制的 HUD 待呈现）与预览就绪复位（清残留传输进行位，无批次驱动的落放收尾路径归位干净预览态） | — |
| `notifyOutboundBatchBusy()` | app · main.swift 通知 helper | 批次重入拒绝通知（单槽载体=单批）：批次进行期间任一入口再发起被拒，「已在发送中」提示走传输结果分类门控 | — |

## 鸿蒙域首批命名（HarmonyOS PoC）

工程与身份（技术标识，英文直白）：

| 名称 | 类别 | 语义 |
|---|---|---|
| `harmonyos/` | 工程目录 | 鸿蒙端独立工程（单 HAP Stage 模型），不碰 macos/windows |
| `com.believems.hmos.airlane` | bundleName | 应用包名（BOSS 定档，开发者反域前缀）；AGC APP ID 6917624980057098645 |
| `PocLog` / `PocText` | PoC 基础 | 自检台日志环 / UTF-8 编解码薄层 |
| `PocDeviceInfo` / `PocPeerRegistry` / `PocMulticast` | 发现域 | LocalSend 设备信息 DTO / 对端注册表 / 组播 announce+监听 |
| `PocIdentity` / `PocFingerprint` | 身份域 | 预置自签证书加载 / 证书 DER SHA-256 指纹 |
| `PocTlsServer` / `PocTlsClient` / `PocHttpCompare` | 传输域 | TLS 双向服务端 / 出站指纹自比客户端 / http 模块对照通道 |
| `PocTransferMachine` / `PocStaging` / `PocPlainHttpServer` | 传输域 | 9 态状态机 / staging 落盘 / 53319 明文 TCP 最小服务 |
| `PocDiscovery` | PoC 页 | 发现+握手自检台（开发验证面，文案不走产品 i18n 键表） |

航空系隐喻沿用组件映射表（塔台=发现、信标=announce、航班=session、
摆渡=transfer、航空执照=identity）；PoC 类名以 `Poc` 前缀标记验证态，
转正式引擎批时按六域模块名（discovery/transfer/identity/security/session/
history）重命名入宪。

## 鸿蒙域阶段 2 命名（协议引擎）

阶段 2 协议引擎全批命名一次入宪，全部为技术标识（英文直白），无航空
隐喻词。分层铁律：core 零 UI、零设备 API 直依、零 PoC 设施依赖（文件
系统/摘要/存储/时钟经注入接口）；policy 为策略注入接口层；netstack 为
设备 API 薄壳集成层（逻辑下沉 core）。PoC 转正按六域模块名落位（兑现
首批命名的重命名条款）。

### 目录与分层

| 名称 | 类别 | 语义 |
|---|---|---|
| `core/` | 逻辑层根目录 | 协议引擎逻辑层（宿主机 hypium 单测可验） |
| `core/discovery/` | 发现域目录 | 设备信息模型与对端注册表 |
| `core/transfer/` | 传输域目录 | 协议消息 DTO/staging 编排/出站队列 |
| `core/identity/` | 身份域目录 | 指纹计算与身份供给契约 |
| `core/security/` | 安全域目录 | 门卫四档/PIN 接收门/发送侧 PIN 记忆 |
| `core/session/` | 会话域目录 | 传输状态机/重试规格/事件总线 |
| `core/history/` | 历史域目录 | 每方向限额剪枝纯函数 |
| `policy/` | 策略注入层目录 | 接收策略注入接口（实现方=UI 装配批） |
| `netstack/` | 集成层目录 | 设备 API 薄壳（组播/TLS 路由/出站/证书持久化/设备环境） |

### core/Text 与发现域（core/discovery）

| 名称 | 类别 | 语义 |
|---|---|---|
| `Text` | core 模块 | UTF-8 编解码纯函数层（字节/文本转换单源，纯 ArkTS 零依赖——host 单测运行时 util 编解码为桩，纯函数形态保证宿主机可验） |
| `encodeUtf8` / `decodeUtf8` | core 纯函数 | 字符串→UTF-8 字节 / UTF-8 字节→字符串（WHATWG 语义：代理对合成补充平面码点，孤立代理项/非法字节 U+FFFD 容错） |
| `DeviceInfo` | core 接口 | LocalSend v2.2 设备信息对象（register/announce 通用，字段集=protocol.md，零私有扩展） |
| `deviceInfoToJson` / `deviceInfoFromJson` | core 纯函数 | 设备信息 JSON 序列化 / 容错解析（坏包与缺必需字段 null 丢弃，可选字段缺省兜底） |
| `isOwnAnnouncement` | core 纯函数 | 组播自滤判定（指纹 trim+lowercase 容错比对，loopback 开时滤本机 announce） |
| `makeOwnDeviceInfo` | core 纯函数 | 本机设备信息构造（alias/port 调用方注入，协议常量取钉值） |
| `DISCOVERY_PORT` / `MULTICAST_GROUP` | core 常量 | 组播发现口 53317 / 组播组 224.0.0.167（protocol.md 钉值） |
| `TRANSFER_PORT` | core 常量 | 鸿蒙默认传输口 53317（可配置，advertised 权威） |
| `PROTOCOL_VERSION` / `DEVICE_TYPE_MOBILE` / `DEFAULT_PROTOCOL` | core 常量 | 协议版本 '2.2' / 设备类型 'mobile' / 默认传输协议 'https' |
| `PeerRegistry` | core 类 | 对端注册表（指纹键控+lastSeen+信任/收藏位+自滤不入表） |
| `PeerRecord` | core 接口 | 设备表记录（info/address/lastSeenMs/trusted/favorite） |

### 会话域（core/session）

| 名称 | 类别 | 语义 |
|---|---|---|
| `TransferMachine` | core 类 | 9 态传输状态机（三不变量+100ms 节流，PocTransferMachine 转正名） |
| `TransferSessionState` / `TransferFileState` | core 枚举 | 会话 9 态 / 文件级 5 态 |
| `TransferEventKind` | core 枚举 | 会话级事件类（transfer_changed/transfer_progress） |
| `PROGRESS_THROTTLE_MS` / `PROGRESS_FULL` | core 常量 | 进度节流窗 100ms / 满进度 100（传满立即发） |
| `RetrySpec` | core 模块 | 重试规格（retryable 判定+决策超时判定+PIN 弹窗策略） |
| `decisionTimedOut` / `isRetryableFailure` / `retryFailureReason` | core 纯函数 | 入站 awaiting 60s 超时判定 / 失败码可重试矩阵（file_not_found 不可重试）/ 超时 declined 原因单源 |
| `INCOMING_DECISION_TIMEOUT_SECS` | core 常量 | 入站决策超时 60s（超时=declined，原因 decision_timeout） |
| `PinPromptPolicy` | core 枚举 | 会话级 PIN 策略（prompt 单台弹窗重试 / fail_fast 群发直接失败） |
| `EventHub` | core 类 | 引擎事件总线（五事件+heartbeat，全局单调序号单源） |
| `EventKind` / `EngineEvent` | core 枚举/接口 | 引擎事件六类（含 heartbeat）/ 事件载荷（kind/sequence/payload） |
| `HEARTBEAT_PERIOD_SECS` | core 常量 | 心跳周期 10s |
| `acceptsEvent` | core 纯函数 | 消费侧乱序丢弃判定（sequence 严格大于 lastSeen 才收） |

### 传输域（core/transfer）

| 名称 | 类别 | 语义 |
|---|---|---|
| `ProtocolMessages` | core 模块 | prepare-upload 请求/响应 DTO 与 token 生成 |
| `FileMetadata` / `FileMetadataTimes` | core 接口 | 文件元数据（字段集=protocol.md）/ 可选时间戳（modified/accessed） |
| `PrepareUploadRequest` / `PrepareUploadResponse` | core 接口 | 上传协商请求（info+files）/ 响应（sessionId+被接受文件 id→token，部分接收语义） |
| `makeFileMetadata` | core 纯函数 | 文件元数据构造（可选字段缺 null） |
| `generateToken` | core 纯函数 | UUID v4 token 生成（随机源参数化，host 注入确定性假源） |
| `acceptedFileIds` | core 纯函数 | 响应 token 子集提取（发送侧只对有 token 的文件发起 upload） |
| `Staging` | core 类 | staging 落盘编排（.part→fsync→摘要比对→冲突重命名→原子改名，环境注入） |
| `StagingFs` / `StagingDigest` / `StagingEnv` | core 接口 | 文件系统注入面 / 摘要注入面 / 环境聚合（host 假实现与设备真实现同构） |
| `StagingResult` | core 接口 | 落盘结果（finalPath/renamed/sha256Hex/sha256Matched） |
| `makeConflictFreeName` | core 纯函数 | 冲突重命名「stem (N).ext」循环探测 |
| `sha256ExpectationMatches` | core 纯函数 | 摘要期望比对容错单源（null/空期望=无比对，非空双侧 trim+lowercase） |
| `InboundUploadStream` | core 类 | 入站 upload 流式落盘编排（逐块喂 Staging.writeChunk 增量摘要复用，定长完成/超定长/超上限拒收清 .part，settlement 注入回调） |
| `UploadStreamResult` | core 接口 | 流式落盘收尾结果（outcome completed/oversize/error + StagingResult + errorText） |
| `OutboundQueue` | core 类 | 出站队列调度器（K=3 并行窗+取消分档+失败隔离） |
| `OUTBOUND_SESSION_LIMIT` | core 常量 | 出站并发上限 3（macOS OutboundTransferQueue 同值） |
| `OutboundSessionKind` | core 枚举 | 出站会话位态（queued/in_flight） |
| `OutboundSpec` | core 接口 | 出站会话完整载荷（兼重试规格，重试=原 spec 重新入队） |
| `OutboundResult` / `OutboundExecutor` | core 接口 | 会话执行结果 / 协议交互执行器抽象（真实实现=TlsOutboundClient） |
| `CancelOutcome` | core 接口 | 取消分档结果（queued 本地撤销零报文 / inFlight 远端 cancel，二值互斥） |
| `SendBatchSummaryInput` / `SendBatchOutcomeKind` / `summarizeBatch` | core 接口/枚举/纯函数 | 批次汇总输入 / 三态（全成/部分/全败，空输入=全败）/ 汇总判定 |

### 身份域（core/identity）

| 名称 | 类别 | 语义 |
|---|---|---|
| `Fingerprint` | core 模块 | 指纹计算（hex 纯函数+DER 摘要编排+比对容错） |
| `bytesToHex` | core 纯函数 | 字节→小写 hex（PocFingerprint pocBytesToHex 转正名） |
| `fingerprintOfDer` | core 异步纯函数 | DER→SHA-256→hex 编排（摘要器注入，设备调用归 netstack） |
| `DigestSource` | core 接口 | SHA-256 摘要供给面（设备侧=CryptoDigestSource，host=假实现） |
| `fingerprintsMatch` | core 纯函数 | 指纹比对容错单源（双侧 trim+lowercase，空指纹不可判匹配） |
| `IdentitySource` | core 接口/模块 | 身份供给契约（certPem/keyPem/fingerprintHex，出站与监听同一张证书） |

### 安全域（core/security）

| 名称 | 类别 | 语义 |
|---|---|---|
| `AccessPolicy` | core 模块 | 门卫四档决策纯函数 |
| `AccessGate` / `AccessDecision` | core 枚举 | 门卫四档（off/trusted_only/ask/full_access）/ 决策三态（REJECT/AWAIT_DECISION/ALLOW） |
| `evaluateAccess` | core 纯函数 | 四档×信任态决策矩阵 |
| `ReceiverPinGate` | core 模块 | 接收 PIN 门纯函数（三分支） |
| `PinCheckInputs` / `checkReceiverPin` | core 接口/纯函数 | PIN 校验输入 / 三分支判定（关→放行；启用有码→比对；启用码不可得→放行 fail-open 防锁死） |
| `inboundRejectStatus` | core 纯函数 | 入站拒绝判序单源（403 指纹先于 401 PIN 先于门卫，0=放行） |
| `PeerPinMemory` | core 类 | 发送侧按指纹 PIN 记忆（四 API+401 自动作废） |
| `PinStore` | core 接口 | PIN 存储注入面（load/save/delete/listFingerprints，设备侧 asset 实现后置） |

### 历史域（core/history）与策略层（policy）

| 名称 | 类别 | 语义 |
|---|---|---|
| `HistoryPrune` | core 模块 | 每方向限额剪枝纯函数 |
| `HistoryEntryRecord` | core 接口 | 终态历史记录（方向/对端/文件/终态/原因） |
| `pruneRecent` | core 纯函数 | 每方向保留最近 limit 条（方向独立剪枝，输入即终态持久集） |
| `HISTORY_LIMIT_PER_DIRECTION` | core 常量 | 每方向默认限额 500（双端 OutgoingHistoryStore 同值） |
| `IncomingTransferHandler` | policy 接口 | 接收策略注入面（authorize/stagingPath/progress/completed/failed/cancelled 六方法） |
| `IncomingRequest` | policy 接口 | 入站请求载荷（sender/remoteAddress/files/submittedPin） |
| `AuthorizationDecision` / `AuthorizationResult` | policy 枚举/接口 | 授权四态（REJECT/AWAIT_DECISION/ACCEPT/ACCEPT_PARTIAL）/ 授权结果（含接受文件集） |
| `AcceptedFile` / `SavedFileSummary` | policy 接口 | 接受文件（fileId+token）/ 落盘文件摘要（完成回调载荷） |

### 集成层（netstack）

| 名称 | 类别 | 语义 |
|---|---|---|
| `MulticastAnnouncer` | netstack 类 | 组播 announce+监听承载（bind/加组/TTL255/loopback，日志注入回调） |
| `nextAnnounceIntervalMs` | netstack 纯函数 | announce 自适应间隔（无对端 5s/有对端 30s） |
| `HttpWire` | netstack 模块 | HTTP/1.1 报文解析/构造纯函数 |
| `parseHttpRequest` / `buildHttpRequest` / `buildHttpResponse` | netstack 纯函数 | 请求解析（Content-Length 定长收拢，不完整 null）/ 请求拼装 / 响应拼装（Connection: close） |
| `HttpRequestParts` | netstack 接口 | 请求解析结果（method/path/headers 小写键/body） |
| `HttpServerSubset` | netstack 类 | TLSSocketServer 五端点路由（双向认证+指纹提取，PocTlsServer 转正扩展） |
| `V2_API_PREFIX` / `HTTP_BODY_LIMIT_BYTES` | netstack 常量 | 端点前缀 '/api/localsend/v2/' / body 上限 1GiB（超限归 400） |
| `UploadRoute` / `uploadRequestRoute` / `cancelRequestRoute` | netstack 接口/纯函数 | upload 三参路由（sessionId/fileId/token）/ 解析判定 / cancel 会话路由解析 |
| `routePrepareUploadSecurity` / `RouteSecurityInputs` | netstack 纯函数/接口 | prepare-upload 安全门判序（400 解析/超限→403 指纹→401 PIN→0 放行） |
| `awaitFingerprintFailClosed` | netstack 异步纯函数 | 入站指纹就绪等待（await 证书指纹 Promise，超时/失败置空→403 fail-closed；受控 Promise 注入 host 复现竞态） |
| `contentLengthAcceptable` | netstack 纯函数 | Content-Length 合法性守卫（有限非负且不超 body 上限，非法→400 断防 NaN 挂死/无限 body） |
| `isInfoRequestPath` | netstack 纯函数 | GET /info 路由前缀匹配（带 query 的旧发现路由亦命中不 404） |
| `buildPrepareUploadResponse` / `PreparedResponse` | netstack 纯函数/接口 | 授权结果→wire（拒收/空接受集 403，接受 200+token 映射）/ 响应载荷 |
| `buildRegisterResponse` | netstack 纯函数 | register 响应构造（双向：可解析→200+本机 DeviceInfo JSON，不可解析→400；对齐 protocol.md/macOS 母本） |
| `uploadTokenValid` | netstack 纯函数 | token 闸（会话在+文件在接受集+token 匹配） |
| `TlsOutboundClient` | netstack 类 | 出站 TLSSocket 客户端（三请求+E2 指纹自比断连，PocTlsClient 转正扩展） |
| `candidateOutboundPorts` | netstack 纯函数 | 出站候选口序（[advertised,53317,53318,53319] 去重保序，advertised 权威） |
| `prepareUploadPath` | netstack 纯函数 | prepare-upload 路径拼装（?pin= encodeURIComponent） |
| `shouldDisconnectOnFingerprintMismatch` | netstack 纯函数 | E2 单档语义钉死（指纹不匹配必断开，无容忍档） |
| `streamUploadBody` / `UPLOAD_CHUNK_BYTES` | netstack 异步纯函数/常量 | upload body 流式编排（逐块读+送 offset 递进，短读抛错防死循环）/ 分块粒度 1MiB |
| `readFileChunk` | netstack 注入面 | 出站文件分块读取契约（fileId/offset/length→ArrayBuffer，调用方注入真 fs 实现，避免全量读入） |
| `ExchangeOutcome` | netstack 接口 | 出站单请求 TLS 交换结果（ok/指纹自比/状态码/响应文本/超时标记） |
| `IdentityVault` | netstack 类 | asset 身份持久化（沙箱临时文件用后即删，身份恒定防指纹漂移） |
| `CertIssuer` | netstack 接口 | 证书签发注入面（NDK OpenSSL FFI 实现与预置联调形态同归此接口） |
| `DeviceStagingEnv` | netstack 类 | StagingFs/StagingDigest 设备真实现（fileIo/cryptoFramework 薄壳） |
| `CertDigest` | netstack 模块 | DigestSource 的 cryptoFramework 实现+证书 DER 指纹封装 |
| `CryptoDigestSource` / `fingerprintOfEncodingBlob` | netstack 类/异步函数 | createMd('SHA256') 封装 / EncodingBlob→DER→指纹（设备 API 承载） |

备注：
- PocDeviceInfo 转正为 `DeviceInfo`（poc/discovery/PocDeviceInfo.ets 删除，
  六个消费文件改指 core/discovery/DeviceInfo）；PocText 逻辑归 `core/Text`，
  poc/PocText.ets 为兼容壳（`pocEncodeUtf8`/`pocDecodeUtf8` 旧名入口供
  自检台保留件消费，消费归零后删壳）。
- `POC_ALIAS`：自检台设备别名常量（poc 侧局部常量，值 'AirLane-PoC'，
  makeOwnDeviceInfo 注入值；非引擎命名）。
- 两层序号独立：TransferMachine 会话内序号（节流/排序内部用）与 EventHub
  引擎级全局序号各自单源，阶段 2 不交互（接线归 UI 装配批）。
- 执行席逐任务落地后回补被跨模块消费的私有辅助符号（仅当跨模块消费时入宪）。

## 使用规则

1. **品牌层**（README 标题、App 名称、文档封面）：用「AirLane」
2. **代码层**：一律用技术标识（英文直白），隐喻只出现在文档与 UI 文案
3. **动作词零隐喻**：发送/接收/取消/重试/暂停保持直白
4. 新命名先入本宪章再用，禁止临时代号入库

## 技术命名登记（非组件级）

端口域函数/属性/常量与消息键等非组件级命名在此登记（组件级见上表）：

| 命名 | 类型 | 语义 |
|---|---|---|
| `V2Constants.DiscoveryPort` | 协议常量（internal） | LocalSend v2 组播发现固定端口 53317（组播收/发绑定与目标单源） |
| `LocalSendNode.EffectivePort` | 公共属性 | 运行时实际监听 TCP 端口（Running 态非空；意图口 `LocalSendOptions.Port` 的运行时对偶） |
| `AppRuntimeState.AppliedPort` | runtime 快照字段 | 本会话启动时的用户意图口快照（`AppliedMulticastGroup` 同族，needsRestart 判据用） |
| `CandidateListenPorts(options)` | 函数（internal） | TCP 监听备选候选序列（默认口四段链/显式口单候选——Mac `candidateListenPorts` 对偶命名） |
| `CandidateProbePorts(options)` | 函数（internal） | 对端子网探测候选口序（Mac `candidateProbePorts` 对偶命名） |
| `CoreText.PortUnavailableCandidates` | Core 消息条目 | TCP 备选链全耗尽终态消息（候选链清单＋处置指引） |
| `SettingsServerRunningPort` / `SettingsServerRunningPortAlternate` | resw 键 | 设置页服务器状态行实际口展示（备选生效时 Alternate 区分标注） |
| `NetworkStartFailedGuidance` | resw 键 | 启动失败 InfoBar 处置指引（关占用进程/重启/防火墙规则，含 Defender 首次监听授权弹窗属预期说明） |
| `DragDropUacOffGuidance` | resw 键 | UAC 关闭环境拖拽已知限制的应用内引导（发送页顶部/设置页发送节 Warning InfoBar，docs/drag-drop-uac-limitation.md） |
| `TrustedOnlyRejectionNotifier` | 服务 | TrustedOnly 档拒收非信任设备的通知节流器（会话级指纹去重＋Transfers 分类门控） |
| `IsTrustedOnlyRejection` | 函数（public static） | 拒收判据纯函数（Reject 且 TrustedOnly，off/ask 不触发） |
| `RemoveTrustConfirmDialog` | 组件 | 详情页取消信任确认对话框（正文说明 PIN 记忆保留与管理入口） |
| `BalloonTipService` | 服务 | 托盘气泡通知通道（应用通知不可用时的降级链） |
| `PeerPinNotice` | 服务 | 自动链路 PIN 拒收提示（10 分钟窗口节流） |
| `NotificationGate` | 服务 | 通知四分类集中门控（母闸＋子开关纯函数） |
| `OutgoingHistoryStore` | 服务 | 发送历史存储（会话级 JSON、原子写、上限 500 固定；记录点=UseSendTransfer 终态统一处理，批次与单发同点收账；取消终态不入史） |
| `IHistoryEntry` | 接口 | 历史条目通用面（接收文件级/发送会话级两实现的过滤统一输入：DisplayTitle/PeerOrSenderAlias/Path/Preview/Size/GlyphKind/Time） |
| `OutgoingHistoryEntry` / `OutgoingHistoryFile` | 模型 | 发送历史会话条目（对端别名+指纹、文件集、失败短码族、终态时间）与其文件项（协议名+源路径——共享重发的持久化输入） |
| `OutgoingBatchFailure` / `OutgoingBatchOutcome.Failures` | 模型/字段 | 批次失败明细行（displayName/fingerprint/failureCode 三字段，对齐 Mac SendBatchFailure 形态）与终态汇总的全清单扩展 |
| `OutgoingBatchSummaryStore` / `OutgoingBatchSummary` / `OutgoingBatchSummaryRow` | 服务/模型 | 发送页批次汇总呈现存储（会话级单槽：最近一批失败全清单+重试源路径输入；行重试出列、新批次覆盖） |
| `OutgoingBatchSummaryCard` | 组件 | 发送页批次汇总卡（完整失败清单+逐行共享重发——通知正文截断的剩余明细在此全量呈现） |
| `RetryOutgoingTransfer` / `OutgoingRetryResolution` | 服务/联合类型 | 共享重发服务（输入=持久化源路径+对端指纹；源路径重读重建 SendItem，文件缺失/设备离线即失败回执不崩）与解析结果（Ready=对端+重建条目，Failed=回执文案） |
| `DeviceAliasStore` | 服务 | 设备别名表（指纹→本地别名，纯显示层不协议化；JSON 字典形态对齐 FavoriteDeviceStore；含显示名链单源 DisplayName：收藏名优先→本地别名→对端 alias） |
| `DeviceAliasDialog` | 组件 | 设备别名编辑对话框（FavoriteDeviceDialog 单字段编辑形态；编辑态次按钮=清除命名回落对端 alias） |
| `WebSharePinGenerator` | 服务 | Web 分享口令生成器（无歧义字母表 4-16 位；WebSharePinDialog 与启用时自动生成共用） |
| `WebSharePinOffDialog` | 组件 | 关闭 Web 分享口令的二次确认对话框（警示回裸奔，主按钮不聚焦防误触） |
| `AppSettings.WebSharePin` | 设置字段 | Web 分享访问口令（明文持久化——浏览器可输入语义；null=未配置：启用时自动生成落盘、显式关闭清空） |
| `WebShareService.TryAuthorizeToken` | 服务方法 | /t/{token} 路径令牌门（与表单/API 口令同一计数器与锁定窗口；口令关闭恒放行） |
| `TrayFlyoutSendHoldState` | 服务（纯状态机） | 托盘 flyout 发送保持开状态机（发送激活期 sticky 抑制失焦收起；显式收起置 latch 且进度流重发布不冲掉；终态释放尊重 IsPinned 独立位） |
| `TrayFlyoutPanel.RowTailProgress` | 纯函数 | flyout 设备行行尾真进度解析（determinate=Transferring+TotalBytes>0 的 0-100 百分比；Preparing/Waiting/PIN 等待或零字节=indeterminate——与顶部卡 ResolveTransfer 边界同口径） |
| `TransferPresentation.CompletedLabelKey` | 纯函数 | 接收完成标签键单源（剪贴板图片同步会话按来源会话判定取剪贴板口径——与写回编排同判据；零落盘项同口径；文本/通用落盘不变） |

## 托盘恢复修复批命名

托盘恢复修复批（裸二次启动还原主窗＋Explorer 重启托盘重挂）新增命名，
全部为技术标识（英文直白），无航空隐喻词。

| 名称 | 类别 | 中文说明 | 航空隐喻 |
|---|---|---|---|
| `TaskbarCreatedForwarder` | Windows · 转发器类 | TaskbarCreated 广播转发器（应用层隐藏顶层窗代收广播并重投给 Reactor 的 message-only 托盘回调窗——Explorer 重启后托盘重挂的 Reactor 外部 workaround，包本体不动） | — |
| `AppIntegrationIds.WindowRestoreEvent` | 跨进程契约 | 裸二次启动的窗口还原信号（`Local\AirLane.WindowRestore` 命名事件；有参激活仍走命令文件通道，语义不变） | — |
| `ShareTargetActivationBroker.RequestWindowRestore` / `TryConsumeWindowRestore` | 服务方法 | 窗口还原请求的登记与恰好一次消费（壳层激活排水消费后还原前置主窗） | — |

## 托盘 flyout 失焦修复批命名

托盘 flyout 失焦修复批（展示动画后台线程化＋失焦哨补链）新增命名，全部为
技术标识（英文直白），无航空隐喻词。

| 名称 | 类别 | 中文说明 | 航空隐喻 |
|---|---|---|---|
| `TrayFlyoutHost._windowAnimationEpoch` | 私有字段 | HWND 滑行动画代际号（新动画即刻取代在飞旧动画，旧循环下一帧自退——后台线程动画的互斥件） | — |
| `TrayFlyoutActivationWatcher` | Windows · 前台哨类 | 托盘 flyout 的前台哨（EVENT_SYSTEM_FOREGROUND WinEvent 钩：前台落到 flyout 之外任意窗口即经窗口调度器延迟派发失焦回调——AttachThreadInput 抢前台使 active 态冻结于 flyout、WM_ACTIVATE 不再来、WinUI/Reactor 激活事件双双失明，此为点外部收起链的应用层补链；守卫链复用 TrayFlyoutHost.OnDeactivated；单 flyout 单槽、Closed 摘钩幂等） | — |
