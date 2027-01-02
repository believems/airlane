# 接收策略自动拒绝的可解释性反馈 — 设计稿

日期：2027-01-02 ｜ 分支：`doc/policy-decline-feedback` ｜ 域：shared（macOS + Windows），
HarmonyOS 仅列对齐增量

## 1. 问题

接收方对入向 `prepare-upload` 有两道独立的门：PIN 门（401，`?pin=` 查询参数）与接收策略门
（403，四档 `fullAccess / ask / trustedOnly / off`）。`ask` 档的非受信任发送方走「确认弹窗 +
通知快捷动作」双通道，拒绝时有动作日志；而 `trustedOnly` 与 `off` 档的自动拒绝（下称
**策略拒绝**）：接收端不通知、不记控制台活动、不弹窗，只在传输日志写一行（macOS
`HTTPTransferServer.swift:1369`）；发送端只拿到裸 403——macOS 显示「对方拒绝了本次传输」，
Windows 归并为「传输失败」（`TransferPresentation.cs:108-113`）。用户无法区分「对方手点拒绝」
「对方只接受受信任设备」「对方关闭了接收」，也无从得知自己这一侧曾经拦下过谁的传输。

## 2. 目标与边界

目标：**只补可解释性，不改策略语义**。(1) 接收端策略拒绝时给出用户可见反馈：系统通知 +
控制台活动（macOS）/ 诊断日志（Windows），文案区分「设备未受信任」（trustedOnly）与
「接收已关闭」（off）。(2) 接收端在 403 响应上附带可机器读取的原因标记；发送端读到标记时给
引导文案，读不到时维持通用拒绝文案。(3) 兼容性红线：官方 LocalSend 客户端零影响——它既不
读也不发该标记。(4) PIN 值在任何日志、通知、控制台记录、响应头中永不出现（项目铁律）。

非目标：不改四档裁决矩阵；不新增设置项（通知处置动作只新增通知动作，不新增开关）；
不处理指纹不匹配 403 与 PIN 401 的文案；`ask` 档手点拒绝仍为无标记 403。

## 3. 协议扩展：拒绝原因标记

### 3.1 形态

策略拒绝的 403 响应附带响应头 `X-AirLane-Decline-Reason: untrusted | receiving-off`。

| 线上值 | 触发档 | 含义 |
|---|---|---|
| `untrusted` | `trustedOnly` | 发送方指纹为空或不在接收方信任集合 |
| `receiving-off` | `off` | 接收方已关闭接收 |
| （无头） | `ask` 手点拒绝 / 官方 LocalSend / 旧版 AirLane | 通用拒绝 |

取值集合是封闭枚举，不做自由文本。**解析口径（双端发送端统一）**：取头值后修剪首尾
空白、大小写不敏感地全字匹配两枚线上值；nil、空、未知值一律按无头处理（走通用拒绝文案）。
宽容口径的原因：两端各自实现解析，不能让大小写或空白差异把可识别的拒绝降级成通用文案；
发送端只做识别不做安全裁决，宽容不引入风险。

### 3.2 响应头 vs JSON 响应体

**定稿：响应头。** (1) 机器可读原因码属于结构化元数据；macOS 发送端现有 403 分类靠响应体
`{"message"}` 做**多语言字符串匹配**（`PeerRefusal.fingerprintMismatchMessages`，6 语言 13 条，
`OutboundClientIdentity.swift:70-86`），上游措辞一变即失效——体通道脆弱性的仓内实证，不应
再加一条。(2) macOS 接收端 403 响应体是纯文本 `Forbidden` 却标 `Content-Type: application/json`
（`HTTPTransferServer.swift:1371`、`:2088`），改 JSON 体要动兼容面上的字节，加头是纯增量。
(3) 头名带 `X-AirLane-` 命名空间，自描述且不与官方字段撞名。

### 3.3 对官方 LocalSend 零影响的论证

HTTP/1.1 语义下接收方忽略不认识的头字段；官方客户端按状态码裁决，不解析自定义头，作为
接收方不会发该头，作为发送方收到带头 403 时状态码与响应体均与现在一致。标记只在「策略
拒绝」这一条路径上发出；PIN 401、指纹不匹配 403、`ask` 手点拒绝 403、上传令牌 403
（`HTTPTransferServer.swift:1429/1547/1670`）均不带。双端发出点：macOS 由 `HTTPRawResponse` 新增的
`headers`（默认空，`serialize()` 在 `Server:` 行后逐行输出）承载，403 分支按裁决原因填头；Windows 由
`PrepareOutcome.DeclineReason` 承载，`V2Server.PrepareUploadAsync`（`:284-289`）写头。

