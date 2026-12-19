# 信任入口批实施计划

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 设备详情页新增信任开关（轻一键信任/取消弹确认护 PIN）＋TrustedOnly 档拒收非信任设备时发每设备每会话一次的托盘/应用通知。

**Architecture:** 零新增存储——`TrustedDeviceStore` 现有 Trust/Remove/Entries 承载；拒收提示走 `TrustedOnlyRejectionNotifier` 静态节流器（会话级 HashSet＋NotificationGate Transfers 分类门控＋AppNotificationService 通知通道），判据提纯函数 `IsTrustedOnlyRejection` 供 coordinator 接线与单测共用；详情页 UI 走 Reactor 组件模式（UseExternalStore 订阅 + ActionButton 三枚并列 + 确认对话框 DeleteFavoriteDialog 同式）。

**Tech Stack:** C# / .NET 11 / WinUI 3 (Microsoft.UI.Reactor) / MSTest / resw 六语资源。

## Global Constraints

- 实施基线：`feature/trust-entry`（已变基 `feature/m2b-windows` 顶，领先 main 71 提交）——设计稿「现有」参照全在 m2b（BalloonTipService/PIN 存储/NotificationGate/PeerPinNotice/PortCopyTests），main 上不存在。
- 设计稿：`docs/superpowers/specs/2026-12-15-trust-entry-design.md`（已过评审修正收口）。
- 验证命令：`cd D:\workspace\AirLane\windows && D:\tools\dotnet11\dotnet.exe build src\AirLane.App\AirLane.App.csproj -c Debug`（编译闸）；`D:\tools\dotnet11\dotnet.exe test tests\AirLane.App.WinUI.Tests\AirLane.App.WinUI.Tests.csproj`（全量测试）。构建前停驻留 App（MSB3021）。
- 命名纪律：新命名 `RemoveTrustConfirmDialog`、`TrustedOnlyRejectionNotifier`、`IsTrustedOnlyRejection`（Task 5 入 NAMING.md，顺带补录 BalloonTipService/PeerPinNotice/NotificationGate 通知域既有名）。
- resw 六语文件带 BOM；插入用锚点行后插入（`<data name="TrustDevicePrompt" ...>` 行）。
- Commit 规范：`<type>(<scope>): <中文描述>`，type=feat/test/docs，scope=windows。
- 代码注释中文风格；过程词族（批次/原为/改为）零残留。

---

### Task 1: 资源键六语＋文案契约测试

**Files:**
- Modify: `windows/src/AirLane.App/Strings/{en-US,zh-CN,ja-JP,ko-KR,fr-FR,es-ES}/App.resw`
- Test: `windows/tests/AirLane.App.WinUI.Tests/Localization/TrustEntryCopyTests.cs`

**Interfaces:**
- Produces: 资源键 `App/TrustAction`、`App/RemoveTrustAction`、`App/RemoveTrustConfirmTitle`、`App/RemoveTrustConfirmBody`（参数 `{device}`）、`App/TrustedOnlyRejectionTitle`、`App/TrustedOnlyRejectionMessage`（参数 `{device}`）——Task 2/4 消费。

- [ ] **Step 1: 取 TrustDevicePrompt 六语现值（TrustAction 双源对齐基准）**

Run: `grep -n "TrustDevicePrompt" D:/workspace/AirLane/windows/src/AirLane.App/Strings/*/App.resw`
Expected: 六行输出，每语一个现值（zh-CN=信任此设备）。**TrustAction 的六语文案＝同语言 TrustDevicePrompt 现值**（跨键同义双源，测试守护一致）。

- [ ] **Step 2: 写失败测试**

`windows/tests/AirLane.App.WinUI.Tests/Localization/TrustEntryCopyTests.cs`：

