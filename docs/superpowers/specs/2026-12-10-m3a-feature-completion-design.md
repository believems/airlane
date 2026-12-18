# M3-0.3a 功能补齐设计（三功能批）

> 修订版：按独立评审「修后可以」结论回写——C1 Windows 基线声明与行号
> 校正、I1-I7 逐条落实、关注点 1/2/3/10 定值回写、M2-M9 顺手项。
> 二次回写（0.3a 实施计划独立评审「修后可以」）：C1 VoiceOver 键改名
> `Row selected`/`Row not selected`、C3 插值键机制定案（表值存模板 +
> 消费端 replacingOccurrences 替换）、I1 Windows 部分成功复用既有
> `SendBroadcastPartial`（键清单 11→10）、M4 选型报备落点＝本稿
> 「决策记录」章。

## 意图

0.3a 批：M3 路线首个功能深化批，三项能力补齐——**图片剪贴板同步（双端）**、
**发送侧多选群发**、**传输队列管理**。M2 的语义对齐（0.2a/0.2b）已完成，
本批从「双端对齐」转向「传输能力纵深」：剪贴板同步从文本扩到图片、
目标选择从「单选/全选」细化到「任意子集」、发送会话从「即发即忘」
升级为「可排队/可取消/可重试」。

**边界（BOSS 2026-12-10 拍板，不得扩大）**：

- 传输增强限定在 **LocalSend v2 标准协议语义内**，不发明私扩展
  （不新增端点、不改 FileDto 字段语义、不改 upload 单次 POST 形态）
- **断点续传出局**：v2 协议 upload 为单次 POST、无续传语义（协议面
  无 offset/分段信令），本批不做、也不为其预留私协议位
- 本批只做上述三功能；传输限速、批量重试按钮、出站暂停等不属本批

**验证模式（BOSS 已定档）**：全部开发完后统一验证——本批只保
代码评审 + 自动化闸门，实机验证项随本批 issue 归档，统一验证时逐项
勾销（见「验收口径」）。

## 决策记录（BOSS 2026-12-10 拍板 + 评审裁定）

| 决策 | 结论 |
|---|---|
| 批次范围 | 三功能：图片剪贴板 / 多选群发 / 传输队列，不得扩大 |
| 协议边界 | LocalSend v2 标准语义内；剪贴板识别走负载约定（文件名+MIME），无专用信令 |
| 断点续传 | 出局——v2 upload 单次 POST 无续传语义，如实记录为设计边界 |
| 图片格式 | 自动同步统一 PNG 负载（`clipboard.png`），兼容判定既有形态 |
| 图片大小上限（评审定值） | **64MB**，接收判定与发送侧预检共用同一常量（超限不发并通知「图片过大未同步」），双端同值 |
| 群发会话 | 每台设备**独立标准会话**（prepare-upload → upload → cancel），并行受队列约束 |
| 群发遇 PIN（评审裁定） | 维持不弹 PIN 方案（对齐 Windows 广播先例，`UseSendTransfer.cs:286-292` 注释锚点）；macOS 经会话级 PIN 策略参数落实（见 I2） |
| 取消语义 | 排队中=本地取消（无远端会话）；进行中=本地中断+协议标准 `POST /cancel` |
| 验证模式 | 本批不设实机门；实机项随 issue 归档、统一验证时勾销 |
| CF_DIBV5/WIC 选型报备落点 | 报备写入本稿「决策记录」章新增行（NAMING.md 为命名宪章不承载选型）；Windows 实施首任务回写（实施计划任务 7）——M4 裁决 |
| Windows 图片编解码选型（任务 7 实施回写，2026-12-10） | 候选：WIC P/Invoke vs WinRT BitmapDecoder；**选定 WIC**。理由：剪贴板轮询链路经 ConfigureAwait(false) 跑在线程池 MTA 线程，WinRT Clipboard 同语境有 RPC_E_WRONG_THREAD 实证先例（WindowsClipboardProbe 既有规避），WIC COM 全 API 家族无线程模型约束，且与 probe 的 Win32 API（OpenClipboard/SetClipboardData/GlobalAlloc）同属原生层，转码单文件闭环。影响面：读写形态——读=注册 PNG 格式直取（签名校验）+ CF_DIBV5/CF_DIB 解析回退（24/32bpp、掩码提取、bottom-up 翻正、全 0 alpha 兜底不透明）；写=SetClipboardData CF_DIBV5（PNG 解码 BGRA→BITMAPV5HEADER bottom-up）+ 附加注册 PNG 格式；转码全部收敛在 `WicImageCodec`（GUID/vtable 取自 Windows SDK wincodec.h）。未改选 WinRT |

## 现状锚点（双端事实清单）

**Windows 现状前提（重要）**：本稿 Windows 全部锚点取自
**`feature/m2b-windows@0dabb54`** 分支（0.2b 批，327cfe2 起，**尚未合流
到主线**）——0.3a 的 Windows 实施基于该分支继续。macOS 主工作树
（`feature/m2b-macos@1d0fedc`）不含这些文件。行号均为该基线 commit
`git show` 实测；Windows 工作树若检出其他分支（如当前本地检出的
`fix/windows-tray-icon-ico@22b1548`）同一方法行号有漂移（示例：
`LocalSendNode.CancelTransferAsync` 在 0dabb54 为 400-419，在该工作树
检出中为 339-362），以基线 commit 为准。

### 协议面（事实，非推测）