## 4. macOS 接收端反馈

本节的 403 发出点在「准入前置」增量（`docs/superpowers/specs/2026-01-02-admission-before-pin-design.md`）
中前移到 PIN 门之前；通知、控制台活动、节流与处置动作的规格以本节为准，不随发出点移动而变。

### 4.1 裁决结果携带原因

现状 `incomingRequestAdmission`（`main.swift:3153-3168`）返回 `Bool?`，`.some(false)` 分支
直接 `return false`（`:3180-3181`），原因在此时丢失。改后裁决纯函数下沉 RuntimeCore：
`IncomingAdmissionPolicy.verdict(policy:senderFingerprint:isTrusted:)` 返回三态
`IncomingAdmission`（`accepted` / `declined(PolicyDeclineReason)` / `needsConfirmation`），
`PolicyDeclineReason` 为 `String` 原始值枚举，rawValue **显式钉为 §3.1 线上值**（`case untrusted = "untrusted"`、
`case receivingOff = "receiving-off"`；kebab-case 不由枚举名派生，`"receivingOff"` 小写化并不等于线上值）。
矩阵不变：`fullAccess→accepted`；`off→declined(.receivingOff)`；`trustedOnly→` 指纹空或
未受信任 `declined(.untrusted)` 否则 `accepted`；`ask→` 受信任 `accepted` 否则 `needsConfirmation`。
`onTransferRequest` 闭包（`HTTPTransferServer.swift:168`）返回值由 `Bool` 改为 `TransferAdmission`
（`accepted` / `declined(PolicyDeclineReason?)`）：`nil` 为 `ask` 档手点拒绝（无标记），
非 `nil` 为策略拒绝（带标记）。

### 4.2 用户可见反馈

`shouldAcceptIncomingTransfer` 在 `.declined(reason)` 且 `reason != nil` 时：

1. **系统通知**（经 §4.3 节流；分类门控钉死 `transferResult`（决策记录②A），门控关闭时不通知
   也不记账）：`untrusted` → 标题「已拦截传输：设备未受信任」、正文「“{alias}” 尝试向你发送
   {count} 项内容。当前接收策略仅允许受信任设备。」；`receivingOff` → 标题「已拦截传输：接收已
   关闭」、正文「“{alias}” 尝试向你发送 {count} 项内容。本机接收已关闭。」英文正文按 count 取
   单复数（`item` / `items`，`main.swift:3423` 同口径），中文恒「项」。
2. **通知处置动作**（决策记录③A）：新建三个 `UNNotificationCategory`——`AirLanePolicyDeclineUntrusted`
   （动作「信任该设备」+「打开设置」）、`AirLanePolicyDeclineUntrustedNoFingerprint`（仅「打开设置」）、
   `AirLanePolicyDeclineReceivingOff`（动作「开启接收」+「打开设置」），按原因与指纹有无选投递，动作集在注册时固定
   （`NotificationService.swift:290-316` 先例）；`userInfo` 携带 `fingerprint`。**空指纹投递无「信任该设备」动作的
   变体**（否则空串会写进信任集，`main.swift:6178` 写路径）。`NotificationService` 增三个注入回调承接动作（形态对齐既有
   `incomingChannel`）：信任 → 信任集合并写入并持久化（按指纹合并，不依赖设备分组）；开启接收 → `setReceivePolicy(ask)`
   （`main.swift:6026`）；打开设置 → `openSettingsWindow`（`:7382`）。
3. **控制台活动**：`recordConsoleActivity(title: "Transfer blocked", detail: "Device not
   trusted · {alias}" | "Receiving is off · {alias}", symbolName: "hand.raised.fill", tone: .warning)`；
   标题登记进 `recordConsoleActivity` 的同题同细目去重集合（`main.swift:885-897` 既有机制），
   同一发送方反复触发只保留一行并置顶。
4. **传输日志**：既有「🚫 Transfer declined from X」追加原因标注 `(policy: untrusted | receiving-off)`；
   只含别名与原因码，不含 PIN、不含文件内容。

### 4.3 节流