```csharp
using Microsoft.UI.Reactor.Localization;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 信任入口批 resw 文案契约（六语言）：开关两键与取消确认两键、拒收提示
/// 两键齐备且参数化；TrustAction 与 TrustDevicePrompt（确认窗勾选文案）
/// 同义双源——跨键文案一致性由本测试守护。
/// </summary>
[TestClass]
[TestCategory("Localization")]
public sealed class TrustEntryCopyTests
{
    private static readonly string[] Locales = ["en-US", "zh-CN", "ja-JP", "ko-KR", "fr-FR", "es-ES"];

    [TestMethod]
    [DynamicData(nameof(Locales))]
    public void TrustActionMatchesTheTrustDevicePromptCopy(string locale)
    {
        var intl = Access(locale);
        var action = intl.Message(new("App", "TrustAction"));
        var prompt = intl.Message(new("App", "TrustDevicePrompt"));
        Assert.IsFalse(string.IsNullOrWhiteSpace(action), $"[{locale}] 信任动作键齐备。");
        Assert.AreEqual(prompt, action, $"[{locale}] 与确认窗勾选文案保持同义双源。");
    }

    [TestMethod]
    [DynamicData(nameof(Locales))]
    public void RemoveTrustKeysExistAndConfirmBodyNamesTheDevice(string locale)
    {
        var intl = Access(locale);
        var action = intl.Message(new("App", "RemoveTrustAction"));
        Assert.IsFalse(string.IsNullOrWhiteSpace(action), $"[{locale}] 取消信任动作键齐备。");
        Assert.IsFalse(string.IsNullOrWhiteSpace(
            intl.Message(new("App", "RemoveTrustConfirmTitle"))), $"[{locale}] 确认标题键齐备。");
        var body = intl.Message(new("App", "RemoveTrustConfirmBody"), ("device", "MacBook Pro"));
        Assert.IsTrue(body.Contains("MacBook Pro"), $"[{locale}] 确认正文参数化点名设备。");
    }

    [TestMethod]
    [DynamicData(nameof(Locales))]
    public void TrustedOnlyRejectionKeysExistAndNameTheDevice(string locale)
    {
        var intl = Access(locale);
        Assert.IsFalse(string.IsNullOrWhiteSpace(
            intl.Message(new("App", "TrustedOnlyRejectionTitle"))), $"[{locale}] 拒收标题键齐备。");
        var message = intl.Message(new("App", "TrustedOnlyRejectionMessage"), ("device", "MacBook Pro"));
        Assert.IsTrue(message.Contains("MacBook Pro"), $"[{locale}] 拒收正文参数化点名设备。");
    }

    private static IntlAccessor Access(string locale) =>
        new(locale, global::AirLane.AppShell.Resources, new MessageCache());
}
```

- [ ] **Step 3: 跑测试确认失败**

Run: `D:/tools/dotnet11/dotnet.exe test D:/workspace/AirLane/windows/tests/AirLane.App.WinUI.Tests/AirLane.App.WinUI.Tests.csproj --filter TrustEntryCopyTests`
Expected: FAIL（键不存在，Message 返回键名回退串）

- [ ] **Step 4: 六语 resw 插入六键**

每语文件在 `<data name="TrustDevicePrompt" ...>` 行后插入六行（zh-CN 示例；其余五语见下表）：

```xml
  <data name="TrustAction" xml:space="preserve"><value>（＝同语言 TrustDevicePrompt 现值，Step 1 取得）</value></data>
  <data name="RemoveTrustAction" xml:space="preserve"><value>取消信任</value></data>
  <data name="RemoveTrustConfirmTitle" xml:space="preserve"><value>取消信任设备</value></data>
  <data name="RemoveTrustConfirmBody" xml:space="preserve"><value>取消信任“{device}”后，该设备将不再被自动信任。其 PIN 记忆将保留，可在设置的「已记住 PIN 的设备」中管理。</value></data>
  <data name="TrustedOnlyRejectionTitle" xml:space="preserve"><value>传输已拒收</value></data>
  <data name="TrustedOnlyRejectionMessage" xml:space="preserve"><value>“{device}”不在信任列表，已拒绝该传输。可在其设备详情页将其加入信任。</value></data>
```

其余五语固定文案（TrustAction 按各语 Step 1 现值）：

