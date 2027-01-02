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
| 悬浮胶囊导航栏（鸿蒙） | 廊桥 | `FloatNavBar` |
| 剪贴板/文本互传 | 空邮 | `clipboard` |
| 接收落盘公共目录（系统下载子目录） | 停机坪 | `publicDownload`（网关 `PublicDownloadGateway`） |
| 接收媒体入系统图库（图片/视频） | 机库 | `gallery`（网关 `GallerySaveGateway`） |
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

## 鸿蒙域阶段 3 命名（核心收发）

阶段 3 核心收发全批命名一次入宪，全部为技术标识（英文直白），无航空
隐喻词。三段分层：`runtime/` 装配编排层（逻辑 host 单测可验，零设备
API 直依，依赖全部经注入）、`store/` 与 `netstack/` 设备壳（设备 API
薄壳）、`ui/` 与 `pages/` ArkUI 层（@ObservedV2 MVI：事件→静默
refresh→快照投影）。阶段 2 core/netstack/policy 接口全部消费不重写。

### 目录与分层

| 名称 | 类别 | 语义 |
|---|---|---|
| `runtime/` | 装配编排层目录 | 快照投影/接收出站协调/入史编排/引擎总装配（逻辑 host 可测） |
| `store/` | 持久化壳目录 | relationalStore/preferences/asset 设备侧薄壳 |
| `ui/` | ArkUI 层目录 | 根状态模型与组件族 |
| `ui/theme/` | 视觉 token 目录 | A 稿 §3 色彩/圆角/间距/字体/材质常量层 |
| `ui/components/` | 组件目录 | 设备卡/徽章/进度/覆盖层组件族 |
| `ui/viewmodel/` | 各屏 ViewModel 目录 | dispatch→EngineRuntime/事件→refresh（过滤判定纯函数同目录 host 可测） |

### runtime/ 装配编排层

| 名称 | 类别 | 语义 |
|---|---|---|
| `Snapshot` | runtime 模块 | 快照模型与合并纯函数（活跃传输/设备/历史/设置→AppSnapshot） |
| `AppSnapshot` | runtime 接口 | UI 单请求全量数据面（sequence/peers/activeTransfers/batch/history/settings/runtimeError） |
| `PeerView` | runtime 接口 | 设备视图（fingerprint/alias/noteAlias/deviceModel/deviceType/address/port/online/trusted/favorite/lastSeenMs/manual） |
| `TransferView` | runtime 接口 | 活跃传输视图（sessionId/direction/peerAlias/peerFingerprint/state/sessionProgress/fileCount/files/failureReason） |
| `FileLineView` | runtime 接口 | 文件行视图（fileId/fileName/progress/state） |
| `BatchView` | runtime 接口 | 批次视图（sessionIdList/outcome/succeeded/total） |
| `mergeSnapshot` | runtime 纯函数 | 七输入→AppSnapshot 合并投影 |
| `transferViewFromMachine` | runtime 纯函数 | TransferMachine→TransferView 投影（fileIds 调用方传入：接收侧=IncomingRequest.files[].id、出站侧=OutboundSpec.files[].id） |
| `staleSnapshot` | runtime 纯函数 | 迟到快照丢弃判定（incoming.sequence<=applied.sequence→true 丢弃） |
| `resolvedAlias` | runtime 纯函数 | 别名优先级解析（noteAlias>alias，空回落） |
| `PEER_ONLINE_TIMEOUT_MS` | runtime 常量 | 设备在线判定阈值 90000ms（3×慢 announce 周期；S01 离线沉底判定单源，UI 不自定阈值） |
| `ReceiveCoordinator` | runtime 类 | IncomingTransferHandler 生产实现（门卫授权+拒收事件源+决策流转发+会话登记与懒迁移+未知/终态会话静默容错入史） |
| `ReceiveDeps` | runtime 接口 | 接收协调器注入面（gate/stagingRoot/saveHistory/onEngineEvent） |
| `beginSession` | ReceiveCoordinator 方法 | 机器登记唯一入口（构造 TransferMachine+transition(QUEUED)+addFile 逐项；onSessionEstablished 回调驱动，即时放行与决策完成两路径均经此） |
| `pendingDecision` | ReceiveCoordinator 方法 | 决策流转发（仅转发 decide 零自设超时；60s 决策超时唯一源=服务器侧 awaitDecisionOutcome；不构造机器不消费计时锚） |
| `DecisionResolver` | runtime 类型 | 决策桥签名单源（(sessionId, request)=>Promise<AuthorizationResult\|null>，服务器/装配/协调器三处共用） |
| `OutboundCoordinator` | runtime 类 | 出站编排（队列事件引擎级重编号/进度驱动/401 记忆作废+PIN 重试 remember 通道/取消迟到失败映射 cancelled/三态批次/重试与 fileSources 传递/retrySpecs 内存表） |
| `OutboundDeps` | runtime 接口 | 出站协调器注入面（hub/pinMemory/sessionPin/saveHistory/pinPrompt/clock；pinPrompt 返回 {pin, remember}\|null） |
| `SessionPinSlot` | runtime 接口 | 本次 PIN 内存通道构件（hold/resolve/release；remember:false 时承载本次 PIN 随重试会话出站，loadPin 取值临时覆盖优先，settle 即 release；值不落日志/事件/UI 状态/断言文本，终点唯一为出站 ?pin= 拼装） |
| `HistoryRecorder` | runtime 模块 | 终态→历史记录映射纯函数（入史编排单源） |
| `historyEntriesFromOutbound` | runtime 纯函数 | 出站终态→历史记录（每文件一条 outgoing；落点 OutboundCoordinator.ets） |
| `retrySessionFor` | OutboundCoordinator 方法 | 历史失败行重试可达性查询（历史记录无 sessionId：按对端指纹+文件名+失败码匹配 retrySpecs；只读不消费，null=无规格） |
| `historyEntriesFromIncoming` | runtime 纯函数 | 接收完成→历史记录（每文件一条 incoming，peerFingerprint=request.sender.fingerprint） |
| `historyEntriesFromIncomingFailure` | runtime 纯函数 | 接收失败/拒绝/取消→历史记录（文件名取 request.files 逐项） |
| `rejectBubbleEligible` | runtime 纯函数 | 拒收气泡首现判定（seen 集合按 fingerprint 去重，同设备第二次起 false 降级 Toast） |
| `reject:<fingerprint>` | 事件 payload 文法 | 拒收事件（恰两段冒号分隔：前缀+指纹，零 sessionId 段零 PIN 值；RejectBubble 触发链唯一事件源，authorize REJECT 路径每请求恰一次） |
| `EngineRuntime` | runtime 类 | 进程内单例总装配（件注入+事件流接线+history 内存镜像+getSnapshot/dispatch 动作面+心跳；入史先行后摘活跃表，终态瞬间快照无空洞） |
| `EngineParts` | runtime 接口 | 引擎件注入面（identity/announcerStart/serverStart/executor/registry/hub/history/notes/settings/pinStore/sessionPin） |
| `EngineHooks` | runtime 接口 | UI 决策桥（incomingDecide/pinPrompt——半模态/对话框异步面） |
| `RuntimeStatus` | runtime 类型 | 引擎状态（'idle'\|'running'\|'error'；error 携带 runtimeError，组播 bind 失败容错不崩） |
| `retrySessionForHistory` | EngineRuntime 方法 | S02 历史失败行重试钮使能判定源（只读资格判定零副作用，双函数拆分见阶段 4 表；执行面 retryFromHistory） |
| `listPinnedFingerprints` | EngineRuntime 方法 | 已记住 PIN 对端指纹全集（S03 信任行右值/S09 记忆组/S08 已记住态判定源；值不暴露） |

### store/ 持久化壳

| 名称 | 类别 | 语义 |
|---|---|---|
| `StoreSchema` | store 模块 | 建表 DDL/列名/行↔记录映射纯函数 |
| `HistoryStore` | store 类 | RDB 传输历史（insertEntries/queryRecent/deleteEntries；insert 后每方向 pruneRecent 剪枝；rdb=null 内存形态） |
| `deleteEntries` | HistoryStore 方法 | 方向化清空（仅清当前方向不动另一方向；S02 清空钮/dispatch.clearHistory 消费） |
| `PeerStore` | store 类 | RDB 设备表（备注名/信任/收藏/手动设备持久面） |
| `SettingsStore` | store 类 | preferences 设置快照（门卫档/通知开关/别名/语言；prefs=null 内存态返回默认） |
| `AssetPinStore` | store 类 | asset PIN 存储（PinStore 四 API 同步契约以内存缓存承载+preload 预载；缓存为消费真值面，asset 为持久面） |
| `PeerNote` | store 接口 | 设备备注持久记录（fingerprint/noteAlias/manual/address/port；manual=true 时 address/port 为手动录入连接参数） |
| `SettingsSnapshot` | store 接口 | 设置快照（gate/notifyRequest/notifyComplete/notifyFail/alias/language＋阶段 4 九可选字段见阶段 4 表） |
| `storeOwnPin` / `loadOwnPin` / `deleteOwnPin` | AssetPinStore 方法 | 本机接收 PIN 独立键写/读/删（异步 asset 面，写后即时同步刷新内存缓存——统一缓存架构不设第二缓存） |
| `peerNoteFromRow` / `peerRowValues` | store 纯函数 | 设备备注行↔记录映射（含 null noteAlias/manual 两态往返） |
| `historyRecordFromRow` / `historyRowValues` | store 纯函数 | 历史记录行↔记录映射（十字段往返+null reason/源路径/文件类型兜底空串） |
| `defaultSettings` / `parseSettings` | store 纯函数 | 默认设置（gate=ASK/三通知 true/alias 回退名「我的鸿蒙设备」/语言跟随系统 zh_CN 兜底）与损坏 JSON 回退默认档解析 |

### netstack/ 三件转正与接线符号

| 名称 | 类别 | 语义 |
|---|---|---|
| `NotifyGateway` | netstack 类 | 通知三场景（接收请求可操作通知/传输结果/常驻「AirLane 运行中」）+requestEnableNotification 授权引导 |
| `LiveViewTracker` | netstack 类 | 实况窗进度/终态卡（PROGRESS 模板+100ms 引擎节流再节流；数据源=EngineRuntime 事件流） |
| `BackgroundTaskGuard` | netstack 类 | DATA_TRANSFER 长时任务起停（首个会话入窗起/全终态止） |
| `decisionResolver` | HttpServerSubset.start 第八参 | AWAIT_DECISION 决策注入（null=纯超时零会话通知形态，自检台兼容） |
| `onSessionEstablished` | HttpServerSubset.start 第九参 | 会话生命周期钩子（即时放行与决策完成双钩同点——服务器会话建立对 handler 的唯一通知口，机器登记链闭合） |
| `INBOUND_SESSION_IDLE_TIMEOUT_SECS` | netstack 常量 | 接受后未 upload 会话空闲回收阈值 300s（超时=failed，reason 'session_idle_timeout'） |
| `inboundSessionExpired` | netstack 纯函数 | 会话空闲过期判定（now-accepted>=300000） |
| `awaitDecisionOutcome` | netstack 异步纯函数 | 决策与超时竞态单源（Promise.race；resolver null/超时先到/reject→null declined 语义，异常不外溢；计时锚=race 起点） |
| `uploadFailureNotice` | netstack 纯函数 | upload 终态通知判定单源（completed+摘要不符→422 sha256_mismatch/oversize→400 upload_oversize/error→500 errorText 透传/符→204 不通知；通知与摘表同点一次性终态收尾） |
| `onUploadProgress` | TlsOutboundClient 构造第七参 | 出站进度回调注入（uploadFile 内 streamUploadBody 的 sendChunk 闭包按累计字节/总长计 percent；null 兼容既有调用点） |
| `noticeScenario` | netstack 纯函数 | 通知场景映射（terminalState×foreground→通知形态） |

### ui/ ArkUI 层