| 项 | 规格 |
|---|---|
| 键 | `(归一化指纹, 原因)`；归一化复用 `PeerFingerprintNormalization.normalized`；空指纹用固定哨兵键 |
| 窗口与依据 | 同键 **10 分钟**内只通知一次。Windows 既有 `PeerPinNotice`（自动链路 PIN 拒收提示）采用 10 分钟窗；手动重试节奏通常在数十秒内，10 分钟可把一轮重试折叠为一次提示，又不像「每进程一次」那样让用户错过唯一提示后永远不再被告知 |
| 实现 | RuntimeCore 纯值类型 `PolicyDeclineNoticeThrottle`（时钟注入，形态对齐 `main.swift:10904` 的 `PeerPinNoticeDebounce`），SelfTest 可达。判定钉死：同键上次通知时刻距今 **≥ 600 秒即放行**（边界含等号）；过期键在访问时惰性清理；状态为进程内内存态，重启清零；字典上限 256 键，超限淘汰最旧键。控制台活动走 §4.2 同题去重，不另设窗口 |

### 4.4 PIN 零泄漏

PIN 门（`HTTPTransferServer.swift:1285-1291`）先于策略门（本件单独落地时的门序；准入前置合流后以准入前置稿 §2 门序为准）：
错 PIN 在 401 即返回，到不了策略拒绝分支；`TransferRequest` 无 PIN 字段（`:22-29`）。新增的日志标注、通知正文、
控制台细目、响应头四处数据源只有 `senderAlias`、`fileCount`、原因码，结构上无法携带 PIN。

## 5. Windows 接收端反馈与标记发出

### 5.1 现状

Windows 的策略裁决在 App 层 `IncomingTransferCoordinator.HandleRequest`（`:72-80`）：
`ReceiveAccessPolicy.Decide` 为 `Reject` 时 `DeclineSilentlyAsync` → `node.DeclineAsync(requestId)`；
Core 层 `OnPrepareAsync` 对「手点拒绝」与「策略拒绝」无法区分，统一回
`403 + CoreText.TransferDeclined`（`LocalSendNode.cs:895-900`）。接收端提示已部分存在：
`TrustedOnlyRejectionNotifier` 对 trustedOnly 档拒收发每设备每进程一次的通知（`Transfers`
分类门控）；`off` 档按既定口径保持静默（有单测钉死）。

### 5.2 改后

- 原因自 App 层传到线上：`IncomingTransferCoordinator` 在 Reject 时按 `ReceiveAccessPolicy.DeclineReason(mode)`
  （`Off→ReceivingOff`，其余 `Reject→Untrusted`）得到原因，经 `node.DeclineAsync(requestId, declineReason:)`
  → `IncomingDecision.DeclineReason` → `OnPrepareAsync` → `PrepareOutcome.DeclineReason` → `V2Server` 写头；
  Core 层新增公开枚举 `TransferDeclineReason { Unspecified, Untrusted, ReceivingOff }` 与线上值互转纯函数。
- 提示器改为 `ReceivePolicyRejectionNotifier`（承接 `TrustedOnlyRejectionNotifier`）：判据
  `IsPolicyRejection(decision, mode)` = `Reject && mode ∈ {TrustedOnly, Off}`；`NotifyOnce` 增 `reason`；
  节流由「每设备每进程一次」改为与 macOS 同规格的 10 分钟窗（键 = 指纹 + 原因，`OrdinalIgnoreCase`
  归一化口径不变）；`off` 档文案走新增键 `ReceivingOffRejectionTitle / Message`；门控沿用 `Transfers`
  分类，诊断日志沿用 `AppNotificationService.WriteDiagnostic`。`off` 档亦提示（决策记录①A），Windows
  既有「off 档保持静默」口径由本稿替换，钉死该口径的单测随 W3 改写。

## 6. Windows 发送端解析

链路：`V2HttpClient.PrepareUploadAsync`（`V2HttpClient.cs:75-76`，`response` 在作用域
内可直接读头）→ `TransferDeclinedException` → `LocalSendNode.cs:563-566`
`SendOutcome.Declined` → `CoreTransferOutcomeMapper.cs:20`
`OutgoingTransferResult.Declined` → 呈现。