- `ai-spec/protocol.md:29-41`：v2.2 API 端点表（`/prepare-upload` 元数据
  协商、`/upload?sessionId=&fileId=&token=` 二进制 body 可并行、
  `/cancel?sessionId=` 取消会话；文件传输纯二进制 body 无 multipart）；
  `43-49`：prepare-upload 结构（files 映射 id/fileName/size/fileType/
  sha256/preview）；`79-87`：会话时序（register 发现层 → prepare-upload
  → 并行 upload → cancel 可中止）
- **协议规范无剪贴板专用信令**（已核实 localsend/protocol v2.2 README）：
  剪贴板内容走普通文件传输，识别靠负载约定。AirLane 文本侧已有约定
  （clipboard.txt / 官方 10–13 位数字名 .txt，macOS `main.swift:2460-2470`
  注释记录的是早期核实结论；官方 app main 分支文本消息为 UUID 名 .txt
  且单文本文件填 protocol `preview` 字段——`send_provider.dart`：
  `preview: files.length == 1 && file.fileType == FileType.text ? ... : null`）。
  两种官方形态是**版本差异**，AirLane 文本判定集两者都兼容（数字名与
  clipboard.txt 均命中；UUID 名靠 Windows 侧 MIME 口径覆盖），维持双
  口径判定并保留待核实标注
- 官方客户端**剪贴板图片**负载形态：未能在官方源码定位到读取剪贴板图片
  的路径（main 分支 UI 无剪贴板粘贴入口，AddBinaryAction 的调用方未定位）
  ——**待核实**；实施时查官方 release 版本确认一次，有既定形态再补判定
  集，届时**一并复核文本判定集**（见「留给评审」）。AirLane 双端图片
  互通按本批约定执行，对官方端的互通兜底是「官方把图片当普通文件保存」
  （官方接收端默认行为）
- v2 会话内 `upload` 为单次 POST：断点续传无协议支撑，为出局项的依据

### 剪贴板链路（macOS，主工作树 `feature/m2b-macos@1d0fedc`）

- 监听：`ClipboardService.swift:29-35`（3 秒轮询 changeCount，tolerance 1.5）；
  `45-63`：序列号抑制（`suppressedChangeCounts`）+ 去重门
  （`RecentDeliveryGate`，2 秒窗 32 容量，`AutomationPolicies.swift:19`）
  + **图片路径已实现**（TIFF→PNG，签名 `image:<hash>:<count>`）
- 发送：`main.swift:3026-3045` `onNewImage` 自动发送（门控
  `isAutoScreenshotSyncEnabled`，`main.swift:158-175` 映射运行时字段
  `clipboardImageSyncEnabled`，`RuntimeConfiguration.swift:75-76`）；
  `ClipboardSender.swift:27-36` `sendImage`：文件名
  `Mac_Clipboard_<epoch>.png`、MIME `image/png`、source `.clipboardImage`
  （`TransferDomain.swift:8-16` 枚举已有 `clipboardImage`）
- 接收：`HTTPTransferServer.swift:1580-1592` `finalizeReceiverSession`
  对 `isClipboardPayload` 文本短路（不落盘、写回）；
  `1608-1623` `isClipboardPayload` 仅认文本（text/plain + clipboard.txt/
  10–13 位数字.txt + ≤1MB）。**图片剪贴板负载目前被当普通文件存媒体目录**
- 接收写回：`main.swift:3149-3155` `setOnTextReceived` →
  `clipboardService.setContent`（写板 + 序列号抑制，`ClipboardService.swift:75-85`）
  ——**仅文本，无图片写回**
- 接收确认：`shouldAcceptIncomingTransfer`（`main.swift:3161-3169` 消费）
  按接收策略裁决，**无剪贴板特判**——文本剪贴板在 ask 档同样弹确认；
  图片剪贴板沿用同一行为（ask 弹确认、full 直接收）
- 手动入口：`main.swift:3735-3746` 菜单「发送剪贴板」`sendClipboard()`
  **只取文本**（`string(forType: .string)`），剪贴板是图片时提示「没有文本」

### 剪贴板链路（Windows，`feature/m2b-windows@0dabb54`）

- 监听：`ClipboardTextWatcher.cs`——`IClipboardProbe`（序列号/读文本/写文本
  三方法）、`WindowsClipboardProbe`（Win32 `GetClipboardSequenceNumber` +
  OpenClipboard/SetClipboardData 全家，WinRT Clipboard 线程限制的规避）；
  监听器 3 秒轮询 + 写回序列号抑制 + `RecentDeliveryGate` 去重门——
  **仅文本，无图片探测**
- 编排：`AutoClipboardSync.cs`——设置指纹列表 ∩ 在线设备逐台静默发送
  （`clipboard.txt`，逐台独立失败不阻断）；`AutoClipboardSyncGateway`
  静态网关供 UI 写回（带抑制）
- 接收：`TransferPresentation.cs:6-10` `IsTextTransfer`＝**单项且
  ContentType 以 `text/` 开头**（与 macOS 的文件名形态判定口径不同）；
  `IncomingTransferCoordinator.cs:36-42` Allow 档文本短路后台接收，
  `91-110` `AcceptTextInBackgroundAsync` preview 优先、落盘回退，写回剪贴板。
  **无图片写回**
- 手动发送：`SelectedSendItemReader.cs:10-35` `FromClipboardBitmapAsync`
  **剪贴板图片手动发送已实现**（WinRT `GetBitmapAsync`，文件名
  `clipboard-image.<png|jpg|bmp|gif>`，`SelectedSendItemKind.Clipboard`）
