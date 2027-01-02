# 接收策略自动拒绝的可解释性反馈 — 实施计划

设计稿：`docs/superpowers/specs/2027-01-02-policy-decline-feedback-design.md`（下称「设计稿」，
章节号以该稿为准）。本计划只覆盖 macOS 与 Windows；HarmonyOS 对齐增量不在本计划内。

## 0. 总则

- 策略语义零变化：四档裁决矩阵、PIN 门判序、`ask` 档双通道裁决均不动。
- PIN 值零出现于日志、通知、控制台活动、响应头、测试断言文本（测试里用占位常量）。
- 新命名以设计稿 §14 为准，先入 `docs/NAMING.md` 再用（任务 D0，先于 M1）。
- 验收命令：
  - macOS：`cd macos && swift build`，随后逐个实跑
    `swift run AirLaneRuntimeCoreSelfTests`、`swift run AirLaneUpdaterSelfTests`、
    `swift run AirLaneDragHandoffSelfTests`、`swift run AirLaneAutomationSupportSelfTests`、
    `swift run AirLaneConsoleSupportSelfTests`、`swift run AirLaneDiscoverySupportSelfTests`
    （`swift test` 对 executableTarget 报 no tests found，不作验证口径）。
  - Windows：`cd windows && dotnet build && dotnet test`——**需 Windows 环境，协调席 Mac
    不可达**，由 Windows 席位执行并回执命令与结果。
- 设计稿 §12 决策已定档（①A 统一提示、②A `transferResult`、③A 带处置动作、④ Windows 通用拒绝文案），
  本计划按定档形态写死，无待定分支。
- 分工：协调席只实施 macOS 域（§1）；Windows 域（§2）由 BOSS 直接安排 Windows 席位实施，
  **不由协调席派子代理**，协调席按设计稿 §11 合同摘要与 §13 验收口径验收。
- 后继：本计划 macOS 线合流后，叠加「准入前置」增量（`docs/superpowers/plans/2027-01-02-admission-before-pin-plan.md`），
  该增量依赖本计划 M1 的 `IncomingAdmissionPolicy.verdict`。

## 1. macOS 域（分支 `feature/policy-decline-feedback-macos`）

### D0 命名登记（先于 M1）

落点：`docs/NAMING.md`。改动：按设计稿 §14 登记 macOS 域新名（`PolicyDeclineReason`、`IncomingAdmission` /
`IncomingAdmissionPolicy.verdict`、`PolicyDeclineNoticeThrottle` / `policyDeclineNoticeInterval`、
`TransferAdmission`、`HTTPRawResponse.headers`、`PeerRefusal.untrustedCode` / `receivingOffCode`、
`AirLanePolicyDeclineUntrusted` / `AirLanePolicyDeclineUntrustedNoFingerprint` / `AirLanePolicyDeclineReceivingOff`、`trustFingerprint(_:)`）。验收：全部新名在 NAMING.md 可 grep 到。

### M1 RuntimeCore 纯函数与常量

落点：`macos/Sources/AirLaneRuntimeCore/OutboundClientIdentity.swift`（`PeerRefusal`、`FailureReasonPresentation` 同文件）、`RuntimeConfiguration.swift`（`ReceivePolicy` 旁）、
新文件 `PolicyDeclineNoticeThrottle.swift`；测试 `macos/Tests/AirLaneRuntimeCoreSelfTests/main.swift`。

改动：
1. `public enum PolicyDeclineReason: String, Sendable { case untrusted = "untrusted"; case receivingOff = "receiving-off" }`——rawValue **显式钉为线上值**
   （kebab-case，不由枚举名派生；`"receivingOff".lowercased()` 不等于线上值）；`static let headerName = "X-AirLane-Decline-Reason"`；
   `init?(wireValue: String?)`（修剪首尾空白后小写全字匹配，nil/空/未知 → nil；与 Windows 发出端同口径，见设计稿 §3.1）。
2. `public enum IncomingAdmission: Equatable, Sendable { case accepted, declined(PolicyDeclineReason), needsConfirmation }` 与
   `public enum IncomingAdmissionPolicy { static func verdict(policy:senderFingerprint:isTrusted:) -> IncomingAdmission }`，矩阵照设计稿 §4.1。