| 层 | 改动 |
|---|---|
| Core | `TransferDeclinedException` 增 `Reason` 属性，`PrepareUploadAsync` 在 403 分支先读头再抛；`SendOutcome.Declined` 增 `Reason`。分类靠类型不靠消息文本，沿用 `IncomingContentException.Code` 的既有纪律（`TransferResponseExceptions.cs:20-24`） |
| App 映射 / 短码 | `OutgoingTransferResult.Declined(Guid TransferId, TransferDeclineReason Reason)`；短码新增 `declined-untrusted` / `declined-receiving-off`，`declined` 保留为通用拒绝；三处汇合点（`OutgoingTransferService.DescribeOutcome`、`OutgoingBatchRunner.FirstError`/`FailureCode`、`OutgoingHistoryStore.TryRecord`）统一经纯函数 `TransferPresentation.DeclineShortCode(reason)` 取值 |
| 单台 / 批路径 / 历史 | `ResultState`（`TransferPresentation.cs:108-113`）把 `Declined` 从三合一分支拆出按短码取文案；`BatchFirstFailureText` 新增两短码分支，批汇总首因（`allowPinPrompt=false`）与逐台失败清单同源取文案；历史行经 `OutgoingFailureText` → `BatchFirstFailureText` 自动获得引导文案 |

Windows 现状没有「对方拒绝了传输」这一通用拒绝文案（`Declined` 归并到「传输失败」）；
本稿补齐通用键 `SendDeclined`。

## 7. macOS 发送端解析

- 历史行呈现：`AirLaneSettingsView.swift:3982` 现直接显示持久化的 `failureMessage`（`main.swift:748` 自 `record.failure?.message` 填充），不消费原因码。改后行模型增 `failureCode`（同点自 `record.failure?.code` 填充），呈现改为 `localized(FailureReasonPresentation.messageKey(code: failureCode, message: failureMessage))`——呈现层单源取文案，持久化不动。

- `FileSender.HTTPResult`（`FileSender.swift:85-88`）新增 `headers: [String: String]`（头名
  小写），两处构造点（`:870`、`:903`）从 `HTTPURLResponse.allHeaderFields` 填充；403 分支
  （`:686-690`）按 §3.1 宽容口径取头值，构造 `SenderError.declined(Int, String?, PolicyDeclineReason?)`，
  全部模式匹配点补第三元。
- `PeerRefusal.failureCode(message:declineReason:)` 优先按原因落码
  `peer_declined_untrusted` / `peer_declined_receiving_off`，无原因时沿用既有 message 判定；
  历史持久化（`TransferCoordinator.finishDeclined(code:)`，`:205-215`）自动带码。
- `FailureReasonPresentation.messageKey(code:message:)`（`OutboundClientIdentity.swift:120`）
  新增两码 → 两文案键；批全败标题 `sendBatchFailureHeadline`（`main.swift:3831-3840`）新增
  两标题键；通知出口 `postTransferFailedNotification`（`:3542`）与批明细行 `sendBatchFailureLines`（`:3818`）无需改动。

## 8. 文案表

### 8.1 发送端引导文案（Windows `App.resw` × 6 语言）

| 键 | en-US | zh-CN | ja-JP | ko-KR | es-ES | fr-FR |
|---|---|---|---|---|---|---|
| `SendDeclinedUntrusted` | "{device}" only accepts transfers from trusted devices. Ask its owner to add this device to the trusted list, then send again. | 对方设备“{device}”仅接受受信任设备的传输，请先在对方设备上把本机加入信任列表后再发送。 | “{device}”は信頼済みデバイスからの転送のみ受け付けます。相手のデバイスでこの端末を信頼済みリストに追加してから、もう一度送信してください。 | “{device}”은(는) 신뢰할 수 있는 기기의 전송만 허용합니다. 상대 기기에서 이 기기를 신뢰 목록에 추가한 후 다시 보내세요. | “{device}” solo acepta transferencias de dispositivos de confianza. Pide a su propietario que añada este dispositivo a la lista de confianza y vuelve a enviar. | « {device} » n'accepte les transferts que des appareils de confiance. Demandez à son propriétaire d'ajouter cet appareil à la liste de confiance, puis réessayez. |
| `SendDeclinedReceivingOff` | Receiving is turned off on "{device}". Ask its owner to turn on receiving, then send again. | 对方设备“{device}”已关闭接收，请对方开启接收后再发送。 | “{device}”は受信がオフになっています。相手に受信をオンにしてもらってから、もう一度送信してください。 | “{device}”에서 수신이 꺼져 있습니다. 상대에게 수신을 켜 달라고 요청한 후 다시 보내세요. | La recepción está desactivada en "{device}". Pide a su propietario que la active y vuelve a enviar. | La réception est désactivée sur « {device} ». Demandez à son propriétaire de l'activer, puis réessayez. |
| `SendDeclined` | "{device}" declined the transfer. | 对方设备“{device}”拒绝了本次传输。 | “{device}”が転送を拒否しました。 | “{device}”에서 전송을 거부했습니다. | “{device}” rechazó la transferencia. | « {device} » a refusé le transfert. |

