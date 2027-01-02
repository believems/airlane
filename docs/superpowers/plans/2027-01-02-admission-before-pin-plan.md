# 准入前置：接收策略裁决先于 PIN 门 — 实施计划

设计稿：`docs/superpowers/specs/2027-01-02-admission-before-pin-design.md`（下称「设计稿」）。本增量叠在
拒绝反馈件（`docs/superpowers/plans/2027-01-02-policy-decline-feedback-plan.md`，下称「反馈计划」）之上：
依赖反馈计划 M1 的 `IncomingAdmissionPolicy.verdict`、M3 的 `notifyPolicyDeclined` 与 W2 的
`PrepareOutcome.DeclineReason` 写头路径。

## 0. 总则

- 实施顺序：macOS 先合流反馈计划（M1–M5），再叠加本计划 P1–P3；Windows 在反馈计划 W1–W6 之上叠加 X1–X2。
- 策略语义零变化：四档矩阵、PIN 比对逻辑、`ask` 档确认流程均不动，只移动策略裁决相对 PIN 门的位置。
- PIN 值零出现于日志、通知、响应头、测试断言文本（自检台用占位常量）。
- 验收命令：macOS `cd macos && swift build` + 六个 SelfTests 实跑（清单同反馈计划 §0）；Windows
  `cd windows && dotnet build && dotnet test`——**需 Windows 环境，协调席 Mac 不可达**。
- 分工：协调席只实施 macOS 域（§1）；Windows 域（§2）由 BOSS 直接安排 Windows 席位实施，协调席按设计稿 §6
  与 §10 验收。

## 1. macOS 域（分支 `feature/admission-before-pin-macos`，自合流后的 main 拉）

### P1 服务端门序重排与 PIN 前裁决回调

落点：`macos/Sources/AirLane/Service/HTTPTransferServer.swift`（`handlePrepareUpload` `:1281-1298`、
`admitUpload` `:1310-1372`、回调声明区 `:168` 附近、`setOnTransferRequest` `:185-187` 附近）。

改动：
1. 新增 `var onPolicyAdmission: (@Sendable (TransferRequest) async -> IncomingAdmission)?` 与
   `func setOnPolicyAdmission(_:)`。
2. `handlePrepareUpload` 重排为：解码（失败 → 400）→ **把 `admitUpload` `:1312-1323` 的三条 413 校验（文件数 ≤ 512、元数据、
   总大小）与 `:1318-1324` 的请求摘要计算（别名 / 文件数 / 总大小 / 文件名，`TransferRequest` 的构造输入；字面构造在 `:1356-1363`）
   移到此处**，位于解码之后、`onPolicyAdmission` 之前，并在此构造 `TransferRequest` → `await onPolicyAdmission?(request)`：
   `.declined(let reason)` → 日志「🚫 Transfer declined from X (policy: …)」+ `HTTPRawResponse(statusCode: 403, body: "Forbidden", headers: [PolicyDeclineReason.headerName: reason.rawValue])`
   直接返回 → 否则进入既有 PIN 门（`onPinValidation`，401）→ `admitUpload`。
3. `admitUpload` 删除已上移的 413 校验段与摘要计算段，改为接收已构造的 `TransferRequest`（Web share 路径同样先经 413 校验
   再传入）；保留 PIN 门后的 `onTransferRequest` 再裁决与 `.declined` 兜底路径不变。
4. Web share 路径 `prepareUploadForWebShare`（`:1305-1308`）不接 `onPolicyAdmission`。

TDD（自检台，`main.swift` 自检台 harness；既有 PIN 门用例 `:8640-8660` 附近以 `setOnPinValidation` 捕获
`?pin=` 值，照此形态注入策略与 PIN）——按设计稿 §10 矩阵逐案断言状态码、响应头、PIN 捕获序列、决策计数、
传输记录数：