| 键 | en-US | ja-JP | ko-KR | fr-FR | es-ES |
|---|---|---|---|---|---|
| RemoveTrustAction | Remove trust | 信頼を解除 | 신뢰 제거 | Retirer la confiance | Quitar la confianza |
| RemoveTrustConfirmTitle | Remove device trust | デバイスの信頼を解除 | 기기 신뢰 제거 | Retirer la confiance | Quitar la confianza |
| RemoveTrustConfirmBody | After removing trust for "{device}", it will no longer be trusted automatically. Its remembered PIN will be kept and can be managed in Settings under "Devices with remembered PIN". | 「{device}」の信頼を解除すると、このデバイスは自動的に信頼されなくなります。記憶された PIN は保持され、設定の「PIN を記憶したデバイス」で管理できます。 | "{device}" 신뢰를 제거하면 이 기기는 더 이상 자동으로 신뢰되지 않습니다. 저장된 PIN은 유지되며 설정의 "PIN이 저장된 기기"에서 관리할 수 있습니다. | Après le retrait de la confiance pour « {device} », il ne sera plus approuvé automatiquement. Son PIN mémorisé sera conservé et pourra être géré dans les paramètres sous « Appareils avec un PIN mémorisé ». | Al quitar la confianza de «{device}», dejará de considerarse de confianza automáticamente. Su PIN recordado se conservará y podrá gestionarse en la configuración, en «Dispositivos con PIN recordado». |
| TrustedOnlyRejectionTitle | Transfer declined | 転送を拒否しました | 전송 거부됨 | Transfert refusé | Transferencia rechazada |
| TrustedOnlyRejectionMessage | "{device}" is not in the trusted devices list; the transfer was declined. Add it as trusted from its device details page. | 「{device}」は信頼済みデバイス一覧にないため、この転送を拒否しました。デバイスの詳細ページから信頼に追加できます。 | "{device}"이(가) 신뢰 목록에 없어 이 전송을 거부했습니다. 기기 세부 정보 페이지에서 신뢰로 추가할 수 있습니다. | « {device} » ne figure pas dans la liste des appareils approuvés ; le transfert a été refusé. Ajoutez-le aux appareils approuvés depuis sa page de détails. | «{device}» no está en la lista de dispositivos de confianza; la transferencia fue rechazada. Añádelo como confiable desde su página de detalles. |

- [ ] **Step 5: 跑测试确认通过**

Run: `D:/tools/dotnet11/dotnet.exe test D:/workspace/AirLane/windows/tests/AirLane.App.WinUI.Tests/AirLane.App.WinUI.Tests.csproj --filter TrustEntryCopyTests`
Expected: PASS（3 法 × 6 语全绿）

- [ ] **Step 6: Commit**

```bash
git add windows/src/AirLane.App/Strings windows/tests/AirLane.App.WinUI.Tests/Localization/TrustEntryCopyTests.cs
git commit -m "feat(windows): 信任入口批资源键六语——开关两键（TrustAction 与确认窗勾选文案同义双源）、取消确认两键（正文参数化点名设备并说明 PIN 记忆保留）、拒收提示两键（正文参数化并指引详情页入口），TrustEntryCopyTests 六语契约守护（含跨键一致性断言）"
```

---

### Task 2: TrustedOnlyRejectionNotifier（判据＋节流＋门控）

**Files:**
- Create: `windows/src/AirLane.App/Services/Transfers/TrustedOnlyRejectionNotifier.cs`
- Test: `windows/tests/AirLane.App.WinUI.Tests/Transfers/TrustedOnlyRejectionNotifierTests.cs`

**Interfaces:**
- Consumes: `ReceiveAccessDecision`/`ReceiveAccessMode`（`AirLane.Services.Transfers`）、`NotificationGate.CanShow(AppSettings, NotificationCategory)`（`AirLane.Services.Activation`）、`AppNotificationService.TryShow(string, string, string)`/`WriteDiagnostic`、资源键（Task 1）、`AppSettings.Default`。
- Produces: `static class TrustedOnlyRejectionNotifier`、`bool IsTrustedOnlyRejection(ReceiveAccessDecision decision, ReceiveAccessMode mode)`、`bool NotifyOnce(Func<IntlAccessor>? getIntl, AppSettings settings, string fingerprint, string deviceAlias)`——Task 3 消费。

- [ ] **Step 1: 写失败测试**

`windows/tests/AirLane.App.WinUI.Tests/Transfers/TrustedOnlyRejectionNotifierTests.cs`：