- 配置面：`ClipboardSyncEnabled` + `ClipboardSyncTargetFingerprints`（文本
  开关+目标指纹列表）；截图侧另有 `ScreenshotSync` 开关（m2b 截图监视）

### 发送会话（macOS）

- `FileSender.swift:208-285`：send → `transferCoordinator.register`
  （状态机接线，`TransferCoordinator.swift:38-65`）→
  `performDirectTransfer`（`318-408`：prepare-upload POST，401 弹 PIN 重试
  一次、403 记 declined）→ 单会话内文件并行 upload（≤3，`394-407`）→
  finishCompleted/finishFailed/finishCancelled/finishDeclined
- 取消：`FileSender.swift:189-206` `cancelTransfer`＝本地
  `requestCancellation` + URLSession `invalidateAndCancel` +
  `sendRemoteCancellation`（`712-735`，`POST /cancel?sessionId=`）——
  **协议标准 cancel 已实现**
- 重试：`FileSender.swift:168-187` `retry(record)`＝按 `retrySpec`
  （文本 payload / 源文件路径）起新会话；`main.swift:4317-4343` `retryTransfer`
  UI 动作（设备在线校验）。**图片剪贴板会话不可重试（现状即如此）**：
  `sendData` 仅 `source == .clipboard` 建文本 retrySpec
  （`FileSender.swift:152-154`），`.clipboardImage` 无 retrySpec——图片
  数据瞬时化（写板即弃），失败重试语义本批维持不建
- 目标选择：`main.swift:207-283` `selectedDeviceGroupKey` 单选 +
  `broadcastSelectionKey` 全选；`1089-1098` `targetGroupsForCurrentSelection()`
  broadcast 时返回全部组
- 多目标现状（四处形态不一致，本批收敛点）：
  `sendClipboard`（`3766-3818`）withTaskGroup **并行**；
  `chooseFilesToSend`（`3841-3854`）逐组 Task **并行**；
  `didPerformDrop`（`2907-2916`）for 循环 await **串行**；
  自动同步 `onNewContent`/`onNewImage`（`2999-3045`）逐组 Task **并行**
  （静默失败语义）；组内 candidates 串行 fallback（`2722-2762`）——
  **现状为逐候选独立 TransferRecord**（每次 `sendFiles` 调用注册新
  record，组内换候选＝新会话新 record）
- UI：设置窗 `activeTransfers` 列表有取消/重试按钮
  （`AirLaneSettingsView.swift:766-767`）；菜单传输卡**多行进度**
  （`TransferProgressMenuView.swift:11-17`，`updateProgress(
  activeProgressByID:)` 原位刷新，P0 返工成果）；RuntimeEventHub
  `transferChanged` 事件驱动 `runtimeTransfersByID`（`main.swift:2149-2181`）；
  dropZone 单进度条（`FileSender.onProgress` 单回调，多会话时后设者覆盖
  ——既有缺陷，本批随队列改造收敛）

### 发送会话（Windows，`feature/m2b-windows@0dabb54`）

- `LocalSendNode.cs:428-500` `SendAsync`：prepare-upload → **逐文件串行**
  upload → 完成；调用方取消 → `TryCancelRemoteAsync`（`POST /cancel`）；
  `400-419` `CancelTransferAsync(transferId)` 按 ID 取消（入站出站通用）
- 编排：`UseSendTransfer.cs`——`StartItemsAsync` 单设备发送（busy 锁
  一次一个）、PIN 弹窗重试（`OutgoingOverlayUpdate.AwaitingPin`）；
  `StartBroadcastAsync` 广播**逐台串行**（for 循环 await）；
  `286-292` 注释锚点：**「广播不逐台弹 PIN：需要 PIN 的设备按该台失败
  处理并继续」**；`16-39` `SendBroadcastSummary` 三态汇总
  （全成/部分 n/N/全败，`BroadcastOutcomeKind`）
- UI：`SendPage.cs:190-220` **点设备卡即发**（无先选后发）；
  广播走 `BroadcastConfirmDialog` 确认（设备数预览）后逐台发送；
  传输呈现为单一 `OutgoingTransferViewState` overlay（单会话）
- 设备多选 UI 先例：`SendSettingsSection.cs:64-99`（同基线分支）剪贴板
  同步目标**已是 CheckBox 多选列表**（`ClipboardSyncTargetFingerprints`
  指纹集合 + `ToggleFingerprint`）——多选群发 UI 的平台形态参照
- Windows 无重试入口（发送失败无 retrySpec 等价物）——见功能三「不做」

## 功能一：图片剪贴板同步

### 数据流

```
发送端                                  接收端
用户复制图片                            upload 到达（单文件）
↓ 轮询 changeCount 变化                 ↓ 剪贴板图片负载判定
↓ TIFF/DIB → PNG 编码                   ↓ 命中：暂存区读入 → 不落盘
↓ 大小预检（>64MB 不发，通知）           ↓ 写回系统剪贴板（带序列号抑制）
↓ 去重门（字节签名）                     ↓ 完成通知（图片专用文案）
↓ 单会话 upload（image/png）             双向同步不回环（与文本同机制）
↓ 序列号抑制挡住写回引发的再监听
```

### 负载与判定约定（本批定档）