### 8.2 Windows 接收端 `off` 档提示（新增；trustedOnly 档沿用既有 `TrustedOnlyRejectionTitle/Message`）

| 键 | en-US | zh-CN | ja-JP | ko-KR | es-ES | fr-FR |
|---|---|---|---|---|---|---|
| `ReceivingOffRejectionTitle` | Transfer blocked | 已拦截传输 | 転送をブロックしました | 전송 차단됨 | Transferencia bloqueada | Transfert bloqué |
| `ReceivingOffRejectionMessage` | "{device}" tried to send you files, but receiving is off on this device. Turn on receiving in Settings to accept transfers. | “{device}”尝试向你发送文件，但本机已关闭接收。请在设置中开启接收后再试。 | “{device}”からファイルが送信されましたが、このデバイスは受信がオフです。設定で受信をオンにすると受け取れます。 | “{device}”에서 파일을 보내려 했지만 이 기기는 수신이 꺼져 있습니다. 설정에서 수신을 켜면 받을 수 있습니다. | "{device}" intentó enviarte archivos, pero la recepción está desactivada en este dispositivo. Actívala en Configuración para recibir transferencias. | « {device} » a tenté de vous envoyer des fichiers, mais la réception est désactivée sur cet appareil. Activez-la dans les paramètres pour recevoir des transferts. |

### 8.3 macOS（英文键 → 简体中文，`AirLaneLocalization.swift` 词典）

| 英文键 | 简体中文 | 用途 |
|---|---|---|
| Transfer blocked: device not trusted | 已拦截传输：设备未受信任 | 接收端通知标题 |
| Transfer blocked: receiving is off | 已拦截传输：接收已关闭 | 接收端通知标题 |
| “{alias}” tried to send you {count} item / items. Your receive policy only allows trusted devices. | “{alias}” 尝试向你发送 {count} 项内容。当前接收策略仅允许受信任设备。 | 接收端通知正文（untrusted；英文按 count 取 item / items） |
| “{alias}” tried to send you {count} item / items. Receiving is turned off on this Mac. | “{alias}” 尝试向你发送 {count} 项内容。本机接收已关闭。 | 接收端通知正文（receivingOff；英文按 count 取 item / items） |
| Transfer blocked / Device not trusted · {alias} / Receiving is off · {alias} | 已拦截传输 / 设备未受信任 · {alias} / 接收已关闭 · {alias} | 控制台活动标题 / 细目 |
| The peer only accepts transfers from trusted devices | 对方仅接受受信任设备的传输，请先在对方设备上信任本机后再发送 | 发送端通知正文 |
| Receiving is turned off on the peer | 对方已关闭接收，请对方开启接收后再发送 | 发送端通知正文 |
| The peer declined the transfer（既有） | 对方拒绝了本次传输 | 发送端通用拒绝 |
| Blocked: Trusted Devices Only / Blocked: Receiving Is Off | 被拦截：对方仅接受受信任设备 / 被拦截：对方已关闭接收 | 批全败标题（新增两键） |

## 9. 能力—入口—操作路径—权限对照表

| 能力 | 入口 | 操作路径 | 权限 / 门控 |
|---|---|---|---|
| 接收端被拦截告知（macOS） | 系统通知中心 | 通知中心查看；点「信任该设备」/「开启接收」/「打开设置」直接处置 | 通知母闸 + `transferResult` 分类开关 |
| 接收端被拦截记录（macOS） | 设置窗状态页「最近活动」 | 打开设置窗 → 状态页查看活动行 | 无门控 |
| 接收端被拦截告知（Windows） | 应用通知中心（不可用时降级托盘气泡） | 通知中心查看 | `NotificationGate.CanShow(Transfers)` |
| 发送端原因引导（双端，单台 / 批量） | 发送失败通知 / 会话状态行；批汇总通知 / 发送页批次汇总卡（Windows）/ 批全败面板（macOS） | 单台发送后看失败通知或状态行；群发后看汇总 | 传输结果分类开关 |
| 发送端原因留痕 / 诊断留痕 | 传输历史行；传输日志（macOS `logTransfer`）/ `AppNotificationService.WriteDiagnostic`（Windows） | 打开历史页；导出或查看日志 | 无门控；零 PIN |