3. `PeerRefusal` 新增 `untrustedCode = "peer_declined_untrusted"`、`receivingOffCode = "peer_declined_receiving_off"`；`failureCode(message:declineReason:)`：
   有原因按原因落码，无原因沿用既有 message 判定；原 `failureCode(message:)` 保留为传 `nil` 的薄壳。
4. `FailureReasonPresentation` 新增 `untrustedKey`、`receivingOffKey`（文案键见设计稿 §8.3）并在 `messageKey(code:message:)` 接入两码。
5. `public struct PolicyDeclineNoticeThrottle: Sendable`：`policyDeclineNoticeInterval: TimeInterval = 600`；
   `mutating func shouldNotify(fingerprint:reason:notificationsEnabled:now:) -> Bool`；键 = (`PeerFingerprintNormalization.normalized(fingerprint)` 为空时用
   `"<no-fingerprint>"`, reason)。判定钉死：同键上次通知距今 ≥ 600 秒即放行（边界含等号）；访问时惰性清理过期键；字典上限 256 键，超限淘汰最旧键；进程内内存态。

TDD：先写 `testPolicyDeclineReasonWireParsing`——用**字符串字面量**断言 `PolicyDeclineReason.untrusted.rawValue == "untrusted"` 与
`.receivingOff.rawValue == "receiving-off"`，再覆盖大小写不敏感 / 首尾空白容错 / nil / 未知；`testIncomingAdmissionVerdict`（四档 × {空指纹, 未信任, 信任}
全组合 12 案）；`testPeerRefusalFailureCodeWithDeclineReason`（有原因优先、无原因回落、指纹不匹配文案仍命中）；`testFailureReasonPresentationPolicyDecline`；
`testPolicyDeclineNoticeThrottle`（首见放行 / 窗内第二次拒绝 / 恰 600 秒边界放行 / 跨窗放行 / 异原因独立 / 空指纹哨兵 / 门控关不记账 / 字典上限淘汰最旧键）；
注册到 SelfTests 入口清单；运行确认红，实现后绿。

验收：`swift run AirLaneRuntimeCoreSelfTests` 全绿。

### M2 接收端响应头与回调契约

落点：`macos/Sources/AirLane/Service/HTTPTransferServer.swift`；`main.swift` 三处
`setOnTransferRequest` 消费点（`:4605` 生产接线、`:8555` 与 `:9090` 自检台）。

改动：
1. `HTTPRawResponse` 新增 `var headers: [String: String] = [:]`；`serialize()` 在 `Server:`
   行后逐行输出 `"\(name): \(value)\r\n"`，空字典时输出零变化。
2. 新增 `enum TransferAdmission: Sendable { case accepted; case declined(PolicyDeclineReason?) }`；
   `onTransferRequest` 与 `setOnTransferRequest` 的类型改为 `(TransferRequest) async -> TransferAdmission`；
   三处消费点：生产接线返回裁决结果，两处自检台改返回 `.accepted`。
3. `admitUpload`：`if case .declined(let reason) = verdict` → 日志追加 `(policy: …)` →
   403 响应 `headers: reason.map { [PolicyDeclineReason.headerName: $0.rawValue] } ?? [:]`。

TDD：`HTTPRawResponse` 属 app target，经 `main.swift` 自检台加一条用例（带头序列化含
`X-AirLane-Decline-Reason: untrusted` 行；无头序列化与既有字节一致；`Content-Length`
仍只计 body）。自检台用例注册入口**未确认**——确认方法：在 `main.swift` grep
`SelfTestDecisionCounter` 找到相邻用例的注册处照抄。

验收：`swift build` 通过；既有自检台用例不回归。

### M3 接收端用户反馈

落点：`macos/Sources/AirLane/main.swift`（`incomingRequestAdmission` `:3153-3168`、`shouldAcceptIncomingTransfer` `:3170-3185`、`setPeerTrusted` `:6156-6181`、
`recordConsoleActivity` `:871`）、`Service/NotificationService.swift`（`notificationCategories()` `:290-316`、`handleNotificationResponse` `:251-277`）。