```csharp
using AirLane.Models;
using AirLane.Services.Transfers;
using Microsoft.UI.Reactor.Localization;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// TrustedOnly 拒收提示契约：判据纯函数四案（off 静默/ask 走确认窗/
/// 已信任放行不拒收）；每设备每会话一次；Transfers 分类门控关闭即静默
/// 且不占用会话记忆。通知投递成败不回滚会话记忆（拒收必然再来，纯
/// 重试提示是打扰）——返回值语义＝本次是否占用会话提示机会。
/// </summary>
[TestClass]
public sealed class TrustedOnlyRejectionNotifierTests
{
    [TestMethod]
    public void TriggerRequiresRejectDecisionUnderTrustedOnlyMode()
    {
        Assert.IsTrue(TrustedOnlyRejectionNotifier.IsTrustedOnlyRejection(
            ReceiveAccessDecision.Reject, ReceiveAccessMode.TrustedOnly), "仅信任档非信任拒收。");
        Assert.IsFalse(TrustedOnlyRejectionNotifier.IsTrustedOnlyRejection(
            ReceiveAccessDecision.Reject, ReceiveAccessMode.Off), "off 档用户明确全关保持静默。");
        Assert.IsFalse(TrustedOnlyRejectionNotifier.IsTrustedOnlyRejection(
            ReceiveAccessDecision.Confirm, ReceiveAccessMode.Ask), "ask 档走确认窗不涉气泡。");
        Assert.IsFalse(TrustedOnlyRejectionNotifier.IsTrustedOnlyRejection(
            ReceiveAccessDecision.Allow, ReceiveAccessMode.TrustedOnly), "已信任放行不拒收。");
    }

    [TestMethod]
    public void RejectionNoticeIsThrottledPerDevicePerSession()
    {
        var t = Intl();
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        var settings = AppSettings.Default;

        Assert.IsTrue(TrustedOnlyRejectionNotifier.NotifyOnce(() => t, settings, fingerprint, "Device A"),
            "会话内首次拒收提示。");
        Assert.IsFalse(TrustedOnlyRejectionNotifier.NotifyOnce(() => t, settings, fingerprint, "Device A"),
            "同设备同会话第二次静默。");
        Assert.IsTrue(TrustedOnlyRejectionNotifier.NotifyOnce(() => t, settings, $"TEST-{Guid.NewGuid():N}", "Device B"),
            "不同设备独立计数。");
    }

    [TestMethod]
    public void GateClosedSilencesWithoutOccupyingSessionMemory()
    {
        var t = Intl();
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        var closed = AppSettings.Default with { NotificationsTransfersEnabled = false };

        Assert.IsFalse(TrustedOnlyRejectionNotifier.NotifyOnce(() => t, closed, fingerprint, "Device A"),
            "Transfers 分类关闭即静默。");
        Assert.IsTrue(TrustedOnlyRejectionNotifier.NotifyOnce(() => t, AppSettings.Default, fingerprint, "Device A"),
            "门控关闭不占用会话记忆，开启后首次拒收可提示。");
    }

    [TestMethod]
    public void MasterGateClosedSilencesWithoutOccupyingSessionMemory()
    {
        var t = Intl();
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        var closed = AppSettings.Default with { NotificationsEnabled = false };

        Assert.IsFalse(TrustedOnlyRejectionNotifier.NotifyOnce(() => t, closed, fingerprint, "Device A"),
            "母闸关闭即静默。");
        Assert.IsTrue(TrustedOnlyRejectionNotifier.NotifyOnce(() => t, AppSettings.Default, fingerprint, "Device A"),
            "母闸关闭不占用会话记忆。");
    }

    private static IntlAccessor Intl() =>
        new("en-US", global::AirLane.AppShell.Resources, new MessageCache());
}
```

- [ ] **Step 2: 跑测试确认编译失败**

Run: `D:/tools/dotnet11/dotnet.exe test D:/workspace/AirLane/windows/tests/AirLane.App.WinUI.Tests/AirLane.App.WinUI.Tests.csproj --filter TrustedOnlyRejectionNotifierTests`
Expected: FAIL（类型不存在，编译错误）

- [ ] **Step 3: 实现 Notifier**

`windows/src/AirLane.App/Services/Transfers/TrustedOnlyRejectionNotifier.cs`：

