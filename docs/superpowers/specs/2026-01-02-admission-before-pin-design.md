# 准入前置：接收策略裁决先于 PIN 门 — 设计稿

日期：2027-01-02 ｜ 分支：`doc/policy-decline-feedback` ｜ 域：shared（macOS + Windows），
HarmonyOS 仅列对齐增量 ｜ 前置件：`docs/superpowers/specs/2026-01-02-policy-decline-feedback-design.md`
（下称「反馈稿」，本稿叠在其上）

## 1. 问题与现状门序

接收方对入向 `prepare-upload` 有两道独立的门：PIN 门（401）与接收策略门（403）。现状两端都是
**PIN 门在前、策略门在后**：

| 端 | 现状门序（代码实读） |
|---|---|
| macOS | `HTTPTransferServer.handlePrepareUpload`（`:1281-1298`）：先 `onPinValidation`（`:1285-1291`，仅看 `?pin=`）→ 再解码请求体（`:1293`）→ `admitUpload`（`:1310-1372`，校验 → 登记传输记录 → `onTransferRequest` 策略裁决 → 拒绝回 403） |
| Windows | `V2Server.PrepareUploadAsync`（`:242-290`）：解码与 400 校验 → 客户端证书指纹 403（`:277-280`）→ `CheckPin`（`:281`，实现在 `:316-348`）→ `onPrepare` → App 层 `IncomingTransferCoordinator.HandleRequest` 策略裁决 |

后果：接收策略为 `trustedOnly`（发送方未受信任）或 `off` 时，发送方仍被要求输入 PIN；输对了照样
403，输错了 401。用户看到「要 PIN → 输对 → 仍失败」，误以为是 PIN 或连接问题，实际是策略必拒。
这是 BOSS 实测困惑的根源。

## 2. 语义（定案）

`prepare-upload` 入口门序改为：

1. 解码请求体（沿用现有大小限制：macOS `maximumControlBodyBytes` 1 MiB，`HTTPTransferServer.swift:7`；
   Windows `MaxPrepareRequestBytes` 4 MiB，`LocalSendOptions.cs:101`）并做既有 400/413 校验——**413 校验
   （文件数 ≤ 512、元数据、总大小，macOS 现位于 `admitUpload` `:1312-1323`）在策略裁决之前**，非法请求以 413
   回绝、不带标记头。
2. 用 `info.fingerprint` 跑策略裁决（纯函数，矩阵不变；**指纹为空按未受信任**）。
3. 裁决为策略拒绝（`off`；或 `trustedOnly` 且指纹为空或未受信任）→ 直接 **403 + `X-AirLane-Decline-Reason`**
   （线上合同见反馈稿 §3.1 / §11.1）。**不校验、不提示 PIN，不建传输记录，不唤醒确认流程。**
4. 其余照旧：PIN 门（401）→ 自动接收 / 确认弹窗 / 直接接收。

请求体无法解析 → **400**，与是否设置 PIN 无关。现状在设有 PIN 时此类请求先得到 401（PIN 门在解码前）；
变化无害：400 不携带任何关于 PIN 的信息，且 Windows 现状本就是解码先于 PIN。

Windows 的客户端证书指纹 403 保留在策略裁决**之前**（先验身份、再裁策略）；macOS 接收端不强制客户端证书
（`sec_protocol_options_set_peer_authentication_required(…, false)`，`HTTPTransferServer.swift:601`），
`prepare-upload` 上没有对应的指纹 403 分支，身份取 payload 自述指纹。

## 3. 安全分析

- **解析先于认证的范围与代价**：仅一次有界的 JSON 解码。请求体在现状下本就完整接收后才分发，本稿只是把解码
  提前到 PIN 比较之前；解码成本与既有 body 接收成本同量级，且与 Windows 现状（解码先于 PIN）一致。解码失败回 400，
  不进入任何状态变更。
- **收紧面**：未受信任发送方在 `trustedOnly` / `off` 下再也拿不到 401——无法再用「401 / 403 差异」试探
  PIN 是否设置、是否正确。`trustedOnly` / `off` 档的策略拒绝方根本到不了 PIN 比较这一步，PIN 猜测面被整体移除。
