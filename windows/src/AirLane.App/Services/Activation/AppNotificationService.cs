using LocalSendDotNet;
using Microsoft.Extensions.Logging;
using Microsoft.Windows.AppNotifications;
using Microsoft.Windows.AppNotifications.Builder;

namespace AirLane.Services.Activation;

union AppNotificationActivation(
    AppNotificationActivation.Open,
    AppNotificationActivation.IncomingAccept,
    AppNotificationActivation.IncomingDecline,
    AppNotificationActivation.OpenFile,
    AppNotificationActivation.ShowInFolder,
    AppNotificationActivation.TrustDevice,
    AppNotificationActivation.EnableReceiving,
    AppNotificationActivation.OpenSettings)
{
    public sealed record Open;

    public sealed record IncomingAccept(Guid RequestId);

    public sealed record IncomingDecline(Guid RequestId);

    public sealed record OpenFile(string Path);

    public sealed record ShowInFolder(string Path);

    /// <summary>策略拒收通知的「信任该设备」处置：指纹经通知参数回传（信任写入走 TrustedDeviceStore）。</summary>
    public sealed record TrustDevice(string Fingerprint, string Alias);

    /// <summary>策略拒收通知的「开启接收」处置：接收档切回 Ask。</summary>
    public sealed record EnableReceiving;

    /// <summary>「打开设置」处置：主窗导航设置页。</summary>
    public sealed record OpenSettings;
}

static class AppNotificationService
{
    private const string TransferProgressGroup = "transfer-progress";
    private static readonly Lock Gate = new();
    private static AppNotificationManager? _manager;
    private static readonly Queue<AppNotificationActivation> PendingActivations = new();
    private static EventHandler? _activated;
    private static bool _registered;
    private static bool _enabled;
    private static bool _pendingActivation;
    private static bool _fallbackToBalloonTips;
    private static bool? _supportedOnThisSystem;

    /// <summary>
    /// 测试注入的通知出口（null＝真实通知链）：Show/TryShow 的调用计数与
    /// 文案断言落点——未注册宿主的真实链静默失败，计数面只能经此钩子实证。
    /// </summary>
    internal static Action<string, string, string>? ShowSink;

    public static bool HasPendingBackgroundAction
    {
        get
        {
            lock (Gate)
                return PendingActivations.Any(static activation =>
                    activation is not AppNotificationActivation.Open);
        }
    }

    public static bool HasPendingActivations
    {
        get
        {
            lock (Gate)
                return PendingActivations.Count > 0;
        }
    }

    public static event EventHandler? Activated
    {
        add
        {
            bool notifyPending;
            lock (Gate)
            {
                _activated += value;
                notifyPending = _pendingActivation;
                _pendingActivation = false;
            }

            if (notifyPending)
                value?.Invoke(null, EventArgs.Empty);
        }
        remove
        {
            lock (Gate)
                _activated -= value;
        }
    }

    public static void Initialize(bool enabled) => SetEnabled(enabled);

    /// <summary>本机运行时是否支持应用通知（设置页据此如实展示能力）。</summary>
    public static bool IsSupportedOnThisSystem
    {
        get
        {
            lock (Gate)
            {
                _supportedOnThisSystem ??= AppNotificationManager.IsSupported();
                return _supportedOnThisSystem.Value;
            }
        }
    }

    public static void SetEnabled(bool enabled)
    {
        Exception? failure = null;
        lock (Gate)
        {
            _enabled = enabled;
            if (!enabled)
            {
                UnregisterCore();
                return;
            }

            if (_registered)
                return;

            try
            {
                if (!AppNotificationManager.IsSupported())
                {
                    // 未打包 Win10 等语境：应用通知不可用不是启动故障，退托盘气泡。
                    _supportedOnThisSystem = false;
                    _fallbackToBalloonTips = true;
                    WriteDiagnostic(
                        "App notifications are not supported on this system; falling back to tray balloon tips.");
                    return;
                }

                _manager = AppNotificationManager.Default;
                _manager.NotificationInvoked += OnNotificationInvoked;
                _manager.Register();
                _registered = true;
                WriteDiagnostic(
                    $"Registration succeeded. PackageIdentity={AppPlatform.HasPackageIdentity()}; Setting={_manager.Setting}.");

                if (_manager.Setting != AppNotificationSetting.Enabled)
                {
                    WriteDiagnostic(
                        $"Windows notification setting is {_manager.Setting}; notifications may not be displayed.");
                }
            }
            catch (Exception exception)
            {
                failure = exception;
                UnregisterCore();
            }
        }

        if (failure is not null)
            WriteDiagnostic("Registration failed.", failure);
    }

    /// <summary>已启用且应用通知不可用：所有提示退托盘气泡。</summary>
    private static bool FallbackToBalloonTips
    {
        get
        {
            lock (Gate)
                return _enabled && _fallbackToBalloonTips;
        }
    }