```csharp
using AirLane.Models;
using AirLane.Services.Activation;
using Microsoft.UI.Reactor.Localization;

namespace AirLane.Services.Transfers;

/// <summary>
/// TrustedOnly 档拒收非信任设备的可见提示：每设备每会话一次（进程内存
/// 指纹去重，重启清零）——同设备反复重试不重复打扰；取消信任后同会话
/// 再拒仍静默（会话记忆不清除，重提示既知拒收是纯打扰）。走 Transfers
/// 通知分类门控（NotificationGate.CanShow），关闭即静默且不占用会话
/// 记忆——开启后下一次拒收可提示。通知经应用通知中心呈现（系统不支持
/// 时自动降级托盘气泡）；投递失败不回滚会话记忆（诊断留痕，拒收必然
/// 再来），返回值语义＝本次是否占用会话提示机会。
/// </summary>
static class TrustedOnlyRejectionNotifier
{
    private static readonly Lock Gate = new();
    private static readonly HashSet<string> Notified = new(StringComparer.Ordinal);

    /// <summary>
    /// 拒收判据纯函数：门卫 Reject 且访问模式为 TrustedOnly（off 档是用户
    /// 明确全关，保持静默）。coordinator 接线与单测共用。
    /// </summary>
    public static bool IsTrustedOnlyRejection(ReceiveAccessDecision decision, ReceiveAccessMode mode) =>
        decision == ReceiveAccessDecision.Reject && mode == ReceiveAccessMode.TrustedOnly;

    /// <summary>
    /// 会话内该指纹首次拒收发通知，后续静默。getIntl 缺席（宿主未装配）时
    /// 会话记忆照常占用、只留诊断不弹通知。
    /// </summary>
    public static bool NotifyOnce(
        Func<IntlAccessor>? getIntl,
        AppSettings settings,
        string fingerprint,
        string deviceAlias)
    {
        if (!NotificationGate.CanShow(settings, NotificationCategory.Transfers))
            return false;

        lock (Gate)
        {
            if (!Notified.Add(fingerprint))
                return false;
        }

        if (getIntl is not { } resolve)
        {
            AppNotificationService.WriteDiagnostic(
                $"Trusted-only rejection notice for {deviceAlias} ({fingerprint}) skipped: intl accessor unavailable.");
            return true;
        }

        try
        {
            var t = resolve();
            if (!AppNotificationService.TryShow(
                    t.Message(new("App", "TrustedOnlyRejectionTitle")),
                    t.Message(new("App", "TrustedOnlyRejectionMessage"), ("device", deviceAlias)),
                    "trusted-only-rejection"))
            {
                AppNotificationService.WriteDiagnostic(
                    $"Could not deliver the trusted-only rejection notice for {deviceAlias} ({fingerprint}).");
            }

            return true;
        }
        catch (Exception exception)
        {
            AppDiagnostics.Report("Could not show the trusted-only rejection notice", exception);
            return true;
        }
    }
}
```

- [ ] **Step 4: 跑测试确认通过**

Run: `D:/tools/dotnet11/dotnet.exe test D:/workspace/AirLane/windows/tests/AirLane.App.WinUI.Tests/AirLane.App.WinUI.Tests.csproj --filter TrustedOnlyRejectionNotifierTests`
Expected: PASS（4 案全绿）

- [ ] **Step 5: Commit**

```bash
git add windows/src/AirLane.App/Services/Transfers/TrustedOnlyRejectionNotifier.cs windows/tests/AirLane.App.WinUI.Tests/Transfers/TrustedOnlyRejectionNotifierTests.cs
git commit -m "feat(windows): TrustedOnly 拒收提示节流器——判据纯函数 IsTrustedOnlyRejection（Reject 且 TrustedOnly，off 静默 ask 走确认窗）、会话级指纹去重每设备一次、Transfers 分类门控关闭即静默不占会话记忆、AppNotificationService 通道投递失败不回滚（诊断留痕拒收必然再来），四案单测环境无关"
```

---

### Task 3: 门卫 Reject 分支接线

**Files:**
- Modify: `windows/src/AirLane.App/Services/Transfers/IncomingTransferCoordinator.cs:44-48`

**Interfaces:**
- Consumes: `TrustedOnlyRejectionNotifier.IsTrustedOnlyRejection`/`NotifyOnce`（Task 2）。

- [ ] **Step 1: 改 Reject 分支（4 行）**

原代码（44-48 行）：

```csharp
            if (access == ReceiveAccessDecision.Reject)
            {
                // 门卫拒绝保持静默：拒绝提示本身会放大 off/trusted_only 档的通知噪声。
                _ = DeclineSilentlyAsync(node, request, cancellationToken);
                continue;
            }
```

改为：