- **与 PIN 限速的交互**：Windows `CheckPin` 有按来源地址的三振锁定（`_pinAttempts`，3 次错 PIN 后锁
  `PinLockoutDuration`，锁内 429，`V2Server.cs:316-348`）。策略拒绝路径在 `CheckPin` 之前返回，既不进入
  `_pinGate` 锁，也不写 `_pinAttempts`——不会被 403 路径误触发锁定，也不会被用来重置计数。macOS **没有**
  PIN 尝试限速（`shouldAdmitIncomingPin` `main.swift:3101-3123` → `ReceiverPinGate.shouldAdmit`
  `PinSecretStore.swift:155-162`，纯等值比较），因此不存在可被误触发的计数器；该缺失为既有状态，不在本稿范围。
- **PIN 零泄漏**：PIN 值只在 PIN 门读取（`?pin=`）；策略裁决的输入只有指纹与信任态，结构上不携带 PIN。
- **裁决时序**：PIN 门之后到自动接收/确认之间若策略被用户切换，以 PIN 门后的**再次裁决为准**（fail-closed，
  见 §5）；PIN 门前的裁决只为「策略必拒者不碰 PIN」服务。
- **披露面**：策略拒绝的发送方会得知自己被策略拒绝（这正是反馈稿的可解释性目标）；不披露信任集合内容。

## 4. 与反馈稿的关系

- 403 标记的**发出点前移**到本稿的准入前置处；标记的头名、取值、解析口径不变（反馈稿 §3）。
- 接收端通知「设备未受信任【信任该设备】」成为用户**唯一**的处置路径：策略拒绝不再进入确认流程，用户只能
  经通知动作、设备行菜单或设置页改变策略。通知、控制台活动、节流、处置动作的规格以反馈稿 §4.2–4.3 为准。
- 发送端解析**零改动**（反馈稿 §6–7 不变）。
- 留痕变化：策略拒绝的尝试不再产生传输记录（现状经 `finishDeclined` 落一条 declined 记录），用户可见
  留痕为通知 + 控制台活动；传输日志仍写一行（含原因码）。

## 5. macOS 设计

`HTTPTransferServer`：

- 新增回调 `onPolicyAdmission: (@Sendable (TransferRequest) async -> IncomingAdmission)?`，在
  `handlePrepareUpload` 中解码与校验之后、PIN 门之前调用；`.declined(let reason)` → 403 + 头，直接返回。
- `handlePrepareUpload` 门序改为：解码（400）→ 校验（413）→ 构造 `TransferRequest` → `onPolicyAdmission`
  → PIN 门（401）→ `admitUpload`（登记记录 → `onTransferRequest` → 接受 / 确认 / 拒绝）。
- `admitUpload` 保留 PIN 门后的策略再裁决：`onTransferRequest` 返回 `.declined(reason)` 时仍走
  `finishDeclined` + 403 + 头（兜底时序竞态）。
- Web share 路径（`prepareUploadForWebShare`，`:1305-1308`）不经 `onPolicyAdmission`：其访问控制独立。

App 层（`main.swift`）：

- `onPolicyAdmission` 接线：`IncomingAdmissionPolicy.verdict(policy:senderFingerprint:isTrusted:)`；
  `.declined(let reason)` → 调反馈稿 M3 的 `notifyPolicyDeclined`（节流 + 处置动作）与控制台活动后返回裁决。
- `shouldAcceptIncomingTransfer`（PIN 门后）再跑一次 `verdict`：`.accepted` → `.accepted`；
  `.needsConfirmation` → 确认流程；`.declined(let reason)` → 同一 `notifyPolicyDeclined` + `.declined(reason)`
  （同一节流器，不会双通知）。

## 6. Windows 增量合同（自洽；叠在反馈稿分支之上）

Windows 的策略裁决在 App 层 `IncomingTransferCoordinator.HandleRequest`，PIN 校验在 Core `V2Server.CheckPin`；
要在 PIN 之前裁决，Core 必须提供一个「PIN 前准入钩子」。

**定稿接法：Core 暴露可选钩子，App 注入裁决。**

- `V2Server` 构造函数（`:23-31`）增参 `Func<PrepareUploadRequestDto, IPAddress, PrepareOutcome?>? prePinAdmission = null`
  （位于 `onPrepare` `:28` 之前）；`LocalSendNode` 增 `SetPrePinAdmission(Func<…>)`，在构造 `V2Server` 处
  （`LocalSendNode.cs:127`）透传。默认 `null` = 行为与现状完全一致（CLI、自检台等不经 App 的构造路径不受影响）。