改动：
1. 删除 `incomingRequestAdmission`，`shouldAcceptIncomingTransfer` 改为返回 `TransferAdmission`：`verdict == .accepted` → `.accepted`；
   `.needsConfirmation` → `requestIncomingTransferDecision` 为 true 则 `.accepted` 否则 `.declined(nil)`；`.declined(let reason)` → 调
   `notifyPolicyDeclined(request, reason)` 后 `.declined(reason)`。
2. 新增 `notifyPolicyDeclined(_ request: TransferRequest, _ reason: PolicyDeclineReason)`：
   - `policyDeclineNoticeThrottle.shouldNotify(fingerprint: request.senderFingerprint, reason:, notificationsEnabled: runtimeConfiguration.isNotificationEnabled(.transferResult), now: Date())`
     为真时发通知：`untrusted` → 标题键 `Transfer blocked: device not trusted`、正文「“{alias}” tried to send you {count} item / items. Your receive policy only allows trusted devices.」；
     `receivingOff` → `Transfer blocked: receiving is off` / 「… Receiving is turned off on this Mac.」。中文正文恒「{count} 项内容」；英文按 count 取 `item` / `items`（`main.swift:3421-3423` 同形态）。
   - 通知 category：新建 `AirLanePolicyDeclineUntrusted`（「信任该设备」+「打开设置」）、`AirLanePolicyDeclineUntrustedNoFingerprint`（仅「打开设置」）、
     `AirLanePolicyDeclineReceivingOff`（「开启接收」+「打开设置」），在 `notificationCategories()` 注册（动作集注册时固定，语言切换随既有重建）；按原因与指纹有无选
     category 投递；`userInfo["fingerprint"]` 携带发送方指纹。**空指纹投递 NoFingerprint 变体**——否则空串会经 `:6178` 写进 `trustedPeerFingerprints`。
   - `NotificationService` 增三个注入回调（形态对齐既有 `incomingChannel`）：`onPolicyTrust(fingerprint:)`、`onPolicyTurnOnReceiving`、`onPolicyOpenSettings`；
     `handleNotificationResponse` 按动作标识路由。App 侧接线：信任 → 新增 `trustFingerprint(_:)`（把 `setPeerTrusted` `:6170-6180` 的合并 + 持久化 + 刷新尾段
     抽成共享助手，按指纹合并进 `trustedPeerFingerprints`，不依赖设备分组）；开启接收 → `setReceivePolicy(ReceivePolicy.ask.rawValue)`（`:6026`）；
     打开设置 → `openSettingsWindow(nil)`（`:7382`）。
3. 控制台活动：`recordConsoleActivity(title: "Transfer blocked", detail: <按原因>, symbolName: "hand.raised.fill", tone: .warning)`；把 `"Transfer blocked"`
   加入一个同题同细目去重标题集合（照 `:885-897` 的 `connectivityConsoleActivityTitles` 形态）。
4. `logUserAction` 不接：策略拒绝不是用户动作。
5. **自检台改写（不得删除用例）**：`main.swift:8519-8543` 的 8 条 guard（含 `:8542-8544` 外层收口 guard，错误码 48–55）整体改写为断言 `IncomingAdmissionPolicy.verdict`
   的 4 个形态（`.accepted` / `.declined(.receivingOff)` / `.declined(.untrusted)` / `.needsConfirmation`），错误码 48–55 保留原编号语义。

TDD：节流与文案映射已由 M1 覆盖；本任务以自检台用例验证 `.declined(.untrusted)` 路径产生一条通知投递调用与一条活动记录，以及空指纹变体不含「信任该设备」
动作（注入假 `NotificationService` 形态，若既有自检台无此注入面则记为「本机手工验证」并在回执注明）。

验收：`swift build`；全部自检台用例（含改写后的 `ASK_TRUSTED_ADMISSION`）通过；活体验证清单：trustedOnly 档未信任设备发送 → 通知（带「信任该设备」）+ 活动行；
`off` 档 → 通知（带「开启接收」）+ 活动行；发送方指纹为空 + trustedOnly → 通知仅「打开设置」；点「信任该设备」后该设备再发 → 直接接收；点「开启接收」→
策略切到 ask；10 分钟内重发 → 不再通知、活动行仍一行。

### M4 发送端解析