    public static void Show(string title, string message, string kind)
        => _ = TryShow(title, message, kind);

    public static bool TryShow(string title, string message, string kind)
    {
        var sink = ShowSink;
        if (sink is not null)
        {
            sink.Invoke(title, message, kind);
            return true;
        }

        if (FallbackToBalloonTips)
            return BalloonTipService.TryShow(title, message);

        return TryShowCore(new AppNotificationBuilder()
            .AddText(title)
            .AddText(message)
            .AddArgument("action", "open")
            .AddArgument("kind", kind));
    }

    public static bool ShowIncomingRequest(
        string title,
        string message,
        Guid requestId,
        string acceptText,
        string declineText)
    {
        // 气泡没有内联按钮：请求的接受/拒绝仍可在主窗口的卡片上操作。
        if (FallbackToBalloonTips)
            return BalloonTipService.TryShow(title, message);

        var requestIdText = requestId.ToString("D");
        return TryShowCore(new AppNotificationBuilder()
            .AddText(title)
            .AddText(message)
            .AddArgument("action", "open")
            .AddArgument("kind", "incoming-request")
            .AddArgument("requestId", requestIdText)
            .AddButton(new AppNotificationButton(acceptText)
                .AddArgument("action", "incoming-accept")
                .AddArgument("kind", "incoming-request")
                .AddArgument("requestId", requestIdText))
            .AddButton(new AppNotificationButton(declineText)
                .AddArgument("action", "incoming-decline")
                .AddArgument("kind", "incoming-request")
                .AddArgument("requestId", requestIdText)));
    }

    /// <summary>
    /// 策略拒收通知是否给「信任该设备」钮：untrusted 原因且携带可用发送方
    /// 指纹（空指纹无可信任对象，只留「打开设置」）。按钮形态判据的纯函数
    /// （通知装配与路由测试共用）。
    /// </summary>
    internal static bool OffersTrustAction(TransferDeclineReason reason, string? fingerprint) =>
        reason == TransferDeclineReason.Untrusted && !string.IsNullOrWhiteSpace(fingerprint);

    /// <summary>
    /// 策略拒收提示（带处置动作钮，接收访问策略两档的拒收告知）：
    /// untrusted → 「信任该设备」＋「打开设置」（指纹为空时仅「打开设置」）；
    /// receiving-off → 「开启接收」＋「打开设置」。默认点击＝还原主窗（与
    /// 通用通知一致）；气泡降级无内联钮（处置仍可在设置页完成）。原因未
    /// 指明（非策略路径）不出现——防御性退化为通用通知形态。
    /// </summary>
    public static bool ShowPolicyRejection(
        string title,
        string message,
        string kind,
        TransferDeclineReason reason,
        string? fingerprint,
        string deviceAlias,
        string trustText,
        string enableReceivingText,
        string openSettingsText)
    {
        var sink = ShowSink;
        if (sink is not null)
        {
            sink.Invoke(title, message, kind);
            return true;
        }

        if (FallbackToBalloonTips)
            return BalloonTipService.TryShow(title, message);

        if (reason is not (TransferDeclineReason.Untrusted or TransferDeclineReason.ReceivingOff))
            return TryShow(title, message, kind);

        var trustable = OffersTrustAction(reason, fingerprint);
        var builder = new AppNotificationBuilder()
            .AddText(title)
            .AddText(message)
            .AddArgument("action", "open")
            .AddArgument("kind", kind);
        if (reason == TransferDeclineReason.Untrusted)
        {
            if (trustable)
            {
                var fingerprintText = fingerprint!.Trim();
                builder.AddArgument("fingerprint", fingerprintText)
                    .AddArgument("alias", deviceAlias)
                    .AddButton(new AppNotificationButton(trustText)
                        .AddArgument("action", "policy-trust-device")
                        .AddArgument("kind", kind)
                        .AddArgument("fingerprint", fingerprintText)
                        .AddArgument("alias", deviceAlias));
            }
        }
        else
        {
            builder.AddButton(new AppNotificationButton(enableReceivingText)
                .AddArgument("action", "policy-enable-receiving")
                .AddArgument("kind", kind));
        }

        builder.AddButton(new AppNotificationButton(openSettingsText)
            .AddArgument("action", "open-settings")
            .AddArgument("kind", kind));
        return TryShowCore(builder);
    }