## 10. HarmonyOS 对齐增量（后续批次，本批不实施）

现状：接收侧已有 `RejectBubble`（`ui/components/RejectBubble.ets`，每设备每会话首现气泡、其后降
级 Toast），由 `ReceiveCoordinator.authorize` 在 `REJECT` 时发 `reject:<fingerprint>` 事件触发
（`ReceiveCoordinator.ets:66-69`）。缺口与对齐：

1. **原因不分**：`evaluateAccess`（`core/security/AccessPolicy.ets`）把 `OFF` 与 `TRUSTED_ONLY` 都折叠
   为 `REJECT`，气泡文案固定「trusted devices only」（`reject_bubble_subtitle`）。对齐：事件 payload 扩为
   `reject:<fingerprint>:<reason>`（需同步 `docs/NAMING.md` 事件文法条目），`RejectBubble` 按 reason 取文案；
   `receiving-off` 不显示「信任此设备」动作。
2. **线上标记**：REJECT 路径经 `establishSession → buildPrepareUploadResponse` 回 403，但桥接面
   `TransportBridge.respondControl(reqId, statusCode, contentType, body)` 无响应头参数（`TransportBridge.ets:173`，
   `napi_glue.cpp` `RespondControlBinding` 校验 4 参）。对齐：`respondControl` 增可选 `extraHeaders`，连带
   `TransportBridgeFFI`、`FakeTransportBridge`、`trans_net/session.h` 待写响应结构与 `trans_core` 响应序列化；
   60 秒决策超时的 403 由 C++ 底座单源写回，不带标记。
3. **发送端解析**：`NativeOutboundClient` 消费的 `ExchangeOutcome`（`core/transfer/ExchangeOutcome.ets:6-17`）
   共 8 字段：`ok / fingerprintHex / fingerprintMatches / statusCode / responseText / bodyText / errorText / timedOut`，
   其中 `responseText` 是头＋体原始响应全文，403 归 `declined`。对齐：**可直接从 `responseText` 解析
   `X-AirLane-Decline-Reason`，无需改桥接**（替代路线：交换结果增结构化头字段）；403 + 头 →
   `declined-untrusted / declined-receiving-off`，`HistoryRecorder` 与 `DonePage` 按 reason 取文案，i18n 三键 ×
   `zh_CN / en_US / base` 三目录。

## 11. 给 Windows 席位的合同摘要

本节自洽，Windows 席位不读全文亦可照做；Windows 改动由 BOSS 直接安排 Windows 席位实施，协调席只实施 macOS 域并以本节与 §13 验收。

**1. 线上合同（发出与解析双向）**
- 头名精确为 `X-AirLane-Decline-Reason`，写出时用此拼写。
- 取值只有两个：`untrusted`（接收策略为 trustedOnly，且发送方指纹为空或不在信任列表）、`receiving-off`（接收策略为 off）。`TransferDeclineReason.WireValue` / `FromWire` 钉死这两个字面量，`ReceivingOff` 的线上值是 `receiving-off`（不由枚举名派生）。
- 只在「策略自动拒绝」的 prepare-upload 403 上发出；以下响应**不带**：指纹不匹配 403（`ClientFingerprintMismatch`）、ask 档用户手点拒绝 403、PIN 401、决策超时 408（仅 Windows 接收侧）。
- 解析（Windows 作为发送端读 Mac 发出的标记）：从 `response.Headers` 取值 → 修剪首尾空白 → 小写 → 与两值全字比较；取不到、空、未知值一律走通用拒绝文案。
- 状态码保持 403，响应体保持现状，不改。