- `V2Server.PrepareUploadAsync` 在客户端证书指纹 403 之后（`:277-280`）、`CheckPin`（`:281`）之前调用钩子；
  返回非 null 的 `PrepareOutcome` 时，按与 `onPrepare` 相同的写法输出状态码、响应体与
  `DeclineReason` 响应头（复用反馈稿 W2 的 `PrepareOutcome.DeclineReason` 写头逻辑），随即返回。
- App 注入点：`IncomingTransferCoordinator` 持有 `node` 的装配处调用 `node.SetPrePinAdmission(...)`，钩子体：
  `AppSettingsStore.Load()` → `ReceiveAccessPolicy.Decide(settings.ReceiveAccess, TrustedDeviceStore.Contains(payload.Info.Fingerprint))`
  → 非 `Reject` 返回 `null`；`Reject` → `ReceivePolicyRejectionNotifier.NotifyOnce(…, reason)`（反馈稿 W3 产物）
  → `new(HttpStatusCode.Forbidden, Message: CoreText.TransferDeclined, DeclineReason: reason)`。
- 副作用边界：PIN 前拒绝**不**占用 `_transferSlots`、不发布 `IncomingTransferRequest`、不创建 `IncomingSession`——
  无确认卡、无 `IncomingDismissed`、无发送历史记录。钩子非 null 返回即短路，`onPrepare` / `HandleRequest` 不执行——
  两路径互斥，无双重通知。`HandleRequest` 的 Reject 分支保留为钩子未注入或裁决时序竞态时的 fail-closed 兜底。
- **钩子生命周期**：节点每次重建都经 `LocalSendNodeLifecycle.StartSessionAsync`（`Hooks/LocalSendNode/LocalSendNodeLifecycle.cs:25-32`：
  `DisposeCurrentNodeCoreAsync()` → `new LocalSendNode(...)` → `StartAsync`），`V2Server` 在节点启动内构造
  （`LocalSendNode.cs:127`），钩子必须在 `StartAsync` 之前注入；「装配处一次注入」会在任何 `StartOrRestartWithSettings`
  （`UseLocalSendNode.cs:88-90` / `:118`，改接收策略或端口即触发）后丢失，准入前置静默退化为旧门序。节点每次重建后须
  重新注入钩子——由 `StartSessionAsync` 增可选 `prePinAdmission` 参数在 `:30-32` 之间透传（推荐），或在
  `UseLocalSendNode.cs:118` 的调用返回后立刻 `SetPrePinAdmission` 并保证首个请求到达前完成；未注入或注入失败按
  `HandleRequest` 兜底拒绝（fail-closed）。

**取舍**：(B) 把 mode + 信任判定下沉到 Core——策略与信任存储都在 App（`AppSettingsStore`、`TrustedDeviceStore`），
下沉要在 Core 复制一份信任谓词与模式镜像，形成两个真相源，否决。(C) 在 `OnPrepareAsync` 发布请求前裁决——仍在
PIN 之后，不满足语义，否决。

**测试落点**：`windows/tests/LocalSendDotNet.Core.Tests/PinSecurityTests.cs` 同族加「钩子拒绝 + 错 PIN → 403 + 头，
无 401 / 429，`_pinAttempts` 无记账」「钩子拒绝 + 对 PIN → 403 + 头」「钩子为 null → 现状 401 流程不变」；
`windows/tests/AirLane.App.WinUI.Tests/Settings/ReceiveAccessTests.cs` 加钩子体的四档判定与「`StartOrRestartWithSettings`
后钩子仍生效」回归用例（改接收策略触发节点重建后再发 prepare-upload，仍为 PIN 前 403 + 头）。公开面变化后按反馈稿
§11.2 重算 API 基线。

## 7. HarmonyOS 对齐增量（不实施）

`TransportGlue.servePrepareUpload`（`:200-248`）现状判序：解析 → `routePrepareUploadSecurity`（400 解析 →
403 指纹空 fail-closed → 401 PIN → 0 放行，`inboundRejectStatus` 为判序单源）→ `handler.authorize`（门卫）。
对齐：`IncomingTransferHandler` 策略接口增纯查询 `policyVerdict(request): AuthorizationDecision`（零事件零状态），
在指纹闸之后、PIN 门之前调用；`REJECT` → 403 + `X-AirLane-Decline-Reason`（依赖反馈稿 §10 第 2 条的
`respondControl` 响应头能力）并发 `reject:` 事件；`routePrepareUploadSecurity` 输入增 `policyRejected` 位，判序
变为 400 → 403 指纹 → 403 策略 → 401 PIN。PIN 门之后 `authorize` 照常处理 `AWAIT_DECISION` / `ALLOW`。