落点：`macos/Sources/AirLane/Service/FileSender.swift`（`HTTPResult` `:85`、构造点 `:870/:903`、
403 分支 `:686-690`、`declineFailureCode` `:995`、`declineMessage` `:1002`、`failureCode(from:)` `:1049`、
`errorDescription` `:105`）、`main.swift`（`sendBatchFailureHeadline` `:3831-3840`、传输行模型填充 `:748`）、
`UI/AirLaneSettingsWindowController.swift:100`（行模型 `failureMessage`）、`UI/AirLaneSettingsView.swift:3982`（历史行呈现）。

改动：
1. `HTTPResult` 新增 `headers: [String: String]`（头名小写）；两处构造点从
   `(response as? HTTPURLResponse)?.allHeaderFields` 折叠。
2. `SenderError.declined(Int, String?, PolicyDeclineReason?)`；403 分支先取
   `PolicyDeclineReason(wireValue: result.headers["x-airlane-decline-reason"])`；模式匹配点补第三元
   的位置为 `:995`、`:1002`、`:1054` 与 `errorDescription` `:105`（`:987` 的 `isDecline` 只判 case 不解包，无需改）。
3. `declineFailureCode` / `failureCode(from:)` 调 `PeerRefusal.failureCode(message:declineReason:)`。
4. `sendBatchFailureHeadline`：`peer_declined_untrusted` → `Blocked: Trusted Devices Only`、
   `peer_declined_receiving_off` → `Blocked: Receiving Is Off`。
5. 历史行消费原因码：行模型增 `failureCode: String?`（`main.swift:748` 同点自 `record.failure?.code` 填充）；
   `AirLaneSettingsView.swift:3982` 改为 `AirLaneText(AirLaneLocalization.localized(FailureReasonPresentation.messageKey(code: transfer.failureCode, message: transfer.failureMessage)))`；
   `failureCode == nil` 时维持原 `failureMessage` 直显。持久化不动。

TDD：`PeerRefusal`/`FailureReasonPresentation` 已由 M1 覆盖；自检台加一条
`SenderError.declined(403, nil, .untrusted)` → `FileSender.failureCode(from:) == "peer_declined_untrusted"`，
以及行模型 `failureCode == "peer_declined_untrusted"` 时 `messageKey` 返回 untrusted 文案键。

验收：`swift build`；手工：向 trustedOnly 档 Windows 发送 → 通知正文为「对方仅接受受信任设备…」。

### M5 本地化词条

落点：`macos/Sources/AirLane/UI/AirLaneLocalization.swift` 的 `simplifiedChinese` 词典。

改动：按设计稿 §8.3 加入全部新键（接收端通知标题两条、正文两条、控制台三条、发送端正文两条、
批全败标题两条）；既有 `The peer declined the transfer` 不动。

验收：语言切简体中文后上述面全部呈中文；切英文回落键本身。

## 2. Windows 域——Windows 席位承接件（BOSS 已直接安排，不由协调席派子代理实施）

本节任务拆解与验收命令供 Windows 席位自验、协调席验收。合同单源为设计稿 §11，承载链复用
既有类型（`IncomingDecision` / `PrepareOutcome` / `TransferDeclinedException` / `SendOutcome.Declined`），
不另造平行通道；分支名由 Windows 席位按 `feature/<描述>` 纪律自定。

### W1 Core：原因枚举与发送端读头

落点：`windows/src/LocalSendDotNet.Core/Transport/TransferResponseExceptions.cs`、`Transport/V2HttpClient.cs:75-76`、
`Public/TransferOutcomes.cs:38`、`windows/tests/LocalSendDotNet.Core.Tests/TransferDeclineReasonTests.cs`（新）、`PublicApiBaseline.txt`。

改动：`public enum TransferDeclineReason { Unspecified, Untrusted, ReceivingOff }` + `WireValue` / `FromWire(string?)`——
`WireValue` **钉死字面量** `"untrusted"` / `"receiving-off"`（kebab-case，不由枚举名派生），`FromWire` 修剪首尾空白后
小写全字匹配，null/空/未知 → Unspecified；`TransferDeclinedException(TransferDeclineReason reason)` + `Reason`；
`PrepareUploadAsync` 403 分支 `response.Headers.TryGetValues("X-AirLane-Decline-Reason", …)` 后抛带原因异常；
`SendOutcome.Declined(Guid TransferId, TransferDeclineReason Reason)`；`LocalSendNode.cs:565` 传 `exception.Reason`。
公开面变化后重算基线：`PublicApiBaselineTests.cs:11-17` 比对 `PublicApiSurface.Create(...)` 输出的 SHA-256 与
`PublicApiBaseline.txt`，把重算的 SHA-256 写回该 txt。