    public static bool ShowTransferComplete(
        string title,
        string message,
        string kind,
        IEnumerable<string> paths,
        NotificationDefaultAction defaultAction,
        string openFileText,
        string showInFolderText)
    {
        if (FallbackToBalloonTips)
            return BalloonTipService.TryShow(title, message);

        var path = paths.FirstOrDefault(static value => !string.IsNullOrWhiteSpace(value));
        if (path is null)
            return TryShow(title, message, kind);

        var defaultActionName = defaultAction == NotificationDefaultAction.ShowInFolder
            ? "show-in-folder"
            : "open-file";
        return TryShowCore(new AppNotificationBuilder()
            .AddText(title)
            .AddText(message)
            .AddArgument("action", defaultActionName)
            .AddArgument("kind", kind)
            .AddArgument("path", path)
            .AddButton(new AppNotificationButton(openFileText)
                .AddArgument("action", "open-file")
                .AddArgument("kind", kind)
                .AddArgument("path", path))
            .AddButton(new AppNotificationButton(showInFolderText)
                .AddArgument("action", "show-in-folder")
                .AddArgument("kind", kind)
                .AddArgument("path", path)));
    }

    public static TransferProgressNotification? StartTransferProgress(
        Guid transferId,
        string title,
        string progressTitle,
        string status,
        long bytesTransferred,
        long totalBytes,
        string valueText,
        string kind)
    {
        AppNotificationManager? manager;
        lock (Gate)
        {
            if (!_enabled || !_registered)
                return null;

            manager = _manager;
        }

        try
        {
            if (manager is null || manager.Setting != AppNotificationSetting.Enabled)
                return null;

            var tag = transferId.ToString("N");
            var progress = new TransferProgressNotification(
                manager,
                tag,
                TransferProgressGroup,
                bytesTransferred,
                totalBytes,
                status);
            var notification = new AppNotificationBuilder()
                .AddText(title)
                .AddArgument("action", "open")
                .AddArgument("kind", kind)
                .AddProgressBar(new AppNotificationProgressBar()
                    .BindTitle()
                    .BindValue()
                    .BindValueStringOverride()
                    .BindStatus())
                .BuildNotification();
            notification.Tag = tag;
            notification.Group = TransferProgressGroup;
            notification.Progress = progress.CreateInitialData(progressTitle, status, valueText);
            manager.Show(notification);
            return progress;
        }
        catch (Exception exception)
        {
            WriteDiagnostic("Showing transfer progress failed.", exception);
            return null;
        }
    }

    public static bool TryDequeueActivation(out AppNotificationActivation activation)
    {
        lock (Gate)
        {
            if (PendingActivations.Count == 0)
            {
                activation = default;
                return false;
            }

            activation = PendingActivations.Dequeue();
            return true;
        }
    }

    private static bool TryShowCore(AppNotificationBuilder builder)
    {
        AppNotificationManager? manager;
        lock (Gate)
        {
            if (!_enabled)
                return false;

            if (!_registered)
            {
                WriteDiagnostic("Show skipped because the notification service is not registered.");
                return false;
            }

            manager = _manager;
        }

        try
        {
            if (manager is null)
                return false;

            if (manager.Setting != AppNotificationSetting.Enabled)
            {
                WriteDiagnostic($"Show skipped because the Windows notification setting is {manager.Setting}.");
                return false;
            }

            var notification = builder.BuildNotification();

            manager.Show(notification);
            return true;
        }
        catch (Exception exception)
        {
            WriteDiagnostic("Show failed.", exception);
            return false;
        }
    }

    public static void Shutdown()
    {
        lock (Gate)
        {
            _enabled = false;
            UnregisterCore();
        }
    }

    private static void OnNotificationInvoked(
        AppNotificationManager sender,
        AppNotificationActivatedEventArgs args)
    {
        EventHandler? activated;
        var activation = ParseActivation(args.Arguments);
        lock (Gate)
        {
            PendingActivations.Enqueue(activation);
            activated = _activated;
            if (activated is null)
                _pendingActivation = true;
        }

        activated?.Invoke(null, EventArgs.Empty);
    }

    /// <summary>
    /// 通知参数到激活语义的路由（纯函数，测试锚点）：按钮与默认点击的
    /// AddArgument 集合在此收口——未知 action、缺必带参数（requestId/path/
    /// fingerprint）一律退化为 Open（还原主窗），不产生半吊生载荷。
    /// </summary>
    internal static AppNotificationActivation ParseActivation(
        IDictionary<string, string> arguments)
    {
        arguments.TryGetValue("action", out var action);
        arguments.TryGetValue("requestId", out var requestIdText);
        arguments.TryGetValue("path", out var path);
        arguments.TryGetValue("fingerprint", out var fingerprint);
        arguments.TryGetValue("alias", out var alias);
        return action switch
        {
            "incoming-accept" when Guid.TryParse(requestIdText, out var requestId) =>
                new AppNotificationActivation.IncomingAccept(requestId),
            "incoming-decline" when Guid.TryParse(requestIdText, out var requestId) =>
                new AppNotificationActivation.IncomingDecline(requestId),
            "open-file" when !string.IsNullOrWhiteSpace(path) =>
                new AppNotificationActivation.OpenFile(path),
            "show-in-folder" when !string.IsNullOrWhiteSpace(path) =>
                new AppNotificationActivation.ShowInFolder(path),
            "policy-trust-device" when !string.IsNullOrWhiteSpace(fingerprint) =>
                new AppNotificationActivation.TrustDevice(fingerprint, alias ?? string.Empty),
            "policy-enable-receiving" => new AppNotificationActivation.EnableReceiving(),
            "open-settings" => new AppNotificationActivation.OpenSettings(),
            _ => new AppNotificationActivation.Open(),
        };
    }