```csharp
            if (access == ReceiveAccessDecision.Reject)
            {
                // off 档是用户明确全关保持静默；trusted_only 档的非信任拒收发每设备
                // 每会话一次的提示（Notifier 内节流与 Transfers 分类门控）。
                if (TrustedOnlyRejectionNotifier.IsTrustedOnlyRejection(access, settings.ReceiveAccess))
                    TrustedOnlyRejectionNotifier.NotifyOnce(
                        getIntl, settings, request.Sender.Fingerprint, request.Sender.Alias);
                _ = DeclineSilentlyAsync(node, request, cancellationToken);
                continue;
            }
```

- [ ] **Step 2: 编译闸**

Run: `D:/tools/dotnet11/dotnet.exe build D:/workspace/AirLane/windows/src/AirLane.App/AirLane.App.csproj -c Debug`
Expected: 0 错误 0 警告

- [ ] **Step 3: 全量测试无回归**

Run: `D:/tools/dotnet11/dotnet.exe test D:/workspace/AirLane/windows/tests/AirLane.App.WinUI.Tests/AirLane.App.WinUI.Tests.csproj`
Expected: 基线 368 总/364 绿/0 败/4 跳 + 本批新增全绿（判据逻辑由 Task 2 单测覆盖，本任务为纯接线）

- [ ] **Step 4: Commit**

```bash
git add windows/src/AirLane.App/Services/Transfers/IncomingTransferCoordinator.cs
git commit -m "feat(windows): 门卫 Reject 分支接线 TrustedOnly 拒收提示——trusted_only 档非信任拒收发每设备每会话一次通知（判据纯函数门控 off 档静默原意保留），拒绝静默注释改写终形态"
```

---

### Task 4: RemoveTrustConfirmDialog＋详情页信任开关

**Files:**
- Create: `windows/src/AirLane.App/Components/Dialogs/RemoveTrustConfirmDialog.cs`
- Modify: `windows/src/AirLane.App/Pages/Devices/DeviceDetailsPage.cs`
- Test: `windows/tests/AirLane.App.WinUI.Tests/Devices/TrustedDeviceTrustEntryTests.cs`

**Interfaces:**
- Consumes: 资源键（Task 1）、`TrustedDeviceStore.Trust/Remove`、`TrustedDevice` record（`AirLane.Services.Devices`）、`AppIcons.Contact`。
- Produces: `RemoveTrustConfirmDialogProps(string DeviceName, bool IsOpen, Action Confirm, Action Close)`；详情页信任开关行为（UIA 冒烟验收）。

- [ ] **Step 1: 写失败测试（store 行为守护）**

`windows/tests/AirLane.App.WinUI.Tests/Devices/TrustedDeviceTrustEntryTests.cs`：

```csharp
using AirLane.Services.Devices;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 详情页一键信任的落盘契约：条目字段完整（别名回退/TrustedAt 落当前时刻/
/// Pin 未配置）；取消信任降级信任面、保留 PIN 记忆。
/// </summary>
[TestClass]
public sealed class TrustedDeviceTrustEntryTests
{
    private static string StorePath() =>
        Path.Combine(Path.GetTempPath(), $"airlane-trust-{Guid.NewGuid():N}.json");

    [TestInitialize]
    public void RedirectStore()
    {
        TrustedDeviceStore.FilePathOverride = StorePath();
    }

    [TestCleanup]
    public void RestoreStore()
    {
        TrustedDeviceStore.FilePathOverride = null;
    }

    [TestMethod]
    public void TrustPersistsEntryFields()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        TrustedDeviceStore.Trust(new TrustedDevice(fingerprint, "MacBook Pro", null)
        {
            TrustedAt = DateTimeOffset.Now,
        });

        var entry = TrustedDeviceStore.Entries[fingerprint];
        Assert.AreEqual("MacBook Pro", entry.Alias, "别名按传入值落盘。");
        Assert.IsNull(entry.Pin, "PIN 与信任解耦，未配置为 null。");
        Assert.IsTrue(
            DateTimeOffset.UtcNow - entry.TrustedAt < TimeSpan.FromMinutes(1),
            "TrustedAt 落当前时刻（显式 init 赋值，非 0001-01-01 哨兵）。");
    }

    [TestMethod]
    public void RemoveTrustKeepsRememberedPin()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        TrustedDeviceStore.Trust(new TrustedDevice(fingerprint, "MacBook Pro", null)
        {
            TrustedAt = DateTimeOffset.Now,
        });
        TrustedDeviceStore.SetPin(fingerprint, "1234");

        Assert.IsTrue(TrustedDeviceStore.Remove(fingerprint), "移除信任条目。");
        Assert.IsFalse(TrustedDeviceStore.Contains(fingerprint), "信任关系已移除。");
        Assert.AreEqual("1234", TrustedDeviceStore.GetPin(fingerprint), "取消信任保留 PIN 记忆。");
    }
}
```

