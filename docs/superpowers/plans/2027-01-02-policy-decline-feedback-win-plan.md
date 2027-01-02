# 策略拒绝原因反馈 Windows 侧实施计划（2027-01-02）

依据：`docs/superpowers/specs/2027-01-02-policy-decline-feedback-design.md`（§11 合同摘要 + §8/§12/§13/§14）。
分支 `feature/policy-decline-feedback-win`（基线 a390234）。门禁：`cd windows && dotnet build`（0 错误）＋ `dotnet test` 全量。

## 任务拆分

### T1 Core 接收端发出（承载链）
- 新增 `LocalSendDotNet.Core/Public/TransferDeclineReason.cs`：公开枚举 `TransferDeclineReason { Unspecified, Untrusted, ReceivingOff }`；内部静态类 `TransferDeclineReasons`（头名 `X-AirLane-Decline-Reason`、线上值 `untrusted`/`receiving-off`、`ToWireValue`、`Parse` 宽容口径：修剪空白→小写→全字，null/空/未知→Unspecified）。
- `LocalSendNode.DeclineAsync` 增第三可选参 `declineReason`（默认 Unspecified，既有调用点零改动）；`IncomingDecision` 增 `DeclineReason`；`OnPrepareAsync` 拒绝分支透传；`PrepareOutcome` 增 `DeclineReason`；`V2Server.PrepareUploadAsync` 非 Unspecified 时写头（状态码 403 与响应体不变）。

### T2 Core 发送端解析
- `V2HttpClient.PrepareUploadAsync` 403 分支先读头再抛 `TransferDeclinedException(Reason)`；`SendAsync` catch 映射 `SendOutcome.Declined(TransferId, Reason)`。

### T3 App 发送端文案与短码
- `OutgoingTransferResult.Declined` 增 `Reason`；`CoreTransferOutcomeMapper` 透传。
- `TransferPresentation`：`DeclineShortCode(reason)`（declined / declined-untrusted / declined-receiving-off，单源）；`DeclinedMessage(t, reason, deviceAlias)`（三键 `{device}` 占位）；`ResultState` Declined 分支按原因取文案；`BatchFirstFailureText` 增三短码分支（增 `deviceAlias` 参，短码→键映射唯此维护）。
- 三汇合点统一经 `DeclineShortCode`：`OutgoingTransferService.DescribeOutcome`、`OutgoingBatchRunner.DescribeFirstFailure/FailureCode`、`OutgoingHistoryStore.BuildEntry`；`TrayFlyoutPanel` Declined 分支换 `DeclinedMessage`；`UseSendTransfer` 批次行/`BatchFailureBody` 逐台行补 device 别名；`OutgoingFailureText` 传 `entry.PeerAlias`。
- resw 六目录：`TransferDeclined`→`SendDeclined`（换 §8.1 带占位符文案）；新增 `SendDeclinedUntrusted`/`SendDeclinedReceivingOff`/`ReceivingOffRejectionTitle`/`ReceivingOffRejectionMessage`/`EnableReceivingAction`/`OpenSettingsAction`（信任钮复用既有 `TrustAction`）。

### T4 App 接收端提示与处置
- `ReceiveAccessPolicy` 增 `DeclineReason(mode)`：Off→ReceivingOff，其余 Reject→Untrusted。
- `TrustedOnlyRejectionNotifier` → `ReceivePolicyRejectionNotifier`：判据 `IsPolicyRejection` = Reject ∧ mode∈{TrustedOnly, Off}（off 档改提示，双端统一）；节流改每（归一化指纹, 原因）10 分钟窗（时钟注入、OrdinalIgnoreCase 归一不变、空指纹固定哨兵键）；`NotifyOnce` 增 reason；门控 Transfers 分类（关闭不通知不记账）；诊断走 `AppNotificationService.WriteDiagnostic`。
- `IncomingTransferCoordinator` Reject 分支取原因→`DeclineAsync` 透传；故障隔离收尾保持 Unspecified。
- 通知处置（§12③A）：`AppNotificationActivation` 增 `TrustDevice`/`EnableReceiving`/`OpenSettings`；`AppNotificationService.ShowPolicyRejection` 双钮（untrusted→信任该设备+打开设置；receivingOff→开启接收+打开设置；信任文案复用 `TrustAction`）；`UseShellActivations` 处理：信任走 `TrustedDeviceStore.Trust`（别名缺省回退指纹）；开启接收直切 Ask（无「上次模式」记录，按合同口径）；打开设置导航设置页。

### T5 命名入宪
- `docs/NAMING.md` 增「策略拒绝原因反馈批（Windows 域）」：`TransferDeclineReason`/`X-AirLane-Decline-Reason`/`ReceivePolicyRejectionNotifier`/`IsPolicyRejection`/`ReceiveAccessPolicy.DeclineReason`/`TransferPresentation.DeclineShortCode` 及新文案键。

### T6 公共 API 基线
- `PublicApiBaseline.txt` 再生：临时在 `PublicApiBaselineTests` 加打印用例输出 SHA-256 → 回填 → 移除打印 → 基线测试转绿。

## 测试（先红后绿）
- Core 新增 `DeclineReasonHeaderTests`：策略拒绝 403 带头两值（线上原文断言）；手点拒绝/决策超时 408/PIN 401/指纹不匹配 403 不带头（原始 HttpClient 断言响应头缺席）；解析四态（两合法值/大小写/空白/空与未知）；`ToWireValue` 映射；节点对节点 `SendAsync` 终态 Reason。
- App 新增 `PolicyDeclineHeaderTests`（真 node+coordinator 回环 HTTP，先红）：TrustedOnly→403+`untrusted`；Off→403+`receiving-off`。
- `TrustedOnlyRejectionNotifierTests` 改写为 `ReceivePolicyRejectionNotifierTests`：判据（off 改提示）；窗边界（窗内二次静默、恰 600 秒放行、跨窗再通知、不同原因独立计数）；门控关闭不通知不记账；空指纹哨兵。
- 新增 `ReceiveAccessPolicyTests`：裁决矩阵全组合 × 原因映射。
- 更新 `TransferPresentationTests`/`OutgoingFailureCopyTests`/`OutgoingHistoryStoreTests`/`OutgoingBatchRunnerTests`：三原因短码与文案、`{device}` 字面量。
- 新增 `PolicyRejectionCopyTests`：接收端两新键 + 两动作钮六语字面量钉死。

## 红线自查
- 官方 LocalSend 零影响：头只在策略自动拒绝 403 出现，403 状态码与响应体不变；缺头/未知值走 `SendDeclined` 通用文案。
- PIN 零出现于响应头、日志、通知、测试断言文本。
- 不改版本号、不新增设置项；代码注释无过程词；公共成员补 XML 文档。