**2. 承载链（复用既有类型，不另造平行通道）**
- 接收端：`IncomingTransferCoordinator.HandleRequest` Reject 分支 → `node.DeclineAsync(requestId, declineReason:)`（`LocalSendNode.cs:650`，新增可选参数）→ `IncomingDecision`（`Transfers/IncomingSession.cs:6`，新增 `DeclineReason` 字段）→ `OnPrepareAsync`（`:895-900`）→ `PrepareOutcome`（`V2Server.cs:21`，新增 `DeclineReason` 字段）→ `V2Server.PrepareUploadAsync`（`:284-289`）写头。
- 发送端：`V2HttpClient.PrepareUploadAsync`（`:75-76`）读头 → `TransferDeclinedException`（`TransferResponseExceptions.cs:17`，新增 `Reason`，分类靠类型不靠消息文本）→ `SendOutcome.Declined`（`Public/TransferOutcomes.cs:38`，新增 `Reason`）→ `OutgoingTransferResult.Declined`（`Models/TransferOperationResults.cs:30`）。
- 公开面变化后重算基线：`PublicApiBaselineTests.cs:11-17` 比对 `PublicApiSurface.Create(...)` 输出的 SHA-256 与 `PublicApiBaseline.txt`，把重算的 SHA-256 写回该 txt。

**3. 文案键（`windows/src/AirLane.App/Strings/*/App.resw` 六目录键集一致）**
- 复用既有、不新建：`TrustedOnlyRejectionTitle` / `TrustedOnlyRejectionMessage`（接收端「设备未受信任」提示，六语言已存在）。
- 新增发送端三条：`SendDeclinedUntrusted`（对方仅接受受信任设备 → 引导先被信任）、`SendDeclinedReceivingOff`（对方已关闭接收 → 引导开启）、`SendDeclined`（通用拒绝，替代现归并的「传输失败」）；占位符 `{device}`。
- 新增接收端两条：`ReceivingOffRejectionTitle` / `ReceivingOffRejectionMessage`（「接收已关闭」提示）。全部取值见 §8.1 / §8.2；短码 → 键的映射只在 `TransferPresentation.BatchFirstFailureText` 维护。

**4. 接收端提示**
- 既有 `TrustedOnlyRejectionNotifier` 扩展为 `ReceivePolicyRejectionNotifier`：判据 `Reject && mode ∈ {TrustedOnly, Off}`（`off` 档亦提示）；每（指纹, 原因）10 分钟窗一次；门控 `NotificationCategory.Transfers`；诊断走 `AppNotificationService.WriteDiagnostic`。

**5. 通知处置动作**
- `untrusted` 通知带「信任该设备」与「打开设置」；`receivingOff` 通知带「开启接收」与「打开设置」。按钮参数沿既有 `AddArgument("action", …)` 路由（`AppNotificationService.cs:195-208` 先例），分派在 `OnNotificationInvoked`（`:365-388`）的 `action` switch。
- 「信任该设备」：`AppNotificationActivation` union（`:7-25`）增 `TrustDevice(string Fingerprint)` 变体，消费侧 `UseShellActivations.cs:189-195` 增分支 → `TrustedDeviceStore.Trust(...)`（`Services/Devices/TrustedDeviceStore.cs:237`）。指纹经通知参数传入；**发送方指纹为空时不带该按钮**。
- 「开启接收」：增 `TurnOnReceiving` 变体 → `AppSettingsStore.Load()` → `with { ReceiveAccess = ReceiveAccessMode.Ask }` → `AppSettingsStore.Save`（`ReceivePage.cs:133` 同形态）。「打开设置」：增 `OpenSettings` 变体 → 导航到设置页（现有 `Open` 只还原主窗，不够）。

**6. 兼容红线与验收**
- 官方 LocalSend 零影响：它不发不读该头；Windows 向官方端发送被拒走 `SendDeclined` 通用文案；官方端向 Windows 发送被策略拒绝时，收到的状态码与响应体与现在一致。PIN 值零出现于响应头、日志、通知、测试断言文本。
- 验收：`cd windows && dotnet build && dotnet test`（需 Windows 环境）；联调项见 §13 第 2–5 条。

## 12. 已定档决策记录（BOSS 2026-01-02 定档）

| # | 事项 | 定档 | 理由 |
|---|---|---|---|
| ① | Windows `off` 档是否提示 | **A 统一提示**（双端对称，10 分钟窗节流） | 用户关闭接收后仍需知道「谁试图发送、为何失败」才能指导对端；Windows 既有「off 档保持静默」口径由本稿替换 |
| ② | macOS 接收端被拦截通知归属分类 | **A `transferResult`** | 与 Windows `Transfers` 同开关同语义 |
| ③ | 被拦截通知是否带处置动作 | **A 带处置动作**（信任该设备 / 开启接收 / 打开设置） | 一键闭环把「告知」变成「可处置」；不新增设置项，只新增通知动作 |
| ④ | Windows 通用拒绝文案 | 由「传输失败」改为「对方拒绝了本次传输」（`SendDeclined`） | 与 macOS 文案对齐；BOSS 已另行为 Windows 安排发送终态文案修复，口径一致 |