| 名称 | 类别 | 语义 |
|---|---|---|
| `AppViewModel` | ui @ObservedV2 类 | 根状态薄壳（@Trace snapshot/toast/overlay+applySnapshot/showOverlay/dismissOverlay 转发；stale 判定与快照合并落 runtime 纯函数） |
| `Token` | ui/theme 常量层 | 视觉 token（A 稿 §3 色彩 14 token Light/Dark 双值形/五档圆角/4-8vp 栅格/字体层级/页签 48vp/材质五档） |
| `DeviceCard` | ui 组件 | 设备卡（42vp 类型图标底座 mobile 蓝/desktop 紫/tablet 绿+别名+收藏/信任/PIN 徽标组+机型副题+在线圆点+行尾信息钮） |
| `TransferBadge` | ui 组件 | 终态徽章三态（成功绿/失败红/取消灰） |
| `ProgressTrack` | ui 组件 | 线性进度（品牌渐变蓝/400ms 最短动画/不定态 LoadingProgress 形态） |
| `ReceiveConfirmSheet` | ui 组件 | 接收确认半模态（对端卡+文件列表+拒绝/接受双钮；遮罩不可点关、返回=拒绝；零 PIN 输入块——PIN 校验为协议层前置步骤） |
| `PeerPinDialog` | ui 组件 | 对端 PIN 对话框（掩码输入+错误行 shake+「记住」勾选默认开+取消/发送；遮罩点击=取消发送 resolve null） |
| `ConfirmDialog` | ui 组件 | 通用确认对话框（标题/正文/双钮，危险动作红钮） |
| `RenameSheet` | ui 组件 | 改名半模态（本机设备名/对端备注名双场景文案参数，30 字上限；本机名空回退「我的鸿蒙设备」） |
| `DevicePickerSheet` | ui 组件 | 设备选择器半模态（multi 仅在线多选/single 仅受信任单选双模式） |
| `ToastHost` | ui 组件 | 全局 Toast（底部居中 2.3s 消隐） |
| `RejectBubble` | ui 组件 | 拒收气泡（5.2s 消隐+「去信任」动作；消费 reject:<fingerprint> 事件+rejectBubbleEligible 首现判定） |
| `SbCapsule` | ui 组件 | 状态栏胶囊（蓝点脉冲+方向图标+「发送中/接收中 X%」，点击回链 S05/S06；数据源同 LiveViewTracker，无活跃传输不呈现） |
| `AppHost` | ui 装配模块 | EngineRuntime 设备件组装（真实件工厂）+EngineHooks UI 实现（确认卡/PIN 对话框挂起恢复+决策超时 UI 收尾+拒收气泡触发链） |
| `OverlayState` | ui 接口 | 覆盖层挂起态载体（kind=receiveConfirm/peerPin/confirm/rename/picker+bubble/toast 队列） |
| `WANT_ROUTE_KEY` | ui 常量 | Want 回链路由参数键单源（通知/实况窗/卡片点击→onNewWant→导航意图 S05/S06/S02） |

### pages/ 十二屏

| 名称 | 类别 | 语义 |
|---|---|---|
| `Index` | 主容器 | 底部三页签 Tabs（barPosition=Bottom）+Navigation 二级栈宿主（页签切换清栈回根） |
| `HomePage` | S01 | 设备首页（tab=home，默认页签） |
| `HistoryPage` | S02 | 历史（tab=history） |
| `SettingsPage` | S03 | 设置（tab=settings；版本行连点 5 次进开发自检台彩蛋入口） |
| `ComposePage` | S04 | 发送·内容选择 |
| `BatchPage` | S05 | 批次传输 |
| `ReceiveProgressPage` | S06 | 接收进度 |
| `DonePage` | S07 | 完成态 |
| `DeviceDetailPage` | S08 | 设备详情 |
| `PinSettingsPage` | S12 | 设置接收 PIN |
| `TrustManagePage` | S09 | 信任与 PIN 管理 |
| `PocDiscovery` | 自检台 | 承袭（真机验收载体；router 独立页不迁 Navigation） |

### ui/viewmodel/

| 名称 | 类别 | 语义 |
|---|---|---|
| `HomeViewModel` | viewmodel | S01 设备首页（快照投影消费+多选态+手动添加探测） |
| `ComposeViewModel` | viewmodel | S04 发送选择（目标集/内容面板/fileId→URI 映射构造） |
| `BatchViewModel` | viewmodel | S05 批次（逐台状态投影+速度计算纯函数） |
| `ReceiveViewModel` | viewmodel | S06/S07 接收与完成（incoming 投影消费） |
| `HistoryViewModel` | viewmodel | S02 历史（方向/搜索/时间/类型组合过滤消费） |
| `HistoryFilter` | viewmodel 纯函数模块 | 历史过滤判定（无 ArkUI 装饰器，host 可测） |
| `matchesHistoryFilter` | 纯函数 | 组合交集判定单源（搜索词大小写不敏感子串/时间窗按 finishedAtMs/类型按 fileName 扩展名映射单源+clipboard 前缀命中） |
| `HistoryFilter` | viewmodel 接口 | 历史过滤四维条件态（direction/query/timeWindow:'all'\|'today'\|'week'/fileType 六类） |
| `filterHistoryRecords` | 纯函数 | 过滤后记录集（逐条消费判定单源+finishedAtMs 降序） |
| `directionRecordCount` | 纯函数 | 方向内记录数（空态分档源：无记录 vs 过滤无结果） |
| `historyTimeLabel` | 纯函数 | 记录时间标签（当日 HH:mm／跨日 M/D HH:mm，nowMs 注入） |
| `formatHistoryBytes` | 纯函数 | 字节量标签（B/KB/MB/GB 十进位） |
| `pinInputError` | 纯函数 | S12 保存校验单源（4-16 位数字+两次一致；空保存提示走关闭钮；返回错误资源键名，''=可保存） |
| `trustedPeerViews` | 纯函数 | 受信任设备集（S09 受信任组/S03 信任行计数源） |
| `SettingsViewModel` | viewmodel | S03/S12/S09 设置族（设置回读/门卫档/PIN 与信任管理动作） |
| `localeString`/`localeStringFormat` | ui 工具函数 | 命令式取串随应用偏好语言（locale 覆写资源管理器，与 $r 渲染同口径；Toast/拼接文案用） |
| `DeviceDetailViewModel` | viewmodel | S08 设备详情（属性组动作+PIN 记忆两态判定） |
| `pinMemoryState` | 纯函数 | 对端 PIN 记忆两态判定单源（D8：指纹在记忆全集=remembered／否则 unknown；值不暴露） |
| `peerNoteForRename` | 纯函数 | S08 备注名改名构造单源（留空清除恢复对端别名 noteAlias=null；manual/address/port 承袭设备视图） |
| `AppDispatch` | ui 类型 | EngineRuntime dispatch 动作面消费别名（同步动作面+addManualPeer 异步网络动作单独归类） |
| `NavParams` | viewmodel 路由契约模块 | 二级页路由参数契约单源（ComposeNavParam/DeviceDetailNavParam/BatchSessionSeed/BatchNavParam/DoneRetrySeed/DoneNavParam——发起页与目的页共认） |
| `sortedPeerViews` | 纯函数 | S01 排序单源（收藏置顶其余发现序、离线沉底、分区内稳定） |
| `manualPeerInputError` | 纯函数 | D7 手动添加三字段格式校验单源（IPv4 点分四段/端口 1-65535/完整指纹 64 位十六进制，返回错误资源键名，''=全合法） |
| `mimeFromFileName` | 纯函数 | 发送侧扩展名→MIME 映射单源（FileMetadata.fileType 构造，未识别回落 application/octet-stream） |
| `composeCanSend` | 纯函数 | S04 发送使能判定单源（目标非空且内容非空：文件勾选数>0／文本非空） |
| `fileNameFromUri` | 纯函数 | URI 末段取文件名（解码百分号转义） |
| `ComposeFileItem`/`ComposePayload` | viewmodel 接口 | 文件面板条目（勾选态+数据源 URI）/发送载荷构造结果（元数据+fileId→URI 映射+总字节） |
| `progressSpeedBps` | 纯函数 | S05 速度计算单源（进度差×总字节/时间窗秒数；窗<=0 或进度回退→0） |
| `batchActiveState` | 纯函数 | 活跃视图→进行态分支（queued=排队／preparing·transferring·paused=发送中） |
| `batchSummaryFromRows` | 纯函数 | 行集→三态汇总（存在非终态→null；全终态→summarizeBatch） |
| `latestTerminalRecord` | 纯函数 | 历史镜像按指纹+发起时刻取最新出站终态记录（终态投影源） |
| `BatchRow`/`BatchSummary` | viewmodel 接口 | 逐台批次行（会话锚+目标身份+状态+进度+原因+速度）/批次汇总四态数据源 |
| `basenameOf` | 纯函数 | 路径 basename（兼容 '/' 与 '\\' 分隔） |
| `renamedPairsFromSaved` | 纯函数 | Minor5 冲突重命名判定单源（basename(finalPath)≠fileName→原名/终名对） |
| `incomingTerminalFromHistory` | 纯函数 | 历史镜像按指纹+发起时刻取最新入站终态记录（S06 完成/失败路由源） |
| `requestTotalBytes` | 纯函数 | 接收请求文件总字节（速度/总量数据源；null→0） |
| `RenamedPair`/`ReceiveSavedRef` | viewmodel 接口 | 冲突重命名对（原名→终名）/落盘摘要持有器（装配侧 onCompleted 填充携入 S07） |

### 任务 17 收口补录（产品总装与通知/实况窗/长时任务接线）

阶段 3 收口批新增与跨模块消费符号补录，全部为技术标识（英文直白），无航空
隐喻词。三件 PoC 转正名（NotifyGateway/LiveViewTracker/BackgroundTaskGuard）
与 noticeScenario/WANT_ROUTE_KEY/SbCapsule/AppHost 已在上表登记，此处补录
消费点与装配面符号。

| 名称 | 类别 | 语义 |
|---|---|---|
| `ManualPeerOutcome` | runtime 接口 | 手动添加单播 register 探测结果（ok/errorText；异步网络动作返回形，I9） |
| `PinAssetBackend` | store 接口 | asset PIN 持久面注入契约（对端域按指纹存取+全集枚举/本机域独立键；host fake 钉缓存语义） |
| `assetPinBackend` | store 工厂函数 | 设备侧 asset 持久面工厂（AppHost 装配消费，真实 asset API 承载） |
| `ownPin` | AssetPinStore 方法 | 本机接收 PIN 同步缓存读（引擎 pinGate 桥消费真值面，统一缓存架构） |
| `stop` | EngineRuntime 方法 | 运行收尾（心跳周期清除+事件退订，进程存活契约） |
| `setStagingRoot` | EngineRuntime 方法 | 落盘根注入（装配侧供给沙箱绝对路径 filesDir/Download/AirLane，D6 甲） |
| `setRegisterProbe` | EngineRuntime 方法 | 手动添加 register 探测注入（设备侧=TlsOutboundClient.register，E2 自比断连） |
| `receiveHandler` | EngineRuntime 方法 | 接收协调器暴露面（装配侧 serverStart 闭包 handler 委托消费） |
| `outboundHandler` | EngineRuntime 方法 | 出站协调器暴露面（装配侧 onUploadProgress 桥与 readFileChunk 数据源查询消费） |
| `fileSourcesOf` | OutboundCoordinator 方法 | 出站 readFileChunk 数据源查询（装配侧按会话取 fileId→路径映射） |
| `PEER_TABLE` / `HISTORY_TABLE` | store 常量 | 设备表/历史表表名（建表 DDL 与行映射共认单源） |
| `CREATE_PEER_TABLE_SQL` / `CREATE_HISTORY_TABLE_SQL` | store 常量 | 建表 DDL（装配侧开库后执行单源） |
| `LocaleText` | ui/theme 模块 | 命令式取串助手模块（localeString/localeStringFormat 承载，随应用偏好语言） |
| `NavIntent` | ui/viewmodel 接口 | 回链导航意图（route 三值 session/receive/history→S05/S06/S02+sessionId；AppViewModel 单槽持呈现态，Index 消费后清除） |
| `requestNavigation` / `consumeNavigation` / `navIntent` | AppViewModel 成员 | 导航意图入槽（后来替换）/消费清除/@Trace 呈现态 |
| `ReceiveNavParam` | AppHost 接口 | S06 路由参数（sessionId/request/savedRef 同一实例持有器——onCompleted 填充携入 S07） |
| `NoticeScenario` | netstack 类型 | 通知形态四值（suppress/completed/failed/cancelled；noticeScenario 返回形） |
| `NOTIFY_ID_PERSISTENT` / `NOTIFY_ID_RESULT` / `NOTIFY_ID_INCOMING` | NotifyGateway 常量 | 通知固定 id 三场景（常驻 9101/结果 9102/接收请求 9103；同 id 重复 publish 原地更新） |
| `LIVE_VIEW_ID` / `LIVE_VIEW_EVENT` / `LIVE_VIEW_KEEP_TIME_S` / `LIVE_VIEW_UPDATE_INTERVAL_MS` / `LIVE_VIEW_PROGRESS_FULL` | LiveViewTracker 常量 | 实况窗固定 id 9001/PROGRESS 事件/归档 60s/再节流窗 1000ms（PoC 定值承袭）/满进度 100 |
| `bootstrap` / `dispatch` / `onReady` / `isReady` | AppHost 方法 | 装配启动（后台执行不阻塞首帧）/引擎动作面供给/就绪回调注册/就绪态查询 |
| `setForeground` / `handleWantRoute` | AppHost 方法 | 前后台桥（EntryAbility 供给，覆盖层恢复+实况窗启动判定）/Want 回链分发（decision 动作钮决策+route 导航意图） |
| `decideIncoming` / `promptPin` | AppHost 方法 | EngineHooks UI 桥实现（确认卡/PIN 对话框挂起恢复；自检台走查经此真实桥注入） |
| `engineHub` / `isTrusted` / `receiveNavParam` / `dispose` | AppHost 方法 | 引擎事件总线供给（自检台真实事件链注入）/信任位查询/S06 路由参数供给/运行收尾 |