| 项 | 约定 |
|---|---|
| 负载形态 | 单文件 upload——v2 协议无剪贴板信令，走普通文件传输（同文本先例） |
| MIME | `image/png`（自动同步统一 PNG；兼容判定收 `image/jpeg`/`image/gif`/`image/bmp`，I4 裁定） |
| 文件名（新约定） | `clipboard.png`——双端自动同步统一形态 |
| 兼容判定形态 | `clipboard.png`、`clipboard-image.<png\|jpg\|bmp\|gif>`（Windows 手动发送既有）、`Mac_Clipboard_<数字>.png`（macOS 既有，旧版互通）、`clipboard_` 前缀 + `png\|jpg\|jpeg\|gif\|bmp` 扩展（官方 `clipboard_<日期>_<时间>.<ext>` 宽化兼容，I4 裁定，不校验日期结构） |
| 判定条件 | **整会话单文件** + MIME `image/png`/`image/jpeg`/`image/gif`/`image/bmp` + 文件名形态匹配 + 大小 ≤ **64MB**；文件名与 MIME 判定**大小写不敏感**（macOS 文本判定 `lowercased()` 先例） |
| preview | 不填（协议 preview 为文本预览语义，图片不滥用） |
| 发送侧预检 | 同一常量 64MB：超限**不发送**，通知「图片过大未同步」（双端同值，防对端判定必然落空的空跑会话） |
| 不命中 | 走普通文件接收（存媒体目录），现有路径零改动 |

- **歧义边界（如实记录）**：用户主动拖发一个恰好叫 `clipboard.png` 的
  图片文件会被写回剪贴板——与文本侧 `clipboard.txt` 同源的既定取舍
  （M2b 已接受文件名形态判定的歧义），本批对齐接受，不做额外信令
- 双端发送侧统一改用 `clipboard.png`（macOS `ClipboardSender.sendImage`
  改名、Windows 自动同步新代码用新名）；既有形态全部保留在兼容判定集

### 双端实现要点

**macOS（缺口：接收写回 + 手动入口图片）**

- `ClipboardService` 写回扩展：`setContent` 增加图片重载
  （clearContents + `setData(png, .png)`），写后记录 changeCount 进
  抑制队列——抑制机制与文本共用
- `HTTPTransferServer`：新增 `isClipboardImagePayload` 判定（口径同上表）；
  **会话级单文件检查落实在 `finalizeReceiverSession`**——整会话单文件
  才走剪贴板图片短路（与 Windows `IsTextTransfer` 的 `items is [var item]`
  单项口径对齐）。注：macOS 文本判定现状是 `isClipboardPayload`
  逐文件判定（多文件会话中的 clipboard.txt 也会被短路写回）——既有
  行为如实记录，本批不动文本侧；图片侧自新代码起即带会话级约束
- `main.swift`：`setOnImageReceived` 回调 → `clipboardService.setContent(
  image)`；完成通知走图片专用文案；`sendClipboard()` 菜单入口改为
  「先文本、无文本查图片」双路径（剪贴板为空时文案改为内容无关措辞）
- 接收确认：图片剪贴板在 ask 档与文本同弹确认
  （`shouldAcceptIncomingTransfer` 无特判，现状语义直接沿用）
- 发送侧已有（`onNewImage` 自动链路、`sendImage` 会话）零结构改动，
  仅文件名换新约定；图片会话失败不可重试（无 retrySpec，数据瞬时化）

**Windows（缺口：自动监听图片 + 接收写回；基于 `feature/m2b-windows` 分支）**

- `IClipboardProbe` 扩展 `TryGetImageAsync`/`TrySetImageAsync`：
  读走 Win32（优先注册 `PNG` 格式，回退 CF_DIBV5→PNG 编码，WIC/
  BitmapDecoder 选型报备）；写走 `SetClipboardData` CF_DIBV5
  （PNG 解码 BGRA）+ 可选附注册 PNG 格式
- 监听器扩为文本+图片双探测（改名 `ClipboardWatcher`，见命名清单），
  图片签名（字节数+哈希）过 `RecentDeliveryGate`，写回序列号抑制
  复用现有队列
- 自动同步编排：`AutoClipboardSync` 增加图片分支（读图 → 大小预检 →
  `SendStreamItem("clipboard.png", image/png)` → 逐台静默发送）。
  **门控开关（双端不对称，如实声明）**：Windows 侧形成文本/图片双开关
  ——文本挂既有 `ClipboardSyncEnabled`，图片挂**截图/图片侧开关**
  （`ScreenshotSync` 语义扩展或并列新键，落点留实施计划），对应 macOS
  的双开关形态（文本挂 `isAutoClipboardSyncEnabled`、图片挂
  `isAutoScreenshotSyncEnabled`/`clipboardImageSyncEnabled`）；目标设备
  沿用 `ClipboardSyncTargetFingerprints` 同一列表（对齐 macOS 文本/图片
  同目标语义）。双端是**形态对应**而非同名同构，不做「统一开关」表述
- 接收写回：`IncomingTransferCoordinator`/`AcceptTextInBackgroundAsync`
  旁路增加图片判定分支（口径同上表，`IsTextTransfer` 单项形态加图片
  等价判定）→ 完成后读暂存/落盘文件 → 写回剪贴板（经 Gateway 带抑制）
  → 图片专用通知；ask 档 overlay 接受后同样写回（对齐文本「接受即写板」
  语义）

### UI（无新面，静默同步）

- 双端零新增设置开关：macOS 沿用双开关既有字段；Windows 文本/图片
  双开关按上节对应关系落（图片开关落点留实施计划）
- 新增文案仅通知与状态行（见本地化键清单）

## 功能二：多选群发

### 会话模型（双端共同语义）

- 每台设备（macOS 粒度为设备组）一个**独立标准会话**：各自
  prepare-upload → upload → （需要时）cancel，各自独立
  TransferRecord/transferId、独立进度、独立终态