TDD：`WireValue` / `FromWire` 用例（字面量钉死 / 大小写不敏感 / 首尾空白 / null / 未知）与 `SendOutcome.Declined` 携 Reason；红→绿。

### W2 Core：接收端原因透传与写头

落点：`Transfers/IncomingSession.cs:6`、`LocalSendNode.cs`（`DeclineAsync` `:650`、`OnPrepareAsync` `:895-900`）、`Transport/V2Server.cs:21` 与 `:284-289`。

改动：`IncomingDecision(bool Accepted, AcceptTransferOptions? Options, TransferDeclineReason DeclineReason = Unspecified)`；
`DeclineAsync(Guid requestId, CancellationToken cancellationToken = default, TransferDeclineReason declineReason = Unspecified)` 写入
`session.Decision`；`OnPrepareAsync` 拒绝分支把原因放进 `PrepareOutcome(…, TransferDeclineReason DeclineReason = Unspecified)`；
`V2Server.PrepareUploadAsync` 在 `Unspecified` 之外写 `context.Response.Headers[...]`。

TDD：`NodeIntegrationTests` 加「带原因 DeclineAsync → 响应头线上值」与「无原因 DeclineAsync → 无该头」两案；基线重算。

### W3 App：接收端提示器

落点：`Services/Transfers/TrustedOnlyRejectionNotifier.cs`（改名 `ReceivePolicyRejectionNotifier.cs`）、`IncomingTransferCoordinator.cs:72-80`、
`ReceiveAccessPolicy.cs`、`tests/AirLane.App.WinUI.Tests/Transfers/TrustedOnlyRejectionNotifierTests.cs`（改名同族）。

改动：判据改 `IsPolicyRejection`（`Reject && mode is TrustedOnly or Off`，`off` 档亦提示——决策记录①A，钉死旧「off 静默」口径的断言随本任务改写）；
`NotifyOnce` 增 `reason`；节流改 10 分钟窗（键指纹 + 原因，`DateTimeOffset` 注入时钟，≥ 600 秒放行、访问时惰性清理、字典上限 256）；
`ReceiveAccessPolicy.DeclineReason(mode)`；`DeclineSilentlyAsync` 透传 `node.DeclineAsync(…, declineReason:)`；`off` 档文案键 `ReceivingOffRejectionTitle/Message`。

TDD：改写既有五个用例（判据四案改为 off 也触发 / 10 分钟窗边界 / 分类门控关不记账 / 母闸关不记账 / 投递失败不回滚会话记忆），先红后绿。

### W4 App：发送端解析与文案

落点：`Models/TransferOperationResults.cs:30`、`Services/Transfers/CoreTransferOutcomeMapper.cs:20`、`TransferPresentation.cs`（`ResultState` `:108-113`、
`BatchFirstFailureText` `:124`）、`OutgoingBatchRunner.cs:102-127`、`OutgoingTransferService.cs:80`、`Services/History/OutgoingHistoryStore.cs:129`、
`tests/…/Transfers/TransferPresentationTests.cs`、`tests/…/Transfers/OutgoingHistoryStoreTests.cs:128`。

改动：`OutgoingTransferResult.Declined(Guid TransferId, TransferDeclineReason Reason)`；mapper 透传；`TransferPresentation.DeclineShortCode(reason)`
单源产出 `declined-untrusted / declined-receiving-off / declined`，三处短码汇合点统一调用；`ResultState` 拆出 `Declined` 分支按短码取文案
（带 `{device}`）；`BatchFirstFailureText` 新增 `declined-untrusted → SendDeclinedUntrusted`、`declined-receiving-off → SendDeclinedReceivingOff`、
`declined → SendDeclined`；`peer-busy`/`failed` 维持 `TransferFailed`。

TDD：`TransferPresentationTests` 加短码映射、三短码文案、`ResultState` 文案；`OutgoingHistoryStoreTests.cs:128` 同族加 `ReceivingOff` / `Untrusted`
两案（落库短码带原因）；红→绿。