## 鸿蒙域阶段 4 命名（功能补齐）

阶段 4 功能补齐全批命名一次入宪，全部为技术标识（英文直白），无航空
隐喻词。三段分层承袭（runtime 装配逻辑 host 可测/store 与 netstack 设备壳/
ui 与 pages ArkUI 层）；新功能域沿同构分层落地：剪贴板判定/抑制门/Web
访问控制/截图规则/QR 矩阵=runtime 纯函数，pasteboard/photoAccessHelper/
TCPSocketServer/picker/want=netstack 设备壳，屏与组件=pages/ui。PoC 转正件
语义承袭（判定集/抑制窗/新鲜度窗/双通道解析），演示物随转正删除。

### runtime/ 新件

| 名称 | 类别 | 语义 |
|---|---|---|
| `ClipboardRules` | runtime 模块 | 剪贴板负载判定纯函数（PocClipboardRules 转正名，判定集/globMatch/64MB 语义承袭） |
| `isClipboardTextPayload` | runtime 纯函数 | 文本负载判定（text/plain+clipboard.txt 或 10-13 位纯数字名.txt+≤64MB+大小写不敏感；整会话单文件门槛由写回编排消费） |
| `isClipboardImagePayload` | runtime 纯函数 | 图片负载判定（四形态命名+MIME 与扩展名匹配+≤64MB+大小写不敏感） |
| `globMatch` | runtime 纯函数 | glob 整文件名匹配（`*` 任意/`?` 单字符，大小写不敏感，锚定整名；截图排除规则共用） |
| `CLIPBOARD_MAX_BYTES` | runtime 常量 | 剪贴板负载 64MB 字节上限 67108864（双端同值，判定与预检共用） |
| `ClipboardGate` | runtime 模块 | 剪贴板抑制门与双向去重窗（注入时钟，host 可测） |
| `ClipboardDedupGate` | runtime 类 | 写回抑制+内容键去重门（recordWrite 写回开始即记抑制窗与内容键窗；suppressionActive/duplicateOfRecentWrite 查询；内容键=文本本体或图片 sha256Hex 摘要免读文件） |
| `CLIPBOARD_SUPPRESS_WINDOW_MS` | runtime 常量 | 自身写回 update 回调抑制窗 500ms（写回全程标志+写后时间窗） |
| `CLIPBOARD_DEDUP_WINDOW_MS` | runtime 常量 | 双向内容去重窗 3000ms（同内容键窗内不二次写回，防回环） |
| `ClipboardSync` | runtime 模块 | 剪贴板收向写回编排+设备接口+发向导入动作面 |
| `ClipboardFace` | runtime 接口 | 剪贴板设备接口（readTextByUser/importImageToPngFile/writeText/writeImageFile；netstack/ClipboardPort 实现，64MB 预检在实现侧） |
| `ClipboardTextImport` | runtime 接口 | 文本粘贴导入结果（ok/text/byteLength/rejectReason） |
| `ClipboardImageImport` | runtime 接口 | 图片粘贴导入结果（ok/path/size/width/height/rejectReason；path=PNG 临时文件沙箱路径） |
| `clipboardWritebackPlan` | runtime 纯函数 | 收向写回四门槛判定（整会话单文件+判定集命中+发送方指纹===配对目标+类型开关；全过才非 null） |
| `ClipboardWritebackPlan` | runtime 接口 | 收向写回计划（kind 类型/path 落盘终路径/contentKey 去重键/previewText 预览；文本内容键与预览读侧填，图片键=saved sha256Hex） |
| `ReceiveDeps.clipboardSink` | runtime 接口扩展字段 | 剪贴板收向写回钩子（可选+可 null 双兜底；onCompleted 入史编排后 fire-and-forget 调用异常吞，null=零行为兼容既有语义） |
| `setClipboardTextReader` | EngineRuntime 注入面 | 剪贴板文本内容读取器注入（装配侧供给沙箱文件读取；未注入文本写回容错跳过，runtime 零设备 API 直依） |
| `settings()` / `stagingRoot()` / `clipboardSuppressionActive()` | EngineRuntime 只读查询 | 设置内存真值面查询（装配侧闭包读现势——截图排除规则即时生效）/落盘根现势查询（授权目录激活切换后装配侧同步可见）/剪贴板抑制窗查询（onUpdate 路由仅抑制记账消费；3 秒回环去重单源在收向 Coordinator 不在监听侧） |
| `DownloadDirPickOutcome` | runtime 接口 | 授权目录选取结果（ok=选取且激活成功/uri=选取 URI，取消/不可用空串） |
| `DownloadDirState` | runtime 接口 | 授权目录激活态同步查询（uri=设置现势/active=引擎内激活结果标志；S03 行右值数据源，不进 AppSnapshot） |
| `ClipboardWritebackOutcome` | runtime 接口 | 写回结果（written/kind:'text'\|'image'） |
| `ClipboardSyncCoordinator` | runtime 类 | 收向写回编排（plan 判定→去重查重→port 写回包 gate.recordWrite→事件；port null/异常容错不炸接收链） |
| `WebShareLogic` | runtime 模块 | Web 分享访问控制（令牌/口令/锁定）+路由+页面渲染纯逻辑 |
| `WEB_SHARE_PORT` | runtime 常量 | Web 分享明文 HTTP 固定口 53319（不配置） |
| `WEB_PIN_MAX_ATTEMPTS` | runtime 常量 | 错口令/错令牌同计数上限 3（母本同值） |
| `WEB_PIN_LOCKOUT_MS` | runtime 常量 | 错 3 锁定窗 60000ms（锁内一律 429 含正确口令，到期复位） |
| `WEB_TOKEN_LENGTH` | runtime 常量 | Web 令牌长度 8（B 稿钉值；macOS 母本默认 6，差异如实） |
| `WEB_PIN_ALPHABET` | runtime 常量 | 无歧义字符集（去除 I/l/O/0/1 等易混字符，母本同表） |
| `WEB_SESSION_PREFIX` | runtime 常量 | Web 会话 id 前缀 'web-' 单源（服务器会话簿生成与 AppHost 决策导航判别共用，零魔串漂移） |
| `generateWebShareToken` | runtime 纯函数 | 8 位令牌逐字符取样（随机源注入，host 确定性可测） |
| `webPinAttempt` | runtime 纯函数 | 口令/令牌门判定（锁定窗内 429；口令关恒放行清计数；错/缺计数达 3 锁 60s 回 401；对清计数放行——错令牌与错口令同一计数器） |
| `webPeerFingerprint` | runtime 纯函数 | Web 合成对端指纹（SHA-256(`"<ip>\|<ua>"`) 大写十六进制，摘要函数注入，母本同形态） |
| `webRouteOf` | runtime 纯函数 | Web 路由判定（index/tokenIndex/prepareUpload/upload/download 五路由；方法不符/未知路径/多段 token→null 404） |
| `renderWebSharePageHtml` | runtime 纯函数 | 分享页单页 HTML 渲染（上传表单+下载列表+口令输入 maxlength=16；全部内插值经 escapeWebText，零外部资源引用） |
| `WebShareFileView` | runtime 接口 | 下载列表文件视图（fileId/fileName/size） |
| `escapeWebText` | runtime 纯函数 | JS 字面量与 HTML 双上下文转义（<>&"' 五字符 \x3C 形态封死脚本闭合） |
| `WebPinDecision` | runtime 接口 | 口令门判定结果（allowed 放行主面/statusCode 响应码映射：0=纯函数放行哨兵非 HTTP 语义、401 错、429 锁定） |
| `WebPinAttemptState` | runtime 接口 | 逐地址口令尝试簿记值（count 错误计数/lockedUntilMs 锁定窗终点；webPinAttempt 计数 Map 值形） |
| `clampWebPinInput` | runtime 纯函数 | 口令输入长度钳 4-16（超 16 截断；不足 4 原样返回由调用方拒，母本同口径） |
| `WebSharePageInput` | runtime 接口 | 分享页渲染输入（files 下载列表/pinRequired 口令开关/sessionId 页面会话/peerAlias 对端别名） |
| `WebRoute` | runtime 类型 | 五路由判别联合（ArkTS 具名接口承载：WebIndexRoute/WebTokenIndexRoute/WebPrepareUploadRoute/WebUploadRoute/WebDownloadRoute，kind 判别+逐路由参数） |
| `WebIndexRoute` / `WebTokenIndexRoute` / `WebPrepareUploadRoute` / `WebUploadRoute` / `WebDownloadRoute` | runtime 接口 | WebRoute 五路由变体（index/tokenIndex 携 token/prepareUpload/upload 携 sessionId+fileId+token/download 携 sessionId+fileId） |
| `ScreenshotRules` | runtime 模块 | 截图候选/排除规则/发送目标判定纯函数 |
| `SCREENSHOT_FRESH_WINDOW_MS` | runtime 常量 | 截图新鲜度窗 60000ms（date_added 距 now 闭区间 [0,60000]） |
| `isScreenshotCandidate` | runtime 纯函数 | 截图候选判定（DISPLAY_NAME screenshot 前缀大小写不敏感+新鲜度窗；缺失 date_added 以 0 计=不新鲜） |
| `matchesExcludeRules` | runtime 纯函数 | 排除规则命中判定（globMatch 任一命中；零规则=false 全发） |
| `addExcludeRule` / `removeExcludeRule` | runtime 纯函数 | 规则表增删（空串/重复拒绝；不存在 no-op；返回原序新数组） |
| `screenshotSendTarget` | runtime 纯函数 | 自动发送目标解析（watch 开+目标指纹非空+在表且 trusted 且 online→PeerView；任一不满足 null，broadcast 天然排除） |
| `SettingsSnapshot` 九新字段 | runtime 接口扩展 | `clipboardTextSync`/`clipboardImageSync`/`clipboardTarget`/`screenshotWatch`/`screenshotTarget`/`screenshotRules`/`webShare`/`webShareToken`/`downloadDirUri`（一律可选，消费侧 ?? 兜底默认档/''/[]，生产构造面产出完整字段；clipboardTarget=收向写回配对对端指纹，''=未选择写回自动化不生效；webShareToken ''=口令关、非空=口令开链接携 /t/<token>，日志一律脱敏 /t/<redacted>；downloadDirUri ''=沙箱兜底） |

### core/ 扩展与 store/ 件

| 名称 | 类别 | 语义 |
|---|---|---|
| `HistoryEntryRecord.sourcePath` | core 接口扩展字段 | 源路径（收向=SavedFileSummary.finalPath；发向=fileSources[fileId] 源 URI/沙箱路径；''=不可得；可选，NULL/undefined 读回映射 ''） |
| `HistoryEntryRecord.fileType` | core 接口扩展字段 | 文件类型（透传 FileMetadata.fileType，发向重试规格重建消费；''=未知；可选） |
| `FormCardStore` | store 类 | 卡片数据持久面（preferences 文件跨进程可读；主进程关键事件写+FormAbility 读） |
| `FormCardData` | store 接口 | 卡片数据载荷（在线设备数/最近传输摘要/速发目标等卡片呈现键） |
| `DeviceQuick` | store 接口 | 卡片速发目标设备项（指纹+别名） |
| `formCardDataOf` | store 纯函数 | 引擎快照→卡片数据投影（在线计数=online 数/速发=收藏置顶在线前 3 截断+resolvedAlias/recent=history 最新两条「fileName·别名·终态」摘要；终态标签经注入解析器随应用偏好语言，缺省原始终态码；AppHost 消费 host 可测） |
| `parseFormCardData` / `zeroFormCardData` | store 纯函数 | 卡片数据损坏恢复解析（null/坏 JSON/非对象→零值，合法部分覆盖）/零值形态构造（在线数 0/摘要空串/速发三空） |
| `FORM_CARD_STORE_NAME` | store 常量 | 卡片 preferences 库名单源（'airlane_form_card'，主进程写+卡片进程读跨进程共认） |
| `historyColumnsToAdd` | store 纯函数 | 历史表列迁移清单（已含列排除；空输入=全量新建返 []；缺列返缺失清单供 ALTER TABLE；迁移零 UPDATE 回填——存量行新列 NULL 读回映射 '' 闭环） |