    private static void UnregisterCore()
    {
        if (_manager is null)
            return;

        try
        {
            _manager.NotificationInvoked -= OnNotificationInvoked;
            if (_registered)
                _manager.Unregister();
        }
        catch (Exception exception)
        {
            WriteDiagnostic("Unregistration failed.", exception);
        }
        finally
        {
            _registered = false;
            _manager = null;
        }
    }

    internal static void WriteDiagnostic(string message, Exception? exception = null)
    {
        AppDiagnostics.Write(
            exception is null ? LogLevel.Information : LogLevel.Warning,
            "notification",
            message,
            exception);
    }
}

sealed class TransferProgressNotification
{
    private static readonly TimeSpan MinimumUpdateInterval = TimeSpan.FromMilliseconds(500);
    private static readonly TimeSpan MaximumUpdateInterval = TimeSpan.FromSeconds(2);
    private const double MinimumVisibleProgressDelta = 0.005;

    private readonly Lock _gate = new();
    private readonly AppNotificationManager _manager;
    private readonly string _tag;
    private readonly string _group;
    private DateTimeOffset _lastUpdatedAt = DateTimeOffset.UtcNow;
    private double _lastValue;
    private string _lastStatus;
    private uint _sequenceNumber = 1;
    private Task _updateTail = Task.CompletedTask;
    private bool _removed;

    internal TransferProgressNotification(
        AppNotificationManager manager,
        string tag,
        string group,
        long bytesTransferred,
        long totalBytes,
        string status)
    {
        _manager = manager;
        _tag = tag;
        _group = group;
        _lastValue = Fraction(bytesTransferred, totalBytes);
        _lastStatus = status;
    }

    internal AppNotificationProgressData CreateInitialData(
        string title,
        string status,
        string valueText) => new(_sequenceNumber)
        {
            Title = title,
            Value = _lastValue,
            ValueStringOverride = valueText,
            Status = status,
        };

    public void Report(
        string title,
        string status,
        long bytesTransferred,
        long totalBytes,
        string valueText)
    {
        var value = Fraction(bytesTransferred, totalBytes);
        lock (_gate)
        {
            if (_removed)
                return;

            var now = DateTimeOffset.UtcNow;
            var elapsed = now - _lastUpdatedAt;
            var completed = totalBytes > 0 && bytesTransferred >= totalBytes;
            var statusChanged = !string.Equals(status, _lastStatus, StringComparison.Ordinal);
            if (!completed && !statusChanged && elapsed < MinimumUpdateInterval)
                return;

            if (!completed
                && !statusChanged
                && Math.Abs(value - _lastValue) < MinimumVisibleProgressDelta
                && elapsed < MaximumUpdateInterval)
            {
                return;
            }

            _lastUpdatedAt = now;
            _lastValue = value;
            _lastStatus = status;
            var data = new AppNotificationProgressData(++_sequenceNumber)
            {
                Title = title,
                Value = value,
                ValueStringOverride = valueText,
                Status = status,
            };
            _updateTail = UpdateAfterAsync(_updateTail, data);
        }
    }

    public async Task RemoveAsync()
    {
        Task pendingUpdate;
        lock (_gate)
        {
            if (_removed)
                return;

            _removed = true;
            pendingUpdate = _updateTail;
        }

        try
        {
            await pendingUpdate.ConfigureAwait(false);
            await _manager.RemoveByTagAndGroupAsync(_tag, _group);
        }
        catch (Exception exception)
        {
            AppNotificationService.WriteDiagnostic("Removing transfer progress failed.", exception);
        }
    }

    private async Task UpdateAfterAsync(Task previousUpdate, AppNotificationProgressData data)
    {
        try
        {
            await previousUpdate.ConfigureAwait(false);
            await _manager.UpdateAsync(data, _tag, _group);
        }
        catch (Exception exception)
        {
            AppNotificationService.WriteDiagnostic("Updating transfer progress failed.", exception);
        }
    }

    private static double Fraction(long bytesTransferred, long totalBytes) => totalBytes <= 0
        ? 0
        : Math.Clamp((double)bytesTransferred / totalBytes, 0, 1);
}