- **并行**：多选 N 台同时发起（受功能三队列并发上限约束）；macOS
  组内 candidates 串行 fallback **保留现状语义**——现状为逐候选独立
  TransferRecord（`main.swift:2722-2762` 每次 `sendFiles` 即注册新
  record）；本批**不动 record 语义**，「同 record 换候选」的合并改造
  留后续批
- **失败隔离**：单台失败/被拒/PIN 不阻断其余台；结果三态汇总——
  对齐 Windows `SendBroadcastSummary` 三态先例（`UseSendTransfer.cs:
  16-39`），**macOS 侧新增部分成功态**（现有 `sendClipboard` 汇总只有
  全成/全败二态，`3766-3818`）
- **PIN 语义（落实路径）**：多选群发遇 401 不逐台弹窗，该台记
  `pin_rejected` 失败继续（对齐 Windows 广播先例 `UseSendTransfer.cs:
  286-292`）；单台发送保留 401 弹 PIN 重试（现状）。macOS 实现要点：
  `FileSender` 增加会话级 **PIN 策略参数**（单选=弹窗走既有
  `onPinRequired`、多选=直接失败不询问）；多选失败的归类**零改动**——
  `failureCode` 既有 401→`pin_rejected` 路径已覆盖
  （`FileSender.swift:701-703`）
- **与单选/广播的关系**：单选=多选集合大小 1 的特例；广播=全选快捷
  入口（保留）。发送管道统一为「发往选中集合」一条路径，macOS 四处
  不一致的并行形态（sendClipboard 并行 / chooseFiles 并行 / drop 串行 /
  自动同步并行）收敛到同一编排组件；**自动同步入口同样走统一管道，
  保留静默失败语义**（不弹通知、只留诊断日志与控制台活动）
- **编排可测性（I5）**：多目标并行编排（会话派发、失败隔离、三态
  汇总）下沉 **AirLaneRuntimeCore** 新组件（见命名清单），以闭包注入
  传输执行器——SelfTest 可 fake 注入，不依赖网络栈；`FileSender`
  保留单会话执行薄壳

### macOS UI（菜单设备行多选）

- `DeviceMenuItemView` 设备行引入**勾选态**：点击行=切换该组选中
  （多选互不排斥），勾选集合持久化（存储键升级 v3，见命名清单）；
  broadcast 行保留=「全部设备」快捷全选（选中它等效勾选全部在线组）
- 菜单发送动作行显示当前目标摘要（「发送目标：N 台」/单台显示设备名）
- 拖拽、文件选择器、菜单「发送剪贴板」、剪贴板自动同步全部发往选中
  集合（自动同步经统一管道+静默失败语义）
- 无障碍：菜单批的设备行 VoiceOver 朗读补勾选态文案
  （「已选中/未选中」，显式本地化键见清单），自定义操作不变

### Windows UI（发送页设备卡多选）

- `SendDevicesCard` 设备卡加**勾选框**（卡右上，形态参照
  `SettingsClipboardSyncTargets` 的 CheckBox 先例）：勾选=加入群发
  集合（会话内状态，不入设置持久化——发送页是即时操作面）
- 设备区底部新增「发送到已选 N 台」按钮（选中集合非空且有待发内容
  时可用）；广播按钮保留（全选快捷+确认对话框）
- 点卡即发保留（单台快捷路径）；点卡与勾选并存，勾选框点击不触发
  卡体即发（事件隔离，具体手势落点留实施计划）
- overlay：群发期间呈现逐台行（每台一行：设备名+进度+该台取消），
  替代单一 overlay 的多会话化改造与功能三共用（见下）

### 与剪贴板自动同步的组合

- macOS：自动同步目标=菜单多选集合（含 broadcast 全选）——现有语义
  扩展（`targetGroupsForCurrentSelection` 改读集合），经统一管道
- Windows：剪贴板同步目标仍是设置里的独立指纹列表（m2b 已定形态），
  与发送页多选互不干涉——双端形态差异维持（既有定档，本批不动）

## 功能三：传输队列管理

### 队列模型

- **出站会话调度**：macOS 侧队列调度器下沉 **AirLaneRuntimeCore**
  新组件（见命名清单；I5 可测性要求——library target，SelfTest 可达、
  fake 传输注入；`FileSender` 保留薄壳）；Windows 侧 `OutgoingTransferQueue`
  同语义实现。同一时刻最多 K 个**进行中**出站会话（建议 K=3，对齐
  macOS 单会话内 3 并发 upload 的既有常量，评审可调），超出的会话保持
  `queued` 等待，有会话终态即出队启动
- **入站不动**：接收侧会话（对端发起）不排队、不设上限（协议语义：
  接收方被动应答，无排队立场）
- **状态机零改动**：`TransferStatus.queued → awaitingAcceptance/preparing/
  cancelled/failed` 转换已合法（`TransferDomain.swift:38-54`），
  `TransferCoordinator` 的 record/transition/requestCancellation 原样复用

### 取消（协议标准语义的分档）

| 会话阶段 | 取消动作 | 远端通知 |
|---|---|---|
| queued（未发 prepare-upload） | 本地直接 `finishCancelled` | **无**——远端会话不存在，不发 cancel（协议侧无会话可取消） |
| prepare/upload 进行中 | 本地令牌置位 + URLSession 中断 + `POST /cancel?sessionId=`（macOS `FileSender:712-735`、Windows `TryCancelRemoteAsync` 现行为） | 有，尽力而为 |
| 终态 | 拒绝（状态机已保证） | 无 |