### netstack/ 新件

| 名称 | 类别 | 语义 |
|---|---|---|
| `ClipboardPort` | netstack 类 | pasteboard 读写设备壳（PocClipboard 转正名，implements ClipboardFace；抑制门由 runtime Coordinator 包调用，本件不做抑制簿记；图片导入 PNG 落临时文件；onUpdate/offUpdate/isWatching 挂载卸载系统 update 回调——装配侧路由仅抑制记账，外部更新零读取零动作） |
| `ScreenshotWatcher` | netstack 类 | 媒体库根订阅+资产查询（PocScreenshotWatcher 转正名；DISPLAY_NAME/新鲜度窗/排除规则读设置快照/READ_IMAGEVIDEO 授权链） |
| `ScreenshotWatchFace` | runtime 接口 | 截图监视设备接口（start/stop/isRunning/setHitListener/setSkipListener） |
| `ScreenshotHit` | runtime 接口 | 截图命中载荷（uri/displayName/size） |
| `WebShareServer` | netstack 类 | 53319 明文 HTTP 服务（PocPlainHttpServer 转正名；页面/上传/下载全路由+upload 流式喂 InboundUploadStream+下载流式长超时+门卫链路回调） |
| `WebShareControlFace` | runtime 接口 | Web 分享启停控制接口（start/stop/isRunning） |
| `WebShareDeps` | netstack 接口 | Web 服务器依赖注入面（settings/recentFiles/authorize/establish/progress/declined/stagingPath/settle/onEvent/sha256Hex/clock/log；log 一律 /t/<redacted> 脱敏） |
| `WebShareSettleOutcome` | netstack 类型 | Web 上传收尾判别联合（completed 携 saved 落盘摘要集／failed 携 reason；AppHost settle 桥按 kind 分流 coordinator.onCompleted/onFailed） |
| `WebShareSettleCompleted` / `WebShareSettleFailed` | netstack 接口 | WebShareSettleOutcome 两变体（kind:'completed' 携 saved:SavedFileSummary[]／kind:'failed' 携 reason:string） |
| `WebShareToggleOutcome` | runtime 接口 | toggleWebShare 启停结果（ok 布尔主面/reason 失败原因透传，成功 reason 空串） |
| `RevealGateway` | netstack 类 | 揭示等价物网关（want 预案三通道：相册定位/打开文件/文件管理器兜底，全失败 unavailable；真机实证校准） |
| `RevealFace` | runtime 接口 | 揭示设备接口（reveal(target)→RevealOutcome） |
| `RevealOutcome` | runtime 类型 | 揭示结果三值（'opened'\|'fellBackToManager'\|'unavailable'） |
| `RevealTarget` | runtime 接口 | 揭示目标（path=历史 sourcePath 或 saved finalPath；fileType=历史 fileType） |
| `DownloadDirGateway` | netstack 类 | 授权目录选取/持久化/重激活（DocumentViewPicker select(FOLDER)+选取即 fileshare.persistPermission 持久授权；activate=fileshare.activatePermission 重启后重激活） |
| `DownloadDirFace` | runtime 接口 | 授权目录设备接口（pick()→URI\|null；activate(uri)→boolean） |
| `ShareOutGateway` | netstack 类 | 发起侧系统分享（PocShareSender 转正名；隐式 Want sendData，真实 URI 入参） |
| `publishPersistent(onlineCount, recentSummary = '')` | NotifyGateway 方法扩展 | 常驻通知最近传输摘要默认参（既有单参调用点零改动保锚） |

### share/ 系统分享域与 form/widget

| 名称 | 类别 | 语义 |
|---|---|---|
| `SharePayload` | share 模块 | 分享载荷三分类+Want 直解纯函数（PocShareRules 转正名） |
| `SharePayloadKind` | share 类型 | 载荷三分类（text/file/mixed 分流） |
| `shareClassify` | share 纯函数 | 载荷分类判定 |
| `shareExtractFromWant` | share 纯函数 | 双通道解析（systemShare.getSharedData 主通道失败回退 want.parameters 直解；stream 单 string/string[] 归一去重） |
| `shareHandoffEligible` | share 纯函数 | 回链资格判定（kind!==EMPTY——空载荷不进 S04 回链，其余三形全过） |
| `SHARE_KEY_STREAM` / `SHARE_KEY_TEXT` / `SHARE_MIME_TEXT` | share 常量 | Want 参数键与文本 MIME 单源 |
| `AIRLANE_SHARE_TEXT` / `AIRLANE_SHARE_URIS` | ui/viewmodel 常量 | 分享回链载荷键单源（ShareReceiveAbility 写入 want.parameters 与 AppHost.handleWantRoute 消费共认，跨 Ability 交接零魔串漂移） |
| `AIRLANE_CARD_TARGET` | ui/viewmodel 常量 | 卡片速发目标键单源（ServiceCard2x4 速发钮 postCardAction 写入 want.parameters 与 AppHost.handleWantRoute 消费共认，route 'compose'+目标指纹→S04 单目标预置） |
| `ShareReceiveAbility` | share Ability | ShareExtensionAbility 接收转正（PocShareReceiver 转正名；onSessionCreate→want 转发主应用回链+授读标志） |
| `ShareLandingPage` | share 页 | 分享面板内落地页（PocShareLanding 转正名） |
| `FormAbility` | form Ability | 卡片提供方（PocFormAbility 转正名；数据读 FormCardStore 持久面；formIdList 同进程登记簿读面+pushToAll 向已登记卡片推数据——AppHost 主进程推送消费，跨进程空表退化 30 分钟基频） |
| `ServiceCard2x2` / `ServiceCard2x4` | widget 页 | 服务卡片两规格（PocCard2x2/PocCard2x4 转正名；2×4 主卡+2×2 上架必含；数据全部来自引擎快照持久面） |

### ui/ 与 pages/ 新件

| 名称 | 类别 | 语义 |
|---|---|---|
| `QrMatrix` | ui/viewmodel 模块 | QR 裸矩阵纯函数（PocQr 转正名；@ohos/qr-code-generator 存量依赖） |
| `qrMatrixOf` | ui/viewmodel 纯函数 | 文本→QR 裸矩阵（encodeText Ecc.MEDIUM 版本自适应，size/modules 布尔矩阵） |
| `QrCodeCard` | ui 组件 | QR Canvas 矩阵渲染卡（168vp） |
| `InAppNoticeCard` | ui 组件 | 应用内通知卡（5.7 形态，logo+标题+副题+动作钮，FIFO 单卡 4.6s 消隐；前台呈现，后台同语义走系统通知） |
| `NoticeItem` | ui 接口 | 应用内通知队列项（title 资源键/body 摘要串/route 动作路由，route null=纯告知；payload 零 PIN 零内容） |
| `noticeQueue` / `enqueueNotice` / `dequeueNotice` | AppViewModel 成员 | 应用内通知卡 FIFO 队列 @Trace 呈现态/入队尾/出队首（队首由 InAppNoticeCard 单卡呈现消隐后出队） |
| `NOTICE_DURATION_MS` | ui/theme 常量 | 应用内通知卡消隐 4600ms（A 稿 5.7，与 TOAST_DURATION_MS/REJECT_BUBBLE_DURATION_MS 同族） |
| `BREAKPOINT_MD` / `BREAKPOINT_LG` | ui/theme 常量 | 一多断点阈值单源（600/840vp，A 稿 §9 官方 sm/md/lg 同值；Index 窗口宽度直译三分支消费，零第二映射源） |
| `FLOW_MAX_WIDTH` | ui/theme 常量 | 全屏流（S04/S05/S06/S07）md/lg 居中内容列限宽 600vp（操作流单列卡片不并排） |
| `SIDE_BAR_WIDTH` | ui/theme 常量 | lg 侧边页签竖列导航宽度 96vp（TabBarStyle.SIDEBAR） |
| `debugBreakpoint` | AppViewModel 成员 | 自检台断点注入面（''=跟随窗口断点；sm/md/lg 覆写 Index 生效断点供 emulator 三态走查；want route 'breakpoint'+bp 参数同注入） |
| `splitMode` / `splitFilters` / `paneMode` | pages 页面参数 | md/lg 分栏消费面（HomePage 左主栏选中行高亮联动/HistoryPage 左列表右筛选常驻栏/DeviceDetailPage 右栏呈现隐藏返回钮收顶距；默认 false sm 基线零变化） |
| `DoneClipboardInfo` | ui/viewmodel 接口 | S07 剪贴板完成态载荷（kind:'text'\|'image'/previewText 文本预览截断本体图片空） |
| `DoneNavParam.clipboard` | ui/viewmodel 接口扩展字段 | S07 剪贴板完成态可选字段（可选+可 null 双兜底，收向写回发生携 kind+预览，发向 null/缺省，消费 ?? null；存量构造零改动） |
| `clipboardWritebackOfPath` | AppHost 方法 | 剪贴板完成态按落盘终路径查询（写回事件按 kind FIFO 匹配 plan 落盘路径簿记，文本同步限长读预览；S07 终态构造与 DonePage 快照重读共用单源） |
| `ComposePreset` | ui/viewmodel 接口 | S04 预置载荷（分享回链文件分支预选/文本分支预填/剪贴板导入态） |
| `ShareHandoff` | ui/viewmodel 接口 | 分享回链交接载荷（want 转发→主 Ability 路由） |
| `ComposeViewModel.importedText` / `importedImage` / `importClipboard` / `clipboardPayload` | ui/viewmodel 剪贴板面 | S04 剪贴板导入态（文本/图片互斥单文件负载）/粘贴导入动作转发（dispatch 动作面消费，失败返回 rejectReason 供 Toast）/发送载荷构造（文本 fs 写 cacheDir 临时文件+preview 填本体；图片导入 PNG path 数据源不填 preview） |
| `clipboardTextPayload` / `clipboardImagePayload` | ui/viewmodel 纯函数 | 剪贴板发送负载构造（clipboard.txt/text/plain/preview=文本本体；clipboard.png/image/png/preview 不填；fileSources 指向数据源路径） |
| `ComposeClipboardSeed` | ui/viewmodel 接口 | S04 剪贴板导入态预览注入载荷（假导入态种子仅存自检台域，产品路径恒 null） |
| `RulesPage` | pages S10 | 截图排除规则屏 |
| `WebSharePage` | pages S11 | Web 分享屏（链接卡/口令开关/下载列表呈现） |
| `WebShareViewModel` | ui/viewmodel 模块 | S11 Web 分享链接构造纯函数（host 单测直测） |
| `webShareLink` | ui/viewmodel 纯函数 | 分享链接两形态（token 空=裸 http://<ip>:53319／非空=携 /t/<token>；令牌 8 位 WEB_TOKEN_LENGTH B 稿钉值，macOS 母本默认 6 位跨端差异如实） |

### EngineRuntime 新件面与动作面

| 名称 | 类别 | 语义 |
|---|---|---|
| `EngineParts.clipboard` / `screenshot` / `webShare` / `reveal` / `downloadDir` | 件注入面扩展 | 五可选件（可选+可 null 双兜底，引擎消费 ?? null；存量 fake 构造零改动） |
| `importClipboardText` / `importClipboardImage` | EngineRuntime 动作 | 粘贴导入（用户可见交互读取，件 null→clipboard_unavailable；不做静默后台读） |
| `toggleWebShare` | EngineRuntime 动作 | Web 分享启停（开=持久+face.start+口令关自动生成令牌；失败设置回滚；关=stop+持久） |
| `regenerateWebShareToken` | EngineRuntime 动作 | 令牌重生成（旧链接失效+持久+config_changed；口令关态先开后生成） |
| `sendScreenshot` | EngineRuntime 动作 | 截图自动发送（目标门判定→单文件 spec+target 三元组钉值→入队；无目标 drop 事件） |
| `revealHistoryEntry` | EngineRuntime 动作 | 历史行揭示（sourcePath 空/件 null→unavailable） |
| `pickDownloadDir` / `refreshDownloadDirActivation` / `downloadDirState` | EngineRuntime 动作 | 授权目录选取/重启重激活/激活态同步查询（激活失败保持沙箱兜底不静默丢文件） |
| `recordScreenshotExcluded` | EngineRuntime 动作 | 命中排除规则截图入史一笔活动（outgoing/cancelled/screenshot_excluded） |
| `retrySessionForHistory` | EngineRuntime 只读使能面 | 历史失败行重试钮使能判定（渲染期高频消费零副作用：内存 retrySpecs 命中返 sessionId；未命中重建资格全过返 '' 占位=重建可达；任一不过 null；函数体零入队零建会话零事件零落库） |
| `retryFromHistory` | EngineRuntime 执行面 | 历史失败行重试执行（用户点击一次恰一入队：内存命中走 retryOutbound 既有语义；未命中且资格全过经 registry.get 现势重建单文件 spec——在表即建不要求 online，target 三元组=peerRecord.address/info.port/resolvedAlias(peerViews 对位项)；两函数职责永不合并） |
| `webAuthorize` | EngineRuntime 编排 | Web 通道门卫四档编排（coordinator.authorize 评估先行：REJECT 直拒/ACCEPT 直放行零 UI 桥/仅 AWAIT_DECISION 挂 UI 决策桥；不绕过四档直挂确认） |