### W5 资源与文档

落点：`windows/src/AirLane.App/Strings/{en-US,zh-CN,ja-JP,ko-KR,es-ES,fr-FR}/App.resw`、`docs/NAMING.md`。

改动：按设计稿 §8.1 / §8.2 加入五键 × 6 语言（`TrustedOnlyRejectionTitle/Message` 不动）；把设计稿 §14 中 Windows 域命名
（`TransferDeclineReason`、`X-AirLane-Decline-Reason`、`ReceivePolicyRejectionNotifier` 等）登记进 `docs/NAMING.md`，并更新既有
`TrustedOnlyRejectionNotifier` / `IsTrustedOnlyRejection` 两行。

验收：`dotnet build && dotnet test`；六目录键集合一致（既有资源键齐平纪律）。

### W6 App：通知处置动作（决策记录③A）

落点：`Services/Activation/AppNotificationService.cs`（`AppNotificationActivation` union `:7-25`、`AddArgument` / `AddButton` 形态 `:195-208`、
`OnNotificationInvoked` 分派 `:365-388`）、`Hooks/Shell/UseShellActivations.cs:189-195`（union 消费）、`Services/Devices/TrustedDeviceStore.cs:237`（`Trust`）、
`ReceivePolicyRejectionNotifier.cs`（W3 产物）、既有测试 `tests/AirLane.App.WinUI.Tests/Transfers/NotificationAcceptRoutingTests.cs`（追加同族用例）。

改动：union 增 `TrustDevice(string Fingerprint)`、`TurnOnReceiving`、`OpenSettings` 三变体；`action` switch 增 `"policy-trust"`（参数
`fingerprint`）、`"policy-turn-on-receiving"`、`"policy-open-settings"`；提示器按原因构造按钮：`untrusted` 且指纹非空 → 「信任该设备」+
「打开设置」，`untrusted` 且指纹为空 → **仅「打开设置」**（防空串入信任集），`receivingOff` → 「开启接收」+「打开设置」；`UseShellActivations`
增三条消费：`TrustDevice` → `TrustedDeviceStore.Trust(...)`；`TurnOnReceiving` → `AppSettingsStore.Load()` → `with { ReceiveAccess =
ReceiveAccessMode.Ask }` → `Save`（`ReceivePage.cs:133` 同形态）；`OpenSettings` → 导航到设置页（现有 `Open` 只还原主窗）。

TDD：`NotificationAcceptRoutingTests` 加：三 action 串各映射到正确变体；`policy-trust` 缺 `fingerprint` 或为空 → 落 `Open` 而非 `TrustDevice`；
提示器对空指纹构造的通知不含信任按钮。红→绿。

验收：`dotnet build && dotnet test`；手测：trustedOnly 档拒收通知点「信任该设备」→ 该设备再发直接接收；`off` 档拒收通知点「开启接收」→ 设置切到 Ask。

## 3. 跨端联调 V1（macOS 席位执行）

按设计稿 §13 第 2–5 条逐项执行并回执：双向 trustedOnly / off / ask 手点拒绝 / 正确 PIN +
策略拒绝 / 错 PIN；官方 LocalSend 手机端两向零影响；10 分钟内三次重发恰一条通知；
全部日志与通知 grep 不到 PIN 值。

## 4. 文档同步 D1（macOS 线收尾）

落点：`docs/NAMING.md`。改动：核对 D0 登记的 macOS 域新名与最终代码一致（实施中若另有跨模块消费的
私有符号被提升，在此补录）；Windows 域命名由 Windows 席位随 W5 登记。

## 5. 任务顺序与依赖

macOS 线（协调席）：D0 → M1 → M2 → M3 → M4 → M5 → D1，线性；Windows 线（Windows 席位）：
W1 → W2 → W3 → W4 → W5 → W6，线性。两线以设计稿 §11 合同为唯一耦合点，可并行开工；V1 在两线
均合流后由协调席执行。macOS 线完成只推 Gitee 开发分支，由协调席拉取评审；Windows 线按其
既有流程推 Gitee 分支并回执，协调席拉取后按 §2 验收命令与 §11 合同逐条验收。