| 用例 | 策略 / 信任 / PIN | 期望 |
|---|---|---|
| 未受信任 + 错 PIN | trustedOnly / 未信任 / 设 PIN | 403，头 `untrusted`，PIN 捕获为空，无记录 |
| 未受信任 + 对 PIN | trustedOnly / 未信任 / 设 PIN | 403，头 `untrusted`，PIN 捕获为空 |
| 受信任 + 错 PIN | trustedOnly / 信任 / 设 PIN | 401，无头，PIN 捕获 1 次，无记录 |
| 受信任 + 对 PIN | trustedOnly / 信任 / 设 PIN | 200，PIN 捕获 1 次，记录 1 条 |
| ask + 错 PIN | ask / 未信任 / 设 PIN | 401，无头，无决策回调 |
| ask + 对 PIN | ask / 未信任 / 设 PIN | 决策回调 1 次（确认流程） |
| off 任意 | off / 任意 / 设 PIN | 403，头 `receiving-off`，PIN 捕获为空 |
| trustedOnly 空指纹 | trustedOnly / 空指纹 / 设 PIN | 403，头 `untrusted`，PIN 捕获为空 |
| 坏请求体 | 任意 / 设 PIN | 400，无头，PIN 捕获为空 |
| 非法元数据（0 文件 / 超大 totalSize）+ 策略必拒 | off / 设 PIN | 413，无头，PIN 捕获为空，无记录（413 先于策略裁决） |
| 钩子未注入 | 任意 / 设 PIN | 与反馈计划合流后行为一致（PIN 门 → 策略门） |

先写用例确认红，实现后绿。验收：`swift build`；既有自检台用例（含 PIN 门用例）不回归。

### P2 App 接线

落点：`macos/Sources/AirLane/main.swift`（`setOnTransferRequest` 接线 `:4605`、`shouldAcceptIncomingTransfer`
`:3170-3185`；反馈计划 M3 产物 `notifyPolicyDeclined`）。

改动：
1. 新增 `private func policyAdmission(_ request: TransferRequest) async -> IncomingAdmission`：
   `IncomingAdmissionPolicy.verdict(policy: runtimeConfiguration.receivePolicy, senderFingerprint: request.senderFingerprint,
   isTrusted: !request.senderFingerprint.isEmpty && isTrustedFingerprint(request.senderFingerprint))`；
   `.declined(let reason)` → 调 `notifyPolicyDeclined(request, reason)` 与控制台活动（反馈计划 M3 规格）后返回裁决。
2. 生产接线处 `await transferServer.setOnPolicyAdmission { [weak self] request in await self?.policyAdmission(request) ?? .accepted }`
   ——`self` 已释放时等价于未注入钩子（回到 PIN 门 → 再裁决兜底），不得改为 `.declined`。
3. `shouldAcceptIncomingTransfer` 改为再跑一次 `IncomingAdmissionPolicy.verdict`（纯裁决，不经 `policyAdmission`）——
   `.accepted` → `.accepted`；`.needsConfirmation` → `requestIncomingTransferDecision`；`.declined(let reason)` →
   `notifyPolicyDeclined` + `.declined(reason)`。同一节流器保证 PIN 前后两次拒绝不双通知。

验收：`swift build`；自检台 P1 用例通过。

### P3 活体验证

Mac 策略 trustedOnly、设 PIN、Windows 未受信任：Windows 发送 → 不弹 PIN、直接「对方仅接受受信任设备…」引导；
Mac 侧通知（带「信任该设备」）+ 活动行；点「信任该设备」后 Windows 再发 → 弹 PIN → 输对 → 直接接收。
策略 off：任意设备发送 → 直接「对方已关闭接收…」。策略 ask：未信任设备发送 → 弹 PIN → 输对 → 确认框。
错 PIN → 401 且不出现确认框。全部日志 grep 不到 PIN 值。

## 2. Windows 域——Windows 席位承接件（BOSS 已直接安排，不由协调席派子代理实施）

### X1 Core：PIN 前准入钩子

落点：`windows/src/LocalSendDotNet.Core/Transport/V2Server.cs`（构造参数表 `:23-31`、`PrepareUploadAsync`
`:277-281`）、`LocalSendNode.cs`（`V2Server` 构造处 `:127`）、`windows/tests/LocalSendDotNet.Core.Tests/PinSecurityTests.cs`、
`PublicApiBaseline.txt`。

改动：`V2Server` 构造增 `Func<PrepareUploadRequestDto, IPAddress, PrepareOutcome?>? prePinAdmission = null`（置于 `onPrepare` `:28` 前）；
`LocalSendNode` 增 `public void SetPrePinAdmission(Func<PrepareUploadRequestDto, IPAddress, PrepareOutcome?> hook)`，构造 `V2Server` 时透传；
`PrepareUploadAsync` 在证书指纹 403 之后、`CheckPin` 之前 `var prePin = prePinAdmission?.Invoke(payload, remote)`，非 null → 按既有
`outcome` 写法输出状态码 / 响应体 / `DeclineReason` 头后 return。公开面变化后按反馈稿 §11.2 重算基线。