### 事件 payload 文法（经 EventKind 既有枚举承载，前缀分发）

| 文法 | 语义 |
|---|---|
| `clipboard:written:text\|image` | 剪贴板写回完成（零内容零键值零 PIN） |
| `web:visitor:<ip>:uploaded:<n>` | Web 访客上传完成（令牌本体不入事件，日志脱敏 /t/<redacted>） |
| `screenshot:dropped:no_target` | 截图自动发送目标缺失丢弃 |
| `screenshot:autosent:<sessionid>` | 截图自动发送已入队 |

## 鸿蒙域深色模式命名（外观三档）

深色模式全批命名一次入宪，全部为技术标识（英文直白），无航空隐喻词
（appearance/mode/shell/overlay 均直白技术语义；FlowNavShell 的 Shell 为
容器直白词，同 SbCapsule/ToastHost 家族）。三段分层承袭：AppearanceSetting
类型落 runtime 层、ui 层 re-export（零跨层 import 环）；解析/映射/幂等门
纯函数落 ui/AppModels（host 可验）；colorMode 读取/监听/强制设备 API 全部
落 EntryAbility/AppHost 装配侧（runtime 零设备 API 直依纪律不破）。

| 名称 | 类别 | 语义 |
|---|---|---|
| `AppearanceSetting` | runtime/Snapshot 定义+ui/AppModels re-export 类型 | 外观三档字面量联合（'system'/'light'/'dark'；定义落 runtime 层、ui 层 re-export，零跨层 import 环） |
| `appearance` | SettingsSnapshot 可选字段 | 外观持久档（Constraint 16 可选：消费侧 ?? 'system' 兜底，生产构造面产出完整字段） |
| `resolveEffectiveColorMode` | ui/AppModels 纯函数 | 三档+系统深浅→TokenColorMode 解析（'light'/'dark' 直通，'system' 随 systemDark；host 可验） |
| `appearanceColorModeOf` | ui/AppModels 纯函数 | 三档→ConfigurationConstant.ColorMode 系统枚举单源映射（'dark'→COLOR_MODE_DARK/'light'→COLOR_MODE_LIGHT/'system'→COLOR_MODE_NOT_SET；AppHost 唯一消费） |
| `shouldApplyAppearance` | ui/AppModels 纯函数 | 外观应用幂等 gate 判定（lastApplied !== appearance：null 首调恒 true/同值 false/异值 true——档位不变零 setColorMode 重调；AppHost 唯一消费） |
| `systemDark` | AppViewModel @Trace 字段 | 系统深浅现势（装配侧维护，缺省 false 浅色保锚） |
| `effectiveColorMode()` | AppViewModel 方法 | 生效色彩模式投影（快照 appearance+systemDark；方法内读两 @Trace 求值期建立依赖，vm.settings 同构形态；快照 null/字段缺失兜底 system 档） |
| `onSystemColorModeUpdate` | AppHost 方法 | 系统深浅注入入口（EntryAbility 启动注入与 onConfigurationUpdate 转发共用；幂等赋值+applyAppearance） |
| `applyAppearance` | AppHost 方法 | 外观档应用唯一入口（setColorMode 系统层强制+幂等 gate；system 档恢复跟随后重读 config 校准 systemDark；bootstrap/onSnapshot 双调用点） |
| `calibrateSystemDark` | AppHost 私有方法 | systemDark 校准（仅赋值零回调，结构上无递归） |
| `lastAppliedAppearance` | AppHost 私有字段 | applyAppearance 幂等 gate 记忆值（档位不变零重调——进度/设备等非档位快照高频刷新零重复 setColorMode） |
| `setAppearance` | SettingsViewModel 方法 | 外观档持久（fullSettings 全量基底+dispatch.saveSettings，setLanguage 同构零旁路） |
| `FlowNavShell` | ui/components 组件 | 全屏流 NavDestination 薄壳（限宽+双档底色，@BuilderParam 内容槽；全局 @Builder 无状态刷新经组件 @Param model 承载响应） |
| `fullBleed` | FlowNavShell @Param 参数 | sm 全宽透传判定（true=不限宽+透明底，md/lg 限宽+外圈底色） |
| `previewMode` | PocDiscovery @State 字段 | 自检台页进入外观档快照（V1 @State——@Entry 为 V1 组件；页级 overlay 补传源，与 previewModel.systemDark 同源同写一次） |
| `overlayBackground` | Token 色彩 token | 浮层底（Toast/多选条/自检台 toast；light #CC191A1C/dark #CC2E3033，深灰底白字不反转） |
| `overlayButton` | Token 色彩 token | 浮层白透次级钮底（双档同值 #33FFFFFF，对比语义） |
| `shadowColor` | Token 色彩 token | 组件投影（双档同值 #1A000000；dark 加深候选 #33000000 真机校准项） |
| i18n 5 键 | string.json | `settings_group_appearance`（外观/Appearance）/`appearance_system`（跟随系统/Follow System）/`appearance_light`（浅色/Light）/`appearance_dark`（深色/Dark）/`appearance_changed`（外观已切换/Appearance changed）——三目录键名集合一致，文案语义对齐 macOS AirLaneAppearance displayName |

## 鸿蒙域彩蛋入口命名（版本行连点进自检台）

开发自检台入口为版本行连点彩蛋（关于组无常驻入口行），全部为技术标识
（英文直白），无航空隐喻词。三层分层：计数演进纯函数与常量落
ui/viewmodel/SettingsViewModel（host 断言钉死窗口/边界/防御语义）；连点态为
SettingsPage 页面内存态（@Local 零持久化，Constraint 16 口径，超窗自然重置
为主重置机制）；plainRow 可选参 onTap 承载行点击（valueRow 闭包参数同形态，
协议行不传参零行为）。

| 名称 | 类别 | 语义 |
|---|---|---|
| `nextVersionTapCount` | ui/viewmodel 纯函数 | 版本行连点计数演进（首点/清零态/超窗/防御输入返 1，窗口内递增，prevCount=4 窗口内返 5 触发形态；调用方契约值域 {0..4}，5 触发即清零永不存 5） |
| `VERSION_TAP_WINDOW_MS` | ui/viewmodel 常量 | 版本行连点窗口 1000ms（相邻间隔 ≤ 此值计同轮，闭区间含等号） |
| `VERSION_TAP_TRIGGER` | ui/viewmodel 常量 | 版本行连点触发次数 5（第 5 次进开发自检台） |
| `versionTapCount` / `lastVersionTapAtMs` | SettingsPage @Local 字段 | 连点计数（值域 {0..4}，页面内存态零持久化）/ 上次点击时刻（0=无；陈旧超窗即本轮作废） |
| `onVersionRowTap` | SettingsPage 私有方法 | 版本行点击处理（Date.now 时间源计数演进+第 3/4 次倒数 Toast+第 5 次清零 router.pushUrl 进台） |
| `plainRow` 可选参 `onTap` | SettingsPage @Builder 签名扩展 | 行点击回调（可选，不传＝无点击响应；版本行消费，协议行零改动；显式 undefined 判定零可选链） |
| `settings_dev_console_countdown` | i18n 键（zh/en/base 三目录） | 倒数 Toast 文案：zh_CN「再点 %d 次进入开发自检台」/en_US 与 base「Tap %d more times to open the developer test bench」（%d 参数化占位，localeStringFormat 传 number；关于组域键连续） |

死键清除注记：`settings_dev_console` / `settings_dev_console_desc` 两键随关于组
常驻入口行移除清除（三目录键集 374），非命名项不入上表。

## 鸿蒙域证书签发命名（NDK OpenSSL 身份签发）

证书身份签发全批命名一次入宪，全部为技术标识（英文直白），无航空隐喻词
（cert/issuer/signer/identity 均直白技术语义；airlanecert 为品牌前缀+能力词
直白组合）。四层分层：C++ 签发单点（OpenSSL X509 构造，证书参数常量直钉）→
core/identity 契约+形态校验纯函数（host 可验）→netstack 编排件+FFI 壳
（`.so` import 全仓唯一落点，host 测试 import 图隔离）→ui 装配注入
（IdentityVault 存储层四标签分片适配 asset 单标签 1024B 硬限）。私钥 PEM
全程零日志零 UI（仅 asset 与 materializeKeyFile 链路消费）；签发失败显式
上抛零夹具回退。

| 名称 | 类别 | 语义 |
|---|---|---|
| `airlanecert` | napi 模块名（cpp） | `libairlanecert.so` 模块标识（品牌前缀+能力词直白；与 ohos 模块名 entry 解耦，napi 模块名独立单源） |
| `issueIdentity` | napi 导出函数 | `issueIdentity(alias: string): Promise<{certPem, keyPem}>`——async_work worker 线程 OpenSSL 签发，ArkTS 线程 resolve PEM 对/reject Error（错误串零 PEM 内容） |
| `CertSigner` | core/identity 接口 | 签发供给契约（napi 调用形态抽象；host 单测注入假签发器，设备真实现=CertSignerFFI；alias=证书 CN 值） |
| `IssuedPemPair` | core/identity 接口 | 签发产物对（certPem+keyPem PEM 原文；私钥 PKCS#8 形态，TLSSecureOptions 兼容） |
| `validateIssuedPemPair` | core/identity 纯函数 | 签发产物形态校验（证书/私钥头尾成对在位+双串非空非纯空白；FFI 输出损坏显式抛错，防静默入 asset 持久化为坏身份） |
| `ProductionCertIssuer` | netstack 类 | 生产签发编排件（implements CertIssuer；signer/aliasProvider/fingerprintOf 三注入，对齐 TlsOutboundClient 构造注入先例；CN=aliasProvider() 设备别名，vault 槽位名参数不用于 CN；指纹恒经注入 fingerprintOf 以证书实际 DER 复算；三路失败原样上抛零夹具回退） |
| `CertSignerFFI` | netstack 类 | FFI 壳（implements CertSigner；全仓唯一 `libairlanecert.so` import 落点；异常映射 `Error('证书签发失败（NDK）: …')` 透传上抛；设备壳不入 host 测试 import 图） |
| `splitPemChunks` | netstack 纯函数（IdentityVault 导出） | PEM 按 asset 单标签 1024B 上限顺序切分（PEM 为 ASCII 字节数=字符数，按字符切片即字节语义；空串返回空数组；host 可验 round-trip 恒等） |
| `joinPemChunks` | netstack 纯函数（IdentityVault 导出） | PEM 分片顺序拼接（空分片贡献零字符；splitPemChunks 对称逆，host 可验） |
| `joinKeyPem` | netstack 纯函数（IdentityVault 导出） | 私钥 PEM 重组完整性闸（头分片=asset SECRET 槽必须非空，缺席显式抛错不静默重建；尾分片空串按缺席——短 PEM 防御路径；错误消息零 PEM 内容） |
| `types/libairlanecert/` | napi 类型声明目录 | Index.d.ts（issueIdentity 导出面声明，与 napi_init.cpp 注册面一致）+oh-package.json5（name=libairlanecert.so types 映射，entry 依赖 file: 接线）——hvigor 模块声明校验面 |
| `fingerprintOfPem` | netstack 异步函数（CertDigest 导出） | PEM→encodeUtf8→EncodingBlob(FORMAT_PEM)→既有 fingerprintOfEncodingBlob 一行编排（设备指纹单源便捷导出，装配层免 kit import） |
| `cert_issuer.cpp/.h` | cpp 源件 | OpenSSL X509 构造单点（RSA-2048/SHA-256/EKU serverAuth+clientAuth/keyUsage critical/3650 天参数表直钉；私钥缓冲 OPENSSL_cleanse 清零） |
| `napi_init.cpp` | cpp 源件 | napi 模块注册+issueIdentity async_work 线程编排（work context 生命周期 Complete 内 delete） |
| `third_party/openssl/` | vendored 归档目录 | OpenSSL 3.5.10 预编译 libcrypto.a 双 abi+头文件+LICENSE+README（来源 pin/sha256/Configure 命令可复现；Apache-2.0 义务面见 THIRD_PARTY_NOTICES） |

## 鸿蒙域传输底座命名（NDK C++ 传输底座）