### 重试

- macOS 现有 retrySpec 语义不变：文本=内存 payload 重发、文件=源路径重读
  （存在性校验）；重试＝**新会话入队尾**（不插队），走同一队列调度；
  图片剪贴板会话**不可重试**（无 retrySpec、数据瞬时化，现状即如此）
- 重试入口维持逐条（设置窗/传输列表的每条重试按钮）；批量「全部重试」
  不做（非本批）
- **Windows 本批不做重试入口**：retry 语义仅 macOS；Windows 发送失败的
  重试入口与 retrySpec 等价物**留后续批**（如实声明，不虚设）

### 与多选群发的组合

- 多选 N 台 → N 条会话入队 → 前 K 台并行、其余 queued；逐台完成
  逐台出队；对用户呈现=逐台行进度+排队计数

### macOS UI（现有传输面的扩展）

- **菜单传输卡**（`TransferProgressMenuView` 多行卡）扩展：queued 行
  显示「排队中」文案（无进度条或 0%），进行中行现状不变；卡尾聚合
  「还有 N 个传输」现状已支持
- **设置窗** `activeTransfers` 列表：queued 项展示排队态+取消按钮
  （现有按钮语义扩展：对 queued 项走本地取消分档）；重试按钮现状
- **dropZone**：拖拽多目标时进度改为**本批次聚合**（聚合
  transferredBytes/totalBytes，按 RuntimeEventHub 按 ID 进度聚合——
  `FileSender.onProgress` 单回调废弃，消费 `transferChanged` 事件，
  修掉多会话进度互串缺陷）；批次终态沿用汇总三态文案
- `didPerformDrop` 的 for-await 串行循环改走统一多目标并行管道

### Windows UI

- 新增「进行中的传输」列表区（发送页发送卡与设备卡之间的位置，
  或页面底部，落点留实施计划）：每行＝设备名+进度条+取消按钮；
  queued 行显示排队态——形态对齐 macOS 设置窗 `activeTransfers` 列表
- overlay 单会话呈现保留（最后一次前台操作触发的会话焦点行），
  列表区承载全部会话——两层并存，具体分工留实施计划
- `UseSendTransfer` 的 busy 锁解除为队列（发送不再因单会话阻塞 UI
  发起；同批内容重复发送仍由队列排队消化）

## 双端语义一致表（三功能逐项）

| 项 | macOS 形态 | Windows 形态 | 一致性 |
|---|---|---|---|
| 图片剪贴板·监听 | ClipboardService 轮询（TIFF→PNG，已有） | ClipboardWatcher 双探测（Win32 读图+PNG 编码） | 语义同（3s 轮询+抑制+去重门） |
| 图片剪贴板·发送 | `clipboard.png`/image/png 单会话（改文件名）+64MB 预检 | `clipboard.png`/image/png（SendStreamItem）+64MB 预检 | 同约定同上限 |
| 图片剪贴板·接收判定 | `isClipboardImagePayload`：**整会话单文件**（finalizeReceiverSession 会话级检查）+MIME+文件名+≤64MB，大小写不敏感 | 同口径独立实现（单项+MIME+文件名+上限） | 同口径（均含会话级单文件条件） |
| 图片剪贴板·写回 | NSPasteboard setData(.png)+changeCount 抑制 | SetClipboardData CF_DIBV5+序列号抑制 | 同机制 |
| 图片剪贴板·配置面 | 双开关：文本=isAutoClipboardSyncEnabled、图片=isAutoScreenshotSyncEnabled（既有） | 双开关对应：文本=ClipboardSyncEnabled（既有）、图片=截图/图片侧开关（落点留实施计划）；目标列表共用 | **形态对应**（双开关双端对齐），非同名同构 |
| 图片剪贴板·接收确认 | ask 档弹确认（shouldAcceptIncomingTransfer 无特判，同文本现状） | ask 档 overlay 确认后写回（同文本现状） | 同 |
| 图片剪贴板·重试 | 不可重试（无 retrySpec，数据瞬时化） | 不可重试（无重试入口） | 同 |
| 多选·UI | 菜单设备行勾选（持久化 v3 键） | 发送页设备卡勾选框（会话态） | 语义同（勾选集合+发送动作），形态平台化 |
| 多选·会话 | 每组独立 record（组内 fallback 逐候选独立 record，现状保留），并行 | 每台独立 SendRequest，并行 | 同（每台独立标准会话） |
| 多选·PIN | 不弹 PIN：会话级策略参数直接失败，401→pin_rejected（failureCode 既有路径） | 同（广播先例 `UseSendTransfer.cs:286-292`） | 同 |
| 多选·汇总 | 三态：对齐 SendBroadcastSummary 先例，macOS 新增部分成功态 | 三态（SendBroadcastSummary 既有） | 同三态 |
| 队列·调度 | OutboundTransferQueue（AirLaneRuntimeCore，fake 可注入）K=3 | OutgoingTransferQueue K=3 | 同语义 |
| 队列·取消 | queued=本地终态；进行中=+POST /cancel（既有） | 同分档 | 同 |
| 队列·重试 | retrySpec 新会话入队（既有扩展）；图片剪贴板除外 | **本批不做重试入口，留后续批** | macOS 先行，Windows 后续批补齐（如实声明） |
| 队列·UI | 菜单卡 queued 行+设置窗列表+dropZone 聚合 | 发送页「进行中」列表区+overlay 焦点行 | 语义同，形态平台化 |

## 验收口径

**自动化闸门（本批设门）**：