TDD（`PinSecurityTests` 同族）：钩子拒绝 + 错 PIN → 403 + 头，响应非 401 / 429；连续 5 次钩子拒绝后 `_pinAttempts`
无记账（紧随其后的错 PIN 仍得 401 而非 429）；钩子拒绝 + 对 PIN → 403 + 头；钩子 null → 既有 401 / 锁定流程不变；
回归：节点重建（`StartOrRestartWithSettings` 路径）后钩子仍生效。红→绿。

### X2 App：钩子注入

落点：`windows/src/AirLane.App/Hooks/LocalSendNode/LocalSendNodeLifecycle.cs`（`StartSessionAsync` `:25-32`）、
`Hooks/LocalSendNode/UseLocalSendNode.cs`（`StartOrRestartWithSettings` `:88-90`、`StartSessionAsync` 调用 `:118-120`）、
`Services/Transfers/IncomingTransferCoordinator.cs`（钩子体）、`ReceiveAccessPolicy.cs`、`ReceivePolicyRejectionNotifier.cs`
（反馈计划 W3 产物）、`windows/tests/AirLane.App.WinUI.Tests/Settings/ReceiveAccessTests.cs`。

改动：钩子体 `Func<PrepareUploadRequestDto, IPAddress, PrepareOutcome?>`（逻辑：
`AppSettingsStore.Load()` → `ReceiveAccessPolicy.Decide(settings.ReceiveAccess, TrustedDeviceStore.Contains(payload.Info.Fingerprint))`
→ 非 `Reject` 返回 `null`；`Reject` → `ReceivePolicyRejectionNotifier.NotifyOnce(…, reason)` →
`new(HttpStatusCode.Forbidden, Message: CoreText.TransferDeclined, DeclineReason: reason)`）。**生命周期**：节点每次重建都经
`LocalSendNodeLifecycle.StartSessionAsync`（`:25-32`：`DisposeCurrentNodeCoreAsync()` → `new LocalSendNode(...)` → `StartAsync`），
`V2Server` 在节点启动内构造（`LocalSendNode.cs:127`），钩子必须在 `StartAsync` 之前注入；「装配处一次注入」会在任何
`StartOrRestartWithSettings`（`UseLocalSendNode.cs:88-90` / `:118`，改接收策略或端口即触发）后丢失。定稿：`StartSessionAsync`
增可选 `prePinAdmission` 参数，在 `:30-32` 之间（节点已创建、未 `StartAsync`）透传并调用 `node.SetPrePinAdmission`，推荐；
备选为 `UseLocalSendNode.cs:118` 调用返回后立刻 `SetPrePinAdmission` 并保证首个请求到达前完成。未注入或注入失败按
`HandleRequest` 兜底拒绝（fail-closed）。空指纹分支：线上不可达——Core `V2Server.PrepareUploadAsync:256` 的 `IsFingerprint`
校验先以 400 拦截，钩子体内按未受信任处理仅作防御性覆盖。

TDD（`ReceiveAccessTests`）：钩子体四档 × 信任态判定（`Off` → `receiving-off`；`TrustedOnly` 未信任 / 空指纹 → `untrusted`；
`Ask` / `FullAccess` → null）；回归：经 `StartOrRestartWithSettings`（改接收策略触发节点重建）后再发 prepare-upload，仍为
PIN 前 403 + 头。红→绿。

验收：`cd windows && dotnet build && dotnet test`（需 Windows 环境）。

## 3. 跨端联调 V2（macOS 席位执行）

按设计稿 §10 矩阵在 macOS ↔ Windows 双向逐案执行并回执；官方 LocalSend 手机端：向设 PIN 的 AirLane 发送仍先 401；
AirLane 策略拒绝官方端时官方端直接显示拒绝。

## 4. 命名登记

macOS 线：P1 开工前把 `onPolicyAdmission` / `setOnPolicyAdmission` / `policyAdmission(_:)` 登记进 `docs/NAMING.md`；
Windows 线：X1 开工前把 `prePinAdmission` / `SetPrePinAdmission` 登记（与反馈计划 W5 的登记段合并提交）。

## 5. 任务顺序与依赖

反馈计划 macOS 线（D0 → M1 → … → D1）→ P1 → P2 → P3；反馈计划 Windows 线（W1 → … → W6）→ X1 → X2；
V2 在两侧均合流后执行。