传输底座 C++ 下沉全批命名一次入宪，全部为技术标识（英文直白），无航空
隐喻词（trans/transport/session/outbound 均直白技术语义；airlanetrans 为
品牌前缀+能力词直白组合，航空隐喻「跑道」仅文档层）。四层分层：C++ 纯
逻辑（trans_core，host 工具链可编可测，文件/摘要经注入接口）→C++ 设备
面（trans_net，POSIX socket＋OpenSSL TLS＋线程模型，syscall 与 SSL 调用
面接口化注入）→napi 壳（TSF 事件队列＋控制面方法导出）→ArkTS 桥接层
（纯接口/FFI 壳/路由粘合/装配件，host 可测）。数据面字节零过 NAPI
（upload 收发全程 fd 直读写）；PIN 值零日志零事件零方法参数（request
事件 submittedPin 字段唯一跨层供给，401 判定责任单源留 ArkTS 安全门）。

| 名称 | 类别 | 语义 |
|---|---|---|
| `airlanetrans` | napi 模块名（cpp） | `libairlanetrans.so` 模块标识（品牌前缀+能力词直白；航空隐喻「跑道」仅文档层）——NAPI 壳＋trans_net＋trans_core，静态链 vendored libcrypto.a＋libssl.a（与 airlanecert 同树双目标，域生命周期分立不并库） |
| `airlanetrans_core` | CMake STATIC 目标 | host 可编纯逻辑静态库 `libairlanetrans_core.a`（trans_core 零 NAPI/零 OHOS 专有头/零真 OpenSSL 依赖，开发机 clang 可编译） |
| `airlanetrans_tests` | CMake 测试目标（ctest） | C++ host 单测目标（`TRANSPORT_HOST_TESTS=ON` 分支产出；trans_core＋trans_net 逻辑源＋注入式 syscall/文件/摘要假件；自写极简断言 harness 零外部依赖，build-host/build-host-asan 构建产物目录不入库） |
| `TransportBridge` | netstack 纯接口 | 桥契约（事件类型联合＋控制面方法签名＋配置形态；零 kit import，host 可 import 的 fake 注入面） |
| `TransportBridgeFFI` | netstack 类 | FFI 薄壳（implements TransportBridge；全仓唯一 `libairlanetrans.so` import 落点，照 CertSignerFFI 先例；设备壳不入 host 测试 import 图） |
| `TransportGlue` | netstack 粘合层 | 桥事件→既有路由语义粘合（request→五端点路由/指纹闸/PIN 门/决策流；uploadSettled→handler 六方法终态映射；零 kit import，host 可测） |
| `NativeServerGlue` | netstack 装配件 | 入站 serverStart 装配件（TransportGlue＋TransportBridgeFFI，对齐 HttpServerSubset 的 identity/handler/registry/pinGate/decisionResolver 注入面） |
| `FakeTransportBridge` | netstack 测试 fake | implements TransportBridge 的脚本化 fake（事件序列注入/调用记录断言面，零 kit import） |
| `NetSyscall` | cpp 注入接口 | POSIX syscall 契约（socket/bind/listen/accept/connect/read/write/close/setsockopt/poll；host mock 与设备真实现两态） |
| `TlsEngine` | cpp 注入接口 | SSL 调用面契约（SSL_CTX 构造/握手/读写/peer 证书 DER SHA-256 摘要；host mock 驱动逻辑分支，设备真实现 E2 单档 SSL_VERIFY_NONE＋握手后自比） |
| `posix_syscalls.cpp` | cpp 源件 | NetSyscall 设备真实现（不进 host 测试目标） |
| `trans_core/` / `trans_net/` | cpp 目录 | 纯逻辑层（limits/http_framer/staging/event_queue/digest_if/file_io_if）／设备面（net_syscall/posix_syscalls/tls_engine/listener/session/outbound/keepalive） |
| `napi_glue.cpp` | cpp 源件 | napi 模块注册＋`onEvent` 注册制（单 TSF 全事件 NonBlocking 投递）＋控制面 14 方法导出（12 实义＋`discoveryAnnounce`/`discoveryRecv` 两 BD9 占位）＋60s 决策定时器单源＋request 事件 bodyText 64KB 限幅判定 |
| `test_runner` | napi 导出函数 | LocalUnit 错误码回归入口（errno 串化与分族矩阵真机执行面） |
| `types/libairlanetrans/` | napi 类型声明目录 | Index.d.ts（事件九类＋方法表 14 方法声明，与 napi_glue.cpp 注册面一致）＋oh-package.json5（name=libairlanetrans.so types 映射，entry 依赖 file: 接线）——hvigor 模块声明校验面 |
| `transportStack` | SettingsStore 键 | 传输栈选择开关（`'native'` \| `'netstack'`，默认 native；验证期工程件，设置页不露 UI，矩阵全绿后随拆除批退役） |
| `test_http_framer` 等 | cpp 测试源件 | host 单测九件：test_http_framer/test_staging/test_event_queue/test_limits/test_listener/test_session/test_outbound/test_stop_sequence/test_decision（NetSyscall/TlsEngine mock 驱动） |

## 鸿蒙域沉浸玻璃导航批命名（沉浸式＋悬浮胶囊＋真下拉刷新）

沉浸玻璃导航批（消上下白边/悬浮胶囊玻璃导航栏/真下拉刷新＋发现 RX 事件
seam）新增命名。组件层航空隐喻一名：悬浮胶囊导航栏定名「廊桥」（登机廊桥
连接航站楼与机舱，隐喻导航栏连接用户与各功能页），技术标识 `FloatNavBar`
英文直白；其余全部为技术标识（英文直白），无航空隐喻词。分层承袭：burst/
重扫决策纯函数落 netstack/runtime（host 可验）、发现事件 seam 仅装配侧接线
（零触 TLS/mTLS 互信逻辑）、系统栏文字色单 owner 归 AppHost 装配层。

### ui/ 组件与 token

| 名称 | 类别 | 语义 |
|---|---|---|
| `FloatNavBar` | ui/components 组件 | 悬浮胶囊玻璃导航栏（廊桥）：三页签图标+文字横排全圆角胶囊，COMPONENT_THICK 模糊+玻璃底色双值对，colorMode 随 effectiveColorMode；选中态 brand/textSecondary 承袭；sm/md 悬浮（md 全宽）、lg 不呈现（侧边页签不悬浮）；栈深>0 或页级覆盖层活跃隐藏 |
| `FLOAT_BAR_MARGIN_H` / `FLOAT_BAR_MARGIN_B` | ui/theme 常量 | 胶囊左右边距 16vp/底边距 12vp（指示条 inset 由根 Stack 避让承接不双计） |
| `FLOAT_BAR_HEIGHT` / `FLOAT_BAR_HEIGHT_COMPACT` | ui/theme 常量 | 胶囊高 64vp/横屏矮视口紧凑兜底 48vp（圆角=高度之半由高度派生） |
| `MATERIAL_FLOAT_BAR` | ui/theme 常量 | 胶囊玻璃材质档（BlurStyle.COMPONENT_THICK，与对话框同档独立语义名） |
| `floatBarBackground` | Token 色彩 token | 胶囊玻璃底色双值对（light #99FFFFFF 白透/dark #99202224 深灰透；60% 透明度初值为方向锚，真机观感校准项） |
| `keyboardHeightVp` | AppViewModel @Trace 字段 | 软键盘高度现势（vp；Index 经 window keyboardHeightChange 订阅注入，多字段半模态底避让消费——整 sheet 顶起至键盘上方全字段可点；单字段半模态由系统 DEFAULT 避让保焦点字段即可，缺省 0 无键盘） |
| `homeOverlayActive` / `historyOverlayActive` / `settingsOverlayActive` | AppViewModel @Trace 分页槽 | 页级覆盖层活跃复合值分页槽（S01 多选/手动添加/改名/guide、S02 清空确认、S03 改名/开源/选择器/Web 关/口令关——各页写自身复合值，两页覆盖层并存先关者只清自身槽） |
| `pageOverlayActive()` | AppViewModel 方法 | 页级覆盖层活跃求 OR 聚合消费口（Index 胶囊可见性单点读；禁单布尔逐事件置清） |
| `floatBarInset` | pages 页面参数 | TabContent 页底避让量（胶囊高+FLOAT_BAR_MARGIN_B，lg=0；Index 按生效断点/紧凑态换算注入 HomePage/HistoryPage/SettingsPage） |
| `navStackDepth` | Index @Local 字段 | 二级栈深现势（NavPathStack.setInterception didShow 单 seam 更新，全断点统一；>0 隐藏胶囊） |
| `statusBarInset` / `navIndicatorInset` | Index @Local 字段 | 状态栏/导航指示条避让 inset（vp；getWindowAvoidArea TYPE_SYSTEM.topRect/TYPE_NAVIGATION_INDICATOR.bottomRect px2vp+on('avoidAreaChange') 订阅；根 Stack 单点 padding 避让，背景铺全屏） |

### netstack/runtime 发现事件 seam 与主动重扫

| 名称 | 类别 | 语义 |
|---|---|---|
| `onDiscovered` | MulticastAnnouncer 构造第三参 | 发现 RX 事件钩（可空注入缺省 null=零通知形态；仅 accepted=true 触发——loopback 自 announce 被注册表自滤拒不触发，免 5s 回环自激事件风暴；AppHost 接 hub PEERS_CHANGED） |
| `onRegisterReceived` | HttpServerSubset.start 追加参（TLS 批留槽，本批接线补录） | register RX 事件钩（可空缺省 null；指纹闸过闸+upsert 同点、仅 info 非 null 发射；AppHost 接 hub PEERS_CHANGED，零触 TLS/mTLS 互信逻辑） |
| `announceBurst` | MulticastAnnouncer 方法 | announce burst 公共动作（3 发×300ms 连发；burst 中重入忽略、单发失败吞掉续发、收尾 scheduleAnnounce 重置 5s/30s 自适应倒计时、未 running no-op） |
| `EngineParts.announceBurst` | 件注入面扩展 | burst 可选件（可选+可 null 双兜底，消费 ?? null；存量 fake 构造零改动；null=重扫仅收尾重投影零连发） |
| `ANNOUNCE_BURST_COUNT` / `ANNOUNCE_BURST_GAP_MS` | netstack 常量 | burst 连发数 3/发间间隔 300ms |
| `burstAccepted` | netstack 纯函数 | burst 准入决策（running 且非 burstActive；未 running no-op/重入忽略单源） |
| `burstGapMs` | netstack 纯函数 | burst 第 n 发（0 起）后间隔（末发后 0 即收尾） |
| `rescan` | EngineRuntime 异步动作 | 主动重扫（S01 下拉/空态重扫/头部刷新三入口同源）：burst→发现事件或短 grace 收尾（事件源限 PEERS_CHANGED，传输进度密集事件不参与）→收尾发 settled 抬序；VM 零 hub 依赖 |
| `RESCAN_SETTLE_GRACE_MS` | runtime 常量 | 重扫收尾短 grace 500ms（burst 后无发现事件的等待窗，超时即收尾迟到发现经正常事件链呈现） |
| `peer:rescan:settled` | 事件 payload 文法 | 重扫收尾事件（引擎侧 rescan 动作收尾发一次抬 sequence——无事件窗与同序重建两分支收尾重投影均过 stale 守卫，online 阈值重投影全分支成立） |
| `peer:<fingerprint>:discovered` | 事件 payload 文法 | 组播发现入表事件（onDiscovered 接线发射） |
| `peer:<fingerprint>:register` | 事件 payload 文法 | register RX 过闸事件（onRegisterReceived 接线发射） |

### ui/viewmodel 刷新竞态与装配侧系统栏

| 名称 | 类别 | 语义 |
|---|---|---|
| `REFRESH_MAX_MS` | ui/viewmodel 常量 | 下拉转圈上限 2500ms（动作 Promise 与上限竞态，迟到发现经正常事件链呈现） |
| `RefreshTimer` | ui/viewmodel 接口 | 刷新计时面（schedule/cancel；host 假时钟注入契约，缺省系统计时器） |
| `refreshSettle` | ui/viewmodel 纯函数 | 刷新收尾竞态单源（动作 Promise 与上限计时先到先收尾恰一次；动作异常亦收尾转圈不卡死） |
| `bindMainWindow` | AppHost 方法 | 主窗口首帧装配注入（EntryAbility 供给；系统栏文字色单 owner 驱动面） |
| `syncSystemBarAppearance` | AppHost 私有方法 | 系统栏文字色幂等同步（状态栏文字+导航指示条同取 textPrimary 双值；色值不变零重调；窗口未绑定 no-op） |
| `mainWindow` / `lastSystemBarContent` | AppHost 私有字段 | 主窗口句柄/上次已应用系统栏文字色记忆值 |

## 鸿蒙域完成钮倒计时命名（S07 成功完成态 10s 自动回主页）