- [ ] **Step 2: 跑测试确认通过（现状行为守护，无需新实现）**

Run: `D:/tools/dotnet11/dotnet.exe test D:/workspace/AirLane/windows/tests/AirLane.App.WinUI.Tests/AirLane.App.WinUI.Tests.csproj --filter TrustedDeviceTrustEntryTests`
Expected: PASS（TrustedDeviceStore 现有行为满足契约——守护断言防后续回归）

- [ ] **Step 3: 实现 RemoveTrustConfirmDialog**

`windows/src/AirLane.App/Components/Dialogs/RemoveTrustConfirmDialog.cs`：

```csharp
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane.Components.Dialogs;

sealed record RemoveTrustConfirmDialogProps(
    string DeviceName,
    bool IsOpen,
    Action Confirm,
    Action Close);

/// <summary>取消信任确认对话框：正文说明 PIN 记忆保留与管理入口，
/// 主按钮「取消信任」，默认不聚焦主按钮（破坏性动作防回车误触）。</summary>
sealed class RemoveTrustConfirmDialog : Component<RemoveTrustConfirmDialogProps>
{
    public override Element Render()
    {
        var t = UseIntl();
        return (ContentDialog(
                t.Message(new("App", "RemoveTrustConfirmTitle")),
                TextBlock(t.Message(
                        new("App", "RemoveTrustConfirmBody"),
                        ("device", Props.DeviceName)))
                    .TextWrapping(TextWrapping.WrapWholeWords),
                primaryButtonText: t.Message(new("App", "RemoveTrustAction"))) with
        {
            IsOpen = Props.IsOpen,
            SecondaryButtonText = t.Message(new("App", "Cancel")),
            DefaultButton = ContentDialogButton.None,
            OnClosed = result =>
            {
                if (result == ContentDialogResult.Primary)
                    Props.Confirm();
                Props.Close();
            },
        });
    }
}
```

- [ ] **Step 4: 详情页接线（三处改）**

`windows/src/AirLane.App/Pages/Devices/DeviceDetailsPage.cs`：

改一（收藏订阅块后追加信任订阅，28 行 `static () => FavoriteDeviceStore.Entries);` 之后）：

```csharp
        var trustedDevices = UseExternalStore(
            listener =>
            {
                TrustedDeviceStore.Changed += listener;
                return () => TrustedDeviceStore.Changed -= listener;
            },
            static () => TrustedDeviceStore.Entries);
        var isTrusted = trustedDevices.ContainsKey(currentDevice.Fingerprint);
```

改二（state 声明，36 行 `var (showRemoveFavorite, setShowRemoveFavorite) = UseState(false);` 之后）：

```csharp
        var (showRemoveTrust, setShowRemoveTrust) = UseState(false);
```

改三（按钮行，48-66 行 `HStack(12, ...)` 内在收藏 ActionButton 与验证 ActionButton 之间插入第三枚；`HStack(12,` 内共三枚）：

```csharp
                        ActionButton(
                            AppIcons.Contact,
                            t.Message(isTrusted
                                ? new("App", "RemoveTrustAction")
                                : new("App", "TrustAction")),
                            () =>
                            {
                                if (!isTrusted)
                                    TrustedDeviceStore.Trust(new TrustedDevice(
                                        currentDevice.Fingerprint,
                                        currentDevice.Alias,
                                        currentDevice.DeviceType)
                                    {
                                        TrustedAt = DateTimeOffset.Now,
                                    });
                                else
                                    setShowRemoveTrust(true);
                            },
                            accent: isTrusted),
```

改四（对话框挂载，81-85 行 `Component<DeleteFavoriteDialog, ...>` 块之后同式追加——`page` 为 `FlexColumn`，对话框作为其直接子项，无 Grid 修饰）：

```csharp
                Component<RemoveTrustConfirmDialog, RemoveTrustConfirmDialogProps>(new(
                        displayName,
                        showRemoveTrust,
                        () => TrustedDeviceStore.Remove(currentDevice.Fingerprint),
                        () => setShowRemoveTrust(false))),
```