## 8. 官方 LocalSend 零影响论证

- 协议面零影响：无新必填字段，状态码集合与语义不变（400 / 401 / 403 均为既有语义）。
- 官方 LocalSend 作为**发送方**：被策略拒绝时由「先收到 401 提示输入 PIN、输对后再收到 403」变为「直接收到
  403」——少一次往返，最终结论相同（官方客户端渲染为「对方拒绝」）；被接受的路径不变（设有 PIN 时仍先 401）。
- 官方 LocalSend 作为**接收方**：AirLane 发送端行为不变（仍按 401 提示 PIN）。
- 对官方客户端而言，本稿只改变「本就会被拒绝的请求」在拒绝前是否多问一次 PIN。

## 9. 决策记录

| 事项 | 定档 | 理由 |
|---|---|---|
| 跨端语义 | **不采纳「输对 PIN 即放行」**；采纳「准入前置」（协调席 2027-01-02 裁定，BOSS 授权） | 设有 PIN 时，「输对即放行」等于让非信任设备凭 PIN 在「仅信任设备」模式下敲开确认框——加密码反而放宽了权限，与四档策略的意图相悖；准入前置让策略必拒者既不碰 PIN 也不进确认流程，并把 PIN 猜测面从策略拒绝方手里移除 |

## 10. 验收口径

1. 门序矩阵（双端各自的自检台 / 单测，逐案断言状态码、是否带 `X-AirLane-Decline-Reason`、是否产生决策回调
   或传输记录）。本表在准入前置联调时取代反馈稿 §13.2 的「正确 PIN + 策略拒绝」「错 PIN」两案口径：

| 场景 | 结果 | 标记头 | PIN 门 | 记录 / 确认 |
|---|---|---|---|---|
| trustedOnly，未受信任，错 PIN | 403 | `untrusted` | 未校验 | 无 |
| trustedOnly，未受信任，对 PIN | 403 | `untrusted` | 未校验 | 无 |
| trustedOnly，受信任，错 PIN | 401 | 无 | 校验失败 | 无 |
| trustedOnly，受信任，对 PIN | 接收 | 无 | 通过 | 接收 |
| ask，错 PIN | 401 | 无 | 校验失败 | 无 |
| ask，对 PIN | 确认流程 | 无 | 通过 | 确认卡 |
| off，任意指纹 / PIN | 403 | `receiving-off` | 未校验 | 无 |
| trustedOnly，空指纹，任意 PIN | 403 | `untrusted` | 未校验 | 无 |
| 坏请求体（设有 PIN） | 400 | 无 | 未到达 | 无 |
| 非法元数据（0 文件 / 超大 totalSize）+ 策略必拒 | 413 | 无 | 未到达 | 无 |

2. Windows：策略拒绝路径前后 `_pinAttempts` 无记账、无 429。
3. 接收端反馈：上表 403 各案各产生一条节流内的通知与一行控制台活动（规格见反馈稿 §4）。
4. 兼容性：AirLane 向官方 LocalSend 发送（设 PIN）仍先 401 后按 PIN 结果；官方端向 AirLane 发送被策略拒绝时
   直接得到 403，官方端表现为拒绝。
5. PIN 零泄漏：全部场景日志、通知、响应头 grep 不到 PIN 值。

## 11. 命名入宪清单（实施时同步 `docs/NAMING.md`）

| 名称 | 域 | 语义 |
|---|---|---|
| `onPolicyAdmission` / `setOnPolicyAdmission` | app · HTTPTransferServer 回调 | PIN 前策略裁决回调（入参 `TransferRequest`，返回 `IncomingAdmission`；Web share 路径不经） |
| `policyAdmission(_:)` | app · main.swift 方法 | PIN 前裁决接线（verdict + 拒绝反馈副作用） |
| `prePinAdmission` / `SetPrePinAdmission` | Windows Core · `V2Server` 构造参 / `LocalSendNode` 方法 | PIN 前准入钩子（返回 `PrepareOutcome?`，null = 放行到 PIN 门；默认 null 零行为差） |
| `IncomingTransferHandler.policyVerdict` | HarmonyOS policy 接口（对齐增量，不实施） | 门卫纯查询（零事件零状态） |