S07 完成页「完成」钮成功完成态承载 10 秒倒计时（文案逐秒递减），归零自动
触发与手点完全相同的动作（清栈回 S01）；用户任何主动交互（触摸/覆盖层弹出）
即取消，页面不可见（退后台/被盖顶）即取消且不恢复；失败态不计（保留重试
入口）。全部为技术标识（英文直白），无航空隐喻词。分层承袭彩蛋入口先例：
准入/递减/状态机决策全量纯函数落 ui/viewmodel/DoneCountdown（host 断言钉死
转移语义）；时长是 UI 规格值入 Token（TOAST/NOTICE 时长同族），节拍是定时器
机制细节与纯函数同文件（VERSION_TAP_WINDOW_MS 先例）；组件只持状态＋定时器/
导航副作用，手点与归零共用 finish 唯一出口。

| 名称 | 类别 | 语义 |
|---|---|---|
| `DONE_COUNTDOWN_SECONDS` | ui/theme 常量 | S07 完成钮自动回主页倒计时 10s（成功完成态，主动交互即取消；与 TOAST_DURATION_MS/NOTICE_DURATION_MS 同族） |
| `DONE_COUNTDOWN_TICK_MS` | ui/viewmodel 常量 | 倒计时节拍 1000ms（每 tick 剩余秒减 1） |
| `doneCountdownEnabled` | ui/viewmodel 纯函数 | 倒计时准入（仅 outcome='completed'，收/发/剪贴板完成共用判定单源；null param 防御 false） |
| `nextDoneCountdownSeconds` | ui/viewmodel 纯函数 | 剩余秒演进（递减 1，0/负输入钳 0；调用方值域 {0..10}） |
| `DoneCountdownPhase` / `DoneCountdownEvent` | ui/viewmodel 类型 | 状态相位 idle/armed/counting/cancelled；驱动事件 shown/hidden/touch/overlay/tick |
| `DoneCountdownState` / `DoneCountdownDecision` | ui/viewmodel 接口 | 状态（phase+seconds）/转移决策（次态+startTimer/stopTimer/finish 副作用旗标，决策本身零副作用） |
| `initialDoneCountdownState` / `reduceDoneCountdown` | ui/viewmodel 纯函数 | 初始态（准入 armed/未准入 idle）/状态机转移（armed 对 hidden/tick 免疫、首次 shown 开计、counting 态 hidden/touch/overlay 取消、tick 归零 finish、cancelled 终态无恢复边、idle 恒惰性） |
| `done_done_countdown` | i18n 键（zh/en/base 三目录） | 倒计时钮文案：zh_CN「完成 (%ds)」/en_US 与 base「Done (%ds)」（%d 参数化占位，localeStringFormat 传 number；done 组域键连续） |
| DonePage `cd` / `countdownTimer` / `doneNavId` / `navObserverCb` | pages 页面字段 | 倒计时状态（@Local）/setInterval 句柄（-1 哨兵）/自身 NavDestination id（懒获取缓存）/观察者回调引用（off 同引用） |
| DonePage `applyDecision` / `finish` / `clearCountdownTimer` / `onNavDestinationUpdate` | pages 私有方法 | reducer 决策应用（副作用旗标执行）/手点与归零共用出口（清定时器+clear）/幂等清定时器/观察者回调（navDestinationId 归属过滤+shown/hidden 分发） |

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
| `TrustedOnlyRejectionNotifier` → `ReceivePolicyRejectionNotifier` | 服务 | 策略拒收提示器（承接自 TrustedOnly 档拒收通知节流器）：每（大小写折叠指纹, 原因）10 分钟窗一次＋窗记录有界治理＋Transfers 分类门控＋处置动作钮 |
| `IsTrustedOnlyRejection` → `IsPolicyRejection` | 函数（public static） | 拒收判据纯函数（Reject 且 mode ∈ {TrustedOnly, Off}——off 档同提示；承接自旧「仅 TrustedOnly」判据） |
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

## 鸿蒙域设置页完全退出命名（S03 完全退出）

设置页新增「完全退出」行动行（危险档确认对话框防误触——遮罩点击=取消既有
语义复用）：确认后编排 AppHost.dispose（引擎停+长时任务释放+实况窗收尾+
常驻通知撤销——既有收尾面全量复用，不造第二停机面）＋UIAbility terminateSelf
退进程。全部为技术标识（英文直白），无航空隐喻词；i18n 键随三文件齐平纪律。

| 名称 | 类别 | 语义 |
|---|---|---|
| `settings_exit_title` | i18n 键 | 设置页完全退出行动行文案「完全退出」 |
| `settings_exit_confirm_title` | i18n 键 | 完全退出确认对话框标题「完全退出」 |
| `settings_exit_confirm_message` | i18n 键 | 确认对话框正文（退出将停止发现与传输服务，未完成传输中断） |
| `fullExit` | pages/SettingsPage 私有方法 | 退出编排单源（AppHost.current().dispose() ＋ getHostContext().terminateSelf()；dispose 异常容错后仍 terminate） |
| `exitConfirmVisible` | pages/SettingsPage @Local | 完全退出确认对话框显隐 |

## 鸿蒙域公共下载落地批命名（接收文件直落公共下载目录）

接收落盘根从沙箱 `filesDir/Download/AirLane` 切换到公共下载目录
`Download/<包名>/`（停机坪——飞机卸货落定之处，隐喻接收文件直落系统
下载目录的应用专属子目录；航空隐喻一词入组件映射表，技术标识
`publicDownload` 英文直白）。机制=`DocumentViewPicker.save()` DOWNLOAD
模式（API 12 起）免弹窗静默取目录 URI（自带持久化权限），授权目录
pick 流（甲 D5 形态）退役。分层承袭：判定/计划纯函数落 runtime（host
可验）、picker/fileIo 设备 API 落 netstack、行渲染落 pages；i18n 键随
三文件齐平纪律。

| 名称 | 类别 | 语义 |
|---|---|---|
| `PublicDownloadGateway` | netstack 类 | 停机坪网关：DOWNLOAD 模式 `save()` 静默取目录 URI（取消/失败如实返 null）＋存档现势读取＋FileUri→真实路径解析＋可写性探针（自 DownloadDirGateway 迁入，探针文件用毕即清不 mkdir）；接位删除 `DownloadDirGateway`（pick/activate/persistPermission 全链退役） |
| `PublicDirFace` | runtime 接口 | 停机坪设备接口（ensureDir/probeWritable/resolvePath 三方法；EngineParts.publicDir 消费面，可选+可 null 双兜底惯例不变） |
| `PublicDirOutcome` | runtime 接口 | 公共目录确保结果（ok/uri/path：ok=目录 URI 就绪携真实路径；取消/失败/件缺 ok=false；uri=path 同源直用非字段双写） |
| `publicDownloadUri` | SettingsSnapshot 可选字段（自 downloadDirUri 改名） | 停机坪存档目录 URI（语义随键变：DOWNLOAD 模式自带持久化授权，无重激活面；''=未取到待前台确保，沙箱兜底；探针失效清键自愈） |
| `ensurePublicDownload` | EngineRuntime 编排 | 停机坪确保编排（stagingRoot 决策单源：ensure→probe→可写 stagingRoot=公共真实路径，不可写/失败回沙箱兜底；探针失败清存档键下一前台重取自愈；`downloaddir:fallback` 知会仅「公共→沙箱」状态跃迁沿发一次防重复 Toast） |
| `planSandboxMigration` | runtime 纯函数 | 沙箱存量迁移计划（输入沙箱清单/公共现有名单/活跃会话门控；`*.part` 在途半成品排除＋逐文件 makeConflictFreeName 冲突重命名；deferred=有活跃会话延后至下一前台） |
| `SandboxMigrationPlan` / `MigrationMove` | runtime 接口 | 迁移计划载荷（deferred 门控位＋moves 逐对 sourceName→targetName） |
| `updateSourcePaths` | HistoryStore 方法 | 历史源路径批量改写（迁移连带：逐对按 source_path 旧值定位 UPDATE 新值；rdb=null 内存形态同语义改写） |
| `settings_landing_dir` | i18n 键（zh/en/base 三目录） | 设置页「落地目录」行名（原 `settings_download_dir` 行名键接位退役） |
| `settings_landing_dir_active` / `_pending` | i18n 键（三目录） | 落地目录行激活态副行（「已激活」/「待前台激活」） |
| `done_saved_badge_public` | i18n 键（三目录） | 完成页公共域徽章「已保存到系统下载目录」（原 `done_saved_badge` file:// 旧形态键退役，`done_saved_badge_sandbox` 保留） |
| 退役 i18n 键 | string.json | `done_saved_badge`＋`settings_download_dir` 键族 7 键（`_current`/`_reactivate`/`_hint`/`_pick_hint`/`_busy`/`_activated`/`_fallback`——行内失败 Toast 随 pick 流删，回退知会统一走 `downloaddir_fallback_toast` 保留键） |

## 鸿蒙域图库落地批命名（收到图片/视频写入系统图库）

接收完成后的媒体（图片＋视频）追加副本入系统图库编排（机库——媒体入库
停驻之处，与「停机坪」同族航空隐喻；技术标识 `gallery` 英文直白）。机制＝
`WRITE_IMAGEVIDEO` 运行时授权＋`photoAccessHelper.createAsset`→fileIo copy
（下载目录源直读）；自动为主＋SaveButton 手动兜底（只增不删）；下载副本保留
开关默认开＝双落、关＝图库成功后后置清理（per-batch 计数闸防打断剪贴板写回）；
拒授回落下载＋诚实徽章；持久待存清单（历史行 galleryPending 标记携快照值，
补存只消费 pending，存量不回补）。分层承袭：判定/计划/计数闸/权限三态纯函数
落 runtime（host 可验）、photoAccessHelper/abilityAccessCtrl 设备 API 落
netstack、徽章/开关行/SaveButton 落 ui/pages；i18n 键随三文件齐平纪律。

### 组件映射与 netstack 件

| 名称 | 类别 | 语义 |
|---|---|---|
| 机库 | 组件映射（航空隐喻） | 接收媒体入系统图库（`gallery` 域，网关 `GallerySaveGateway`） |
| `GallerySaveGateway` | netstack 类 | 机库网关：ensurePermission（requestPermissionsFromUser＋in-flight 闸防并发双弹，ScreenshotWatcher 同形打点）/isGranted（checkAccessToken 活查询覆盖设置页翻转）/saveToGallery（createAsset→URI→fileIo copy→close，失败 ok=false＋reason）/supportedFormats（getSupportedPhotoFormats 缓存）；设备壳 host 不测 |
| `GallerySaveFace` | runtime 接口 | 机库设备接口（ensurePermission/isGranted/saveToGallery/supportedFormats；EngineParts.gallery 消费面，可选+可 null 双兜底惯例） |
| `GallerySaveOutcome` | runtime 接口 | 图库保存结果（ok/galleryUri/reason；ok=true 携资产 URI，失败 reason 如实） |
| `GalleryPhotoType` | runtime 类型 | 媒体类型二值（'image'\|'video'；网关映射 PhotoType.IMAGE/VIDEO，runtime 零设备枚举直依） |

### runtime/ 纯函数与编排件