文件头部 using 补 `using AirLane.Services.Devices;`（若未有）。

- [ ] **Step 5: 编译闸＋全量测试**

Run: `D:/tools/dotnet11/dotnet.exe build D:/workspace/AirLane/windows/src/AirLane.App/AirLane.App.csproj -c Debug`
Expected: 0 错误 0 警告
Run: `D:/tools/dotnet11/dotnet.exe test D:/workspace/AirLane/windows/tests/AirLane.App.WinUI.Tests/AirLane.App.WinUI.Tests.csproj`
Expected: 全绿（基线+新增）

- [ ] **Step 6: Commit**

```bash
git add windows/src/AirLane.App/Components/Dialogs/RemoveTrustConfirmDialog.cs windows/src/AirLane.App/Pages/Devices/DeviceDetailsPage.cs windows/tests/AirLane.App.WinUI.Tests/Devices/TrustedDeviceTrustEntryTests.cs
git commit -m "feat(windows): 设备详情页信任开关——Contact 图标第三枚与收藏/验证并列（轻一键 Trust 直落盘 TrustedAt 显式赋值、已信任 accent 点亮、UseExternalStore 订阅三面联动），取消信任走 RemoveTrustConfirmDialog 确认（正文说明 PIN 记忆保留与管理入口、主按钮默认不聚焦防误触），store 落盘与取消信任保留 PIN 记忆守护测试两案"
```

---

### Task 5: NAMING.md 入宪＋收口验证

**Files:**
- Modify: `docs/NAMING.md`

**Interfaces:**
- Consumes: 全部前序任务产出。

- [ ] **Step 1: NAMING.md 技术命名登记节补录**

在技术命名登记节追加（端口域八项之后，同表格式）：

```markdown
| TrustedOnlyRejectionNotifier | 服务 | TrustedOnly 档拒收非信任设备的通知节流器（会话级指纹去重＋Transfers 分类门控） |
| IsTrustedOnlyRejection | 服务 | 拒收判据纯函数（Reject 且 TrustedOnly，off/ask 不触发） |
| RemoveTrustConfirmDialog | 组件 | 详情页取消信任确认对话框（正文说明 PIN 记忆保留与管理入口） |
| BalloonTipService | 服务 | 托盘气泡通知通道（应用通知不可用时的降级链） |
| PeerPinNotice | 服务 | 自动链路 PIN 拒收提示（10 分钟窗口节流） |
| NotificationGate | 服务 | 通知四分类集中门控（母闸＋子开关纯函数） |
```

（以 NAMING.md 现有表格列结构为准同式入行。）

- [ ] **Step 2: 编译闸＋全量测试终验**

Run: `D:/tools/dotnet11/dotnet.exe build D:/workspace/AirLane/windows/src/AirLane.App/AirLane.App.csproj -c Debug`
Expected: 0 错误 0 警告
Run: `D:/tools/dotnet11/dotnet.exe test D:/workspace/AirLane/windows/tests/AirLane.App.WinUI.Tests/AirLane.App.WinUI.Tests.csproj`
Expected: 基线 368 总/364 绿/0 败/4 跳 + 本批新增（TrustEntryCopyTests 3×6、TrustedOnlyRejectionNotifierTests 4、TrustedDeviceTrustEntryTests 2）全绿

- [ ] **Step 3: UIA 冒烟（实机）**

启动 App（普通权限），UIA 走查：附近设备卡 → 详情页 → 信任按钮点亮/落盘（trusted-devices.json 条目出现）→ 取消信任弹确认 → 取消不动数据/确认移除条目。接收访问控制切「仅信任设备」→ 未信任设备发传输 → 托盘气泡一次、重发静默。

- [ ] **Step 4: Commit**

```bash
git add docs/NAMING.md
git commit -m "docs(windows): 信任入口批命名入宪——TrustedOnlyRejectionNotifier/IsTrustedOnlyRejection/RemoveTrustConfirmDialog 三新名登记，顺带补录通知域既有名 BalloonTipService/PeerPinNotice/NotificationGate"
```

- [ ] **Step 5: 推 Gitee**

```bash
git push origin feature/trust-entry
```

（按授权面：push 需 BOSS 同意——冒烟过后提请。）