## 13. 验收口径

1. 纯函数单测（macOS `AirLaneRuntimeCoreSelfTests` / Windows 两个测试工程）：裁决矩阵四档 × 信任态全组合；线上值解析用**字符串字面量**钉死 `"untrusted"` / `"receiving-off"`（大小写不敏感、首尾空白容错、空、未知）；短码与文案键映射；节流窗口边界（窗内第二次拒绝、恰 600 秒边界放行、跨窗再通知、不同原因独立计数、门控关闭不记账、字典上限淘汰）；`HTTPRawResponse.serialize()` 带头输出与无头零变化。
2. 联调（macOS ↔ Windows 双向）：`trustedOnly` 档未信任发送 → 发送端「仅接受受信任设备」引导、
   接收端通知与活动行；`off` 档 → 「已关闭接收」引导；`ask` 档手点拒绝 → 通用拒绝文案且响应无
   标记头；正确 PIN + 策略拒绝 → 同上（PIN 门先过、策略门后拒——本件单独落地时的门序，准入前置合流后以准入前置稿 §2 为准）；
   错 PIN → 401，无标记、无通知；
   发送方指纹为空 + trustedOnly → 403 `untrusted`，通知不带「信任该设备」动作。
3. 兼容性：AirLane 向官方 LocalSend（手机端）发送并手点拒绝 → 通用拒绝文案；官方 LocalSend 向
   AirLane 发送被策略拒绝 → 官方端表现与改动前一致。
4. 节流：同一设备 10 分钟内连续 3 次被拒 → 恰 1 条通知、1 行活动；另一设备独立计数。
5. PIN 零泄漏：全部场景的传输日志、操作日志、通知正文、控制台活动、响应头中 grep 不到 PIN 值。
6. 平台：macOS 本机 `swift build` + 六个 SelfTests 实跑；Windows `dotnet build && dotnet test` 需
   Windows 环境（协调席 Mac 不可达），由 Windows 席位回执。

## 14. 命名入宪清单（实施时同步 `docs/NAMING.md`）

| 名称 | 域 | 语义 |
|---|---|---|
| `PolicyDeclineReason` / `IncomingAdmission` / `IncomingAdmissionPolicy.verdict` / `PolicyDeclineNoticeThrottle` / `policyDeclineNoticeInterval` | RuntimeCore 枚举 / 枚举 / 纯函数 / 纯值类型 / 常量 | 策略拒绝原因（rawValue 显式钉为线上值）；入向准入三态裁决（替代 `AppDelegate.incomingRequestAdmission` 的 `Bool?`）；策略拒绝通知节流（指纹 + 原因键，600 秒窗） |
| `TransferAdmission` / `HTTPRawResponse.headers` / `PeerRefusal.untrustedCode` / `receivingOffCode` / `AirLanePolicyDeclineUntrusted` / `AirLanePolicyDeclineUntrustedNoFingerprint` / `AirLanePolicyDeclineReceivingOff` / `trustFingerprint(_:)` | app 枚举 / 字段 / RuntimeCore 常量 / 通知 category 标识 / app 方法 | 接收决策回调返回值（`accepted` / `declined(PolicyDeclineReason?)`）；附加响应头（默认空）；`peer_declined_untrusted` / `peer_declined_receiving_off` 失败码；策略拒绝通知的三个 category；按指纹合并信任集的助手（自 `setPeerTrusted` 尾段抽出） |
| `TransferDeclineReason` / `X-AirLane-Decline-Reason` | Windows Core 公开枚举 / 协议扩展头 | 拒绝原因（`Unspecified / Untrusted / ReceivingOff`）与线上值互转；策略拒绝原因标记 |
| `ReceivePolicyRejectionNotifier`（承接 `TrustedOnlyRejectionNotifier`）/ `IsPolicyRejection` / `ReceiveAccessPolicy.DeclineReason` / `TransferPresentation.DeclineShortCode` | Windows 服务 / 纯函数 | 策略拒绝提示器与判据；拒绝原因 → 失败短码单源 |