| 名称 | 类别 | 语义 |
|---|---|---|
| `GallerySessionSnapshot` | runtime 接口 | 接收会话图库两开关快照（autoSave/keepDownloadCopy；beginSession 快照入会话，在途不受中途切换） |
| `GallerySavePlanItem` | runtime 接口 | 图库保存计划项（kind:'save'\|'pending'\|'skip'＋fileId/fileName/finalPath/photoType/title/keepCopy） |
| `planGallerySaves` | runtime 纯函数 | 逐 saved 三分档计划（快照图库开关∧MIME image/video∧扩展名支持∧finalPath 非空＝eligible；eligible∧saveAllowed→save／eligible∧¬saveAllowed→pending／¬eligible→skip；硬失败不入 pending） |
| `sanitizeGalleryTitle` | runtime 纯函数 | PhotoCreationConfig title 净化（非法字符 `\ / : * ? " ' ` < > \| { } [ ]` 剔除＋扩展名剔除＋title+ext 总长钳 255） |
| `GalleryPermissionState` | runtime 类型 | 权限三态（'granted'\|'not_requested'\|'denied'） |
| `galleryPermissionState` | runtime 纯函数 | 三态判定（granted 活查询→granted／requested=false∧未授→not_requested／requested=true∧未授→denied） |
| `GalleryCleanupGate` | runtime 模块 | per-batch 计数闸纯函数（双 sink 落定报告＋清理意向登记＋放行判定；域隔离不串接两 sink） |
| `BatchCleanupState` / `CleanupIntent` | runtime 接口 | 闸状态（clipboardSettled/gallerySettled/intents）/清理意向（finalPath/galleryUri） |
| `initialCleanupState` / `withSinkSettled` / `withCleanupIntent` / `cleanupReady` | runtime 纯函数 | 初始态/落定报告（domain:'clipboard'\|'gallery'）/意向登记/放行判定（intents 非空∧双落定） |
| `GALLERY_CLEANUP_TIMEOUT_MS` | runtime 常量 | 计数闸超时兜底 30000ms（超时按落定计如实打点，防御上限） |
| `ReceiveDeps.gallerySink` / `gallerySettings` | runtime 接口扩展字段 | 图库写回钩子（onCompleted 入史后 fire-and-forget 异常吞，携 sessionId＋会话快照）/两开关现势 getter（beginSession 快照数据源；可选+可 null） |
| `IncomingSession.gallerySnapshot` | ReceiveCoordinator 会话字段 | 会话登记时两开关快照（可选；onCompleted 携快照消费，在途不受中途切换） |
| `galleryAutoSave` / `galleryKeepDownloadCopy` / `galleryPermissionRequested` | SettingsSnapshot 可选字段 | 图库自动保存开关（默认 true）/下载副本保留开关（默认 true，关＝媒体仅图库后置清理）/权限已请求持久标记（默认 false，重启不重弹） |
| `EngineParts.gallery` | 件注入面扩展 | 机库可选件（可选+可 null 双兜底，存量 fake 构造零改动） |
| `saveHistoryEntryToGallery` | EngineRuntime 动作 | 历史行手动存图库（SaveButton 兜底，只增不删——仅回补 galleryUri 不清下载副本） |
| `consumeGalleryPending` | EngineRuntime 编排 | 前台待存清单补存（活查询已授→消费 pending 行→按携带快照值保存＋清理；开关现势关懒清空；硬错误清 pending、权限类保留） |
| `gallery:saved` / `gallery:pending` | 事件 payload 文法 | 图库保存成功回补/待存登记（TRANSFER_CHANGED，驱动快照 refresh 徽章响应式） |
| `history:gallerycleaned` | 事件 payload 文法 | 后置清理落定（HISTORY_CHANGED，sourcePath 改写 galleryUri 驱动徽章翻转） |

### core/store 扩展

| 名称 | 类别 | 语义 |
|---|---|---|
| `HistoryEntryRecord.galleryUri` | core 接口扩展字段 | 图库资产 URI（file://media/…；''/缺省＝未存；可选） |
| `HistoryEntryRecord.galleryPending` | core 接口扩展字段 | 待存标记（仅接收完成时登记，存量/迁移行恒 false——D6 存量不回补由数据形态守住；可选） |
| `HistoryEntryRecord.galleryKeepCopy` | core 接口扩展字段 | 接收时下载副本开关快照（补存清理决策输入，会话退役不丢；可选） |
| `HistoryEntryRecord.fileId` | core 接口扩展字段 | SavedFileSummary.fileId 透传（DonePage 徽章对位键，多命中取 finishedAtMs 最新；可选） |
| `updateGalleryStates` / `GalleryStateUpdate` | HistoryStore 方法＋接口 | 图库态最小更新面（galleryUri 回补＋pending 清位同语句，按 source_path 现势＋direction incoming 定位；updateSourcePaths 同构） |
| `queryGalleryPending` | HistoryStore 方法 | 待存清单查询（gallery_pending=1 行，补存链唯一消费面） |
| `clearGalleryPending` | HistoryStore 方法 | 待存清单清空（图库开关现势关补存消费时懒清） |
| `historyColumnType` | StoreSchema 纯函数 | 历史表列迁移类型单源（gallery_pending/gallery_keep_copy→INTEGER，余 TEXT；ALTER 类型随列定义，新装/存量库一致） |
| gallery 四列 | StoreSchema | `gallery_uri TEXT`/`gallery_pending INTEGER`/`gallery_keep_copy INTEGER`/`file_id TEXT`（DDL/HISTORY_COLUMNS/fromRow/rowValues/columnsToAdd 五处连带） |

### ui/ 徽章与 i18n

| 名称 | 类别 | 语义 |
|---|---|---|
| `badgeDomain` 四态扩展 | ui/viewmodel 纯函数 | 落盘域增 'gallery'（file://media/ 前缀命中，判定置公共根前缀之前；存量 public/sandbox/none 三态行为不变） |
| `galleryBadge` / `GalleryBadgeState` | ui/viewmodel 纯函数＋类型 | 图库域正交徽章三态（'saved' galleryUri 非空／'manual' eligible∧未存兜底按钮态／'none' 非媒体·开关关） |
| `done_saved_badge_gallery` | i18n 键（三目录） | 完成页图库域 chip「已存入图库」（双落并列） |
| `done_saved_badge_gallery_only` | i18n 键（三目录） | 完成页 D3 关态单落徽章「已保存到图库」（下载 chip 不出） |
| `gallery_save_manual` | i18n 键（三目录） | SaveButton 外层说明文案「存入图库」（控件文本用系统默认免 CUSTOMIZE_SAVE_BUTTON） |
| `gallery_save_failed` | i18n 键（三目录） | 手动保存失败提示 |
| `gallery_manual_saved_keep_copy` | i18n 键（三目录） | 手动保存成功提示「已存入图库，下载副本仍保留」（只增不删口径） |
| `settings_gallery_autosave` / `_hint` / `_denied` | i18n 键（三目录） | 设置页图库自动保存开关行名/副行/拒授引导副行 |
| `settings_gallery_keep_download` / `_hint` | i18n 键（三目录） | 设置页下载副本保留开关行名/副行（关态语义「关闭后图片/视频只存入图库」） |
| `gallery_permission_reason` | i18n 键（三目录） | module.json5 WRITE_IMAGEVIDEO reason 字符串 |

## 接收策略拒绝反馈批命名（macOS 域）

接收策略自动拒绝的可解释性反馈（策略拒绝 403 携原因标记、接收端通知与
控制台活动、发送端引导文案）新增命名，全部为技术标识（英文直白），无航
空隐喻词；Windows 域同族命名由 Windows 席位登记。

| 名称 | 类别 | 语义 |
|---|---|---|
| `X-AirLane-Decline-Reason` | 协议扩展头 | 策略拒绝 403 的原因标记（只在策略自动拒绝的 prepare-upload 403 上发出；PIN 401、指纹不匹配 403、ask 档手点拒绝 403 均不带） |
| `PolicyDeclineReason` | RuntimeCore 枚举 | 策略拒绝原因（rawValue 显式钉为线上值 `untrusted` / `receiving-off`；`headerName` 常量与 `init?(wireValue:)` 宽容解析：修剪空白→小写→全字匹配，未知按无头处理） |
| `IncomingAdmission` | RuntimeCore 枚举 | 入向准入三态裁决（accepted / declined(PolicyDeclineReason) / needsConfirmation，替代 AppDelegate 入向裁决的 `Bool?`） |
| `IncomingAdmissionPolicy.verdict` | RuntimeCore 纯函数 | 四档接收策略 × 信任态的裁决矩阵单源（矩阵语义与四档档位不变） |
| `PolicyDeclineNoticeThrottle` / `policyDeclineNoticeInterval` | RuntimeCore 纯值类型 / 常量 | 策略拒绝通知节流（键=归一化指纹+原因，空指纹哨兵键；600 秒窗口内同键只通知一次，含等号边界；惰性清理过期键；字典上限 256 淘汰最旧；进程内内存态） |
| `TransferAdmission` | app 枚举 | 接收决策回调返回值（accepted / declined(PolicyDeclineReason?)；nil 为 ask 档手点拒绝无标记，非 nil 为策略拒绝带标记） |
| `HTTPRawResponse.headers` | app 字段 | 附加响应头（默认空字典；serialize 在 `Server:` 行后逐行输出，空字典输出零变化） |
| `PeerRefusal.untrustedCode` / `receivingOffCode` | RuntimeCore 常量 | `peer_declined_untrusted` / `peer_declined_receiving_off` 失败码（`failureCode(message:declineReason:)` 有原因优先落码） |
| `FailureReasonPresentation.untrustedKey` / `receivingOffKey` | RuntimeCore 常量 | 发送端引导文案键（两新失败码到文案键的归类单源） |
| `AirLanePolicyDeclineUntrusted` / `AirLanePolicyDeclineUntrustedNoFingerprint` / `AirLanePolicyDeclineReceivingOff` | 通知 category 标识 | 策略拒绝通知三 category（未受信任带「信任该设备」/ 未受信任空指纹仅「打开设置」防空串入信任集 / 接收已关闭带「开启接收」） |
| `trustFingerprint(_:)` | app 方法 | 按指纹合并进信任集并持久化的共享助手（不依赖设备分组） |

### D1 实施核对补录

| 名称 | 类别 | 语义 |
|---|---|---|
| `PeerRefusal.failureCode(message:declineReason:)` | RuntimeCore 公开函数 | 403 拒绝归类（发送端与历史持久化共用）：带策略拒绝标记头优先落原因码，无标记回落 message 文案判定 |
| `NotificationService.postPolicyDecline` | app 方法 | 策略拒绝拦截通知单发（category 由调用方按原因与指纹有无选择，userInfo 携带发送方指纹） |
| `NotificationService.onPolicyTrust` / `onPolicyTurnOnReceiving` / `onPolicyOpenSettings` | app 回调 | 拦截通知处置动作的装配接线（信任该设备 / 开启接收 / 打开设置） |
| `AirLaneTransferSummary.failureCode` | app 行模型字段 | 历史行失败码投影（自 record.failure?.code）：行呈现经 FailureReasonPresentation 单源取归类文案 |

## 准入前置批命名（macOS 域）

接收策略裁决先于 PIN 门（策略必拒者不校验 PIN、不建记录、不进确认流
程）新增命名；Windows 域同族命名由 Windows 席位登记。

| 名称 | 类别 | 语义 |
|---|---|---|
| `onPolicyAdmission` / `setOnPolicyAdmission` | app · HTTPTransferServer 回调/方法 | PIN 前策略裁决回调（入参 `TransferRequest`，返回 `IncomingAdmission`；Web share 路径不经） |
| `policyAdmission(_:)` | app · main.swift 方法 | PIN 前裁决接线（verdict + 拒绝反馈副作用） |
## 策略拒绝原因反馈批命名（Windows 域）

| 名称 | 类别 | 语义 |
|---|---|---|
| `TransferDeclineReason` | Windows Core 公开枚举 | 策略拒绝原因（`Unspecified` / `Untrusted` / `ReceivingOff`）与线上值互转（发出经 `TransferDeclineReasons.ToWireValue`，解析经 `Parse` 宽容口径） |
| `X-AirLane-Decline-Reason` | 协议扩展头 | 策略自动拒绝的 prepare-upload 403 携带的原因标记（取值 `untrusted` / `receiving-off`；只此路径发出，其余 403/401/408 不带） |
| `TransferDeclineReasons` | Windows Core 内部静态类 | 头名与两枚线上值单源＋互转纯函数（`HeaderName` / `ToWireValue` / `Parse`） |
| `ReceivePolicyRejectionNotifier`（承接 `TrustedOnlyRejectionNotifier`） | Windows App 服务 | 策略拒收提示器：每（归一化指纹, 原因）10 分钟窗一次，Transfers 分类门控，通知带处置动作钮 |
| `IsPolicyRejection` | Windows App 纯函数 | 拒收提示判据：门卫 `Reject` 且访问模式 ∈ {TrustedOnly, Off} |
| `ReceiveAccessPolicy.DeclineReason` | Windows App 纯函数 | Reject 裁决的拒绝原因映射（`Off→ReceivingOff`，其余 `Reject→Untrusted`；403 头与提示器单源） |
| `TransferPresentation.DeclineShortCode` | Windows App 纯函数 | 拒绝原因→失败短码单源（`declined` / `declined-untrusted` / `declined-receiving-off`；批次首因/逐台清单/历史行/操作日志四消费点统一取值） |
| `SendDeclined` / `SendDeclinedUntrusted` / `SendDeclinedReceivingOff` | Windows i18n 键（六目录） | 发送端被拒文案（通用/对方仅受信任/对方关接收；`{device}` 占位） |
| `ReceivingOffRejectionTitle` / `ReceivingOffRejectionMessage` | Windows i18n 键（六目录） | 接收端 off 档拒收提示标题/正文（`{device}` 占位） |
| `EnableReceivingAction` | Windows i18n 键（六目录） | 拒收通知「开启接收」处置钮文案（直切 Ask 档） |
| `OpenSettingsAction` | Windows i18n 键（六目录） | 拒收通知「打开设置」处置钮文案（主窗导航设置页；信任钮文案复用既有 `TrustAction`） |