1. macOS：`swift build` 零错误 + 既有 SelfTest 全绿 + 新增自测 case：
   - 图片负载判定（三种文件名形态命中/普通图片不命中/大小越界不命中/
     多文件会话不命中/大小写不敏感）
   - 图片写回回环（sendImage → 对端写回 → 序列号抑制不再发）——
     **端到端 case 标记「仅本机自测」**（依赖 NSPasteboard 真环境，
     CI/沙箱跳过；判定与调度逻辑以 fake 注入单测覆盖）
   - 多选发送管道（多组并行、单组失败不影响其余、三态汇总含部分成功）
   - 队列调度（并发上限内并行、超限 queued、queued 取消=本地终态
     且无远端 cancel、进行中取消发 cancel）
   - 队列调度器与多选编排位于 AirLaneRuntimeCore（library target）：
     SelfTest 直接注入 fake 传输执行器断言调度与汇总行为，不依赖
     FileSender 网络栈
2. Windows：`dotnet build` 零 error + `dotnet test` 不低于基线
   （[TestMethod] 合计口径沿用 m2a）+ 新增测试：probe 图片读写
   （fake 注入）、图片判定（含单文件/上限/大小写口径）、多选编排
   （发送执行器假注入——LocalSendNode sealed 不可 fake，0.3a 计划
   评审 I2）、队列调度与取消分档
3. 残留门禁：品牌/上游痕迹 grep 零新增（词表沿用既有口径）

**实机项（本批不设门，随本批 issue 归档，统一验证时逐项勾销）**：

- Mac↔Win / Mac↔Mac / Win↔Win 图片剪贴板互发写回（三向矩阵）
- 双向同开图片同步 5 分钟无回环风暴
- 多选群发 N 台实测（含一台关机=部分成功）
- 队列压测：多选 5 台+大文件，观察排队/取消/重试链路
- 与官方 LocalSend 客户端互通：AirLane 剪贴板图片→官方端
  （预期：当普通文件保存，不写回——如实记录，不算缺陷）

## 不做的部分（明确排除）

- **断点续传**：v2 协议 upload 为单次 POST、无续传语义（无 offset/
  分段信令）——出局，且不引入私扩展预留位
- **私扩展协议**：不新增端点、不改 FileDto 字段语义；剪贴板识别
  全靠负载约定（含其固有歧义，见功能一）
- **出站暂停/恢复**：协议无暂停语义（恢复=整文件重传）；
  `paused` 状态在状态机中保留但 M3a 不启用、不出 UI
- **Windows 重试入口**：本批不做（仅 macOS），留后续批
- 批量「全部重试」、传输限速、传输并发上限配置面（K 取常量，
  不做用户可调）
- 剪贴板同步的非 PNG 格式透传（DIB/JPEG 原样转发）——统一转码 PNG

## 新命名入宪预告清单（先入宪后入库）

| 命名 | 端 | 含义 |
|---|---|---|
| `ClipboardWatcher` | Win | 剪贴板监听器（ClipboardTextWatcher 扩图片后改名，文本+图片双探测） |
| `TryGetImageAsync` / `TrySetImageAsync` | Win | IClipboardProbe 图片读写方法 |
| `isClipboardImagePayload` | mac | HTTPTransferServer 图片剪贴板负载判定（含会话级单文件检查） |
| `setContent(pngData:)`（重载） | mac | ClipboardService 图片写回 |
| `selectedDeviceGroupKeys`（复数）/ 存储键 `selected_device_group_keys_v3` | mac | 菜单设备多选集合 |
| `OutboundTransferQueue` | mac | 出站会话队列调度器（AirLaneRuntimeCore，fake 传输可注入，FileSender 薄壳化） |
| `MultiTargetSendCoordinator` | mac | 多选群发编排（AirLaneRuntimeCore：并行派发/失败隔离/三态汇总，闭包注入传输执行器） |
| `sendToSelectedGroups` | mac | main.swift 统一多目标发送入口薄壳（调 MultiTargetSendCoordinator；四处并行形态收敛点） |
| `outboundSessionLimit`（常量） | mac | FileSender/RuntimeCore 出站并发上限（建议 3） |
| `OutgoingTransferQueue` | Win | 出站会话队列调度器 |
| `SendTargetsSelection` | Win | 发送页多选集合状态（会话态） |

- 全部为技术标识（英文直白），符合宪章「结构换航空、动作直白」；
  隐喻不出现在代码标识（`transfer/queue/cancel/retry` 均直白词）
- 实施若与上表出入（如 Windows 队列并入 node 层），以实施时入宪为准

## 本地化键清单

**macOS（AirLaneLocalization 表，英文键→中文）**：

| 键（英文原文） | 中文 |
|---|---|
| `Clipboard image received from \(sender)` | 已接收来自 \(sender) 的剪贴板图片 |
| `Clipboard image sent to \(names)` | 剪贴板图片已发送至 \(names) |
| `No sendable content in the clipboard` | 剪贴板中没有可发送的内容 |
| `Copy text or an image on this Mac, then send it again.` | 在这台 Mac 上复制文本或图片后重试 |
| `Image too large to sync` | 图片过大未同步 |
| `Queued` | 排队中 |
| `Sending to \(n) devices...` | 正在发送至 \(n) 台设备… |
| `Send target: \(n) devices` | 发送目标：\(n) 台设备 |
| `\(succeeded)/\(count) devices succeeded` | \(succeeded)/\(count) 台设备成功 |
| `Transfer cancelled while queued` | 已取消排队中的传输 |
| `Row selected` | 已选中 |
| `Row not selected` | 未选中 |

- `Sending to \(n) devices...` 定为**显式键**：既有 `Sending to `
  前缀模式会把「3 devices…」当设备名拼接，中英混排，不复用模式兜底
- `Row selected`/`Row not selected` 为设备行 VoiceOver 勾选态朗读专用
  （0.3a 实施计划评审 C1 改名：原拟 `Selected`/`Not selected` 与既有
  「Selected:已选择」消费点撞键，改名后零耦合）
- 插值键机制（0.3a 实施计划评审 C3 定案）：表值存模板——保留
  `\(sender)`/`\(names)`/`\(n)`/`\(succeeded)`/`\(count)` 占位形态入表，
  消费端以 `replacingOccurrences(of:)` 逐占位替换

**Windows（六语言 resw，zh-CN/en 值先行、其余四语言随批补齐）**：

| 键 | zh-CN | en-US |
|---|---|---|
| `ClipboardImage`（复用既有键） | 剪贴板图片 | Clipboard image |
| `NotificationClipboardImageReceived` | 已接收来自 {device} 的剪贴板图片 | Received a clipboard image from {device} |
| `NotificationClipboardImageSent` | 剪贴板图片已发送至 {devices} | Clipboard image sent to {devices} |
| `ImageTooLargeToSync` | 图片过大未同步 | Image too large to sync |
| `SendTargetSelection` | 发送到已选 {count} 台设备 | Send to {count} selected devices |
| `SendTargetSelectionEmpty` | 勾选设备以群发 | Select devices to send |
| `TransferQueued` | 排队中 | Queued |
| `TransfersInProgress` | 进行中的传输 | Transfers in progress |
| `TransferCancelQueued` | 取消排队 | Cancel queued transfer |
| `ClipboardImageWriteFailed` | 无法把收到的图片写入剪贴板 | Could not copy the received image to the clipboard |

- 部分成功文案（0.3a 实施计划评审 I1 裁决）：复用既有
  `SendBroadcastPartial` 键（值与原拟新键 `SendPartialComplete` 逐字
  相同：`{success}/{count} 台设备成功` / `{success}/{count} devices
  succeeded`），本表不新增该键——清单 11→10 键

## 留给评审的关注点 / 待核实项

1. **官方剪贴板图片负载形态（已核实并裁定，2026-12-10 I4）**：官方
   形态为 `clipboard_<YYYY>-<MM>-<DD>_<HH>-<MM>.<png\|jpeg\|gif\|bmp>`
   （手动发送入口 `app/lib/util/native/file_picker.dart`，提交 a93155b3
   于 2023-10 引入并延续至 v1.19.0；扩展由字节魔数判定，MIME 按文件名
   推导 `image/png`/`image/jpeg`/`image/gif`/`image/bmp`）。**协调席
   裁定（I4）**：判定集扩第四形态——`clipboard_` 前缀 + png/jpg/jpeg/
   gif/bmp 扩展的宽化判定（不校验日期结构）；MIME 兼容集扩四类
   （png/jpeg/gif/bmp）；官方形态同样受 64MB 上限与单文件会话约束。
   文本判定集维持双口径现状（官方文本早期数字名 vs main 分支 UUID 名，
   双口径已兼容，核实未推翻）
2. **Windows 图片开关落点**：挂 `ScreenshotSync` 语义扩展 vs 并列新键
   （如 `ClipboardImageSyncEnabled`）——形态对应关系已定（双开关），
   键名落点留实施计划
3. **多选群发遇 PIN 的处理（已裁定）**：维持不弹 PIN、记 `pin_rejected`
   继续（评审确认对齐 Windows 广播先例 `UseSendTransfer.cs:286-292`）；
   macOS 落实路径＝FileSender 会话级 PIN 策略参数（见功能二）
4. **队列并发上限 K**：建议 3；多目标+多文件场景下的吞吐/公平权衡，
   可在实测后调整常量（不做配置面）
5. **macOS 多选与设备组粒度**：勾选粒度=设备组（fingerprint 合并组，
   组内多地址候选 fallback 保留现状逐候选独立 record）；确认无更细
   粒度需求
6. **Windows overlay 与「进行中」列表的分工**：焦点行 vs 全量列表的
   呈现边界（列表区落点：发送页内 vs 独立页），留实施计划出方案后
   评审
7. **Windows 剪贴板图片读写选型**：CF_DIBV5 vs 注册 PNG 格式优先级、
   WIC/WinRT 解码器选型——实施时报备，报备落点＝本稿「决策记录」章
   新增行（NAMING.md 为命名宪章不承载选型；0.3a 实施计划评审 M4 定案）
8. **dropZone 聚合进度**：多会话聚合（总字节比）vs 只显示当前活跃
   单会话——本稿定聚合（修单回调互串缺陷），若实施观感差可降级为
   「队列焦点行」，实施时报备
9. **RuntimeConfiguration 兼容**：图片同步复用既有
   `clipboardImageSyncEnabled` 字段（已存在，无 decode 兼容问题）；
   多选集合持久化键为新增 UserDefaults 键（v3），旧单选键做迁移读取
   ——迁移语义（默认=旧单选值）与迁移落点留实施计划
10. **SelfTest 环境已裁定**：图片写回回环端到端依赖真实剪贴板
    （NSPasteboard/Win32），标记「仅本机自测」；判定/调度/编排逻辑
    全部以 fake 注入单测覆盖（队列调度器与多选编排位于
    AirLaneRuntimeCore，见 I5/验收口径）
