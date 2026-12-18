using System.Diagnostics;
using LocalSendDotNet;
using Microsoft.UI.Reactor.Localization;

namespace AirLane.Services.Platform;

enum DiagnosticStatus
{
    Good,
    Warning,
    Neutral,
}

/// <summary>单项健康检查的结构化结果；标题与取值经 resw 键由 UI 层本地化渲染。</summary>
sealed record DiagnosticCheck(
    string Id,
    DiagnosticStatus Status,
    string TitleKey,
    string ValueKey,
    Dictionary<string, object>? ValueArguments = null,
    string? Detail = null);

/// <summary>诊断三件套的健康检查源：七项均来自本机可探测的实况，不虚构指标。</summary>
static class DiagnosticsService
{
    private static readonly Stopwatch AppUptime = Stopwatch.StartNew();

    public static IReadOnlyList<DiagnosticCheck> RunChecks(AppRuntimeState runtime, AppSettings settings, IntlAccessor t) =>
        (DiagnosticCheck[])
        [
        CheckNetworkPath(settings),
        CheckReceiver(runtime, settings),
        CheckTlsIdentity(runtime, settings),
        CheckStorage(settings),
        CheckAutomation(settings),
        CheckRuntime(runtime),
        CheckCapabilities(settings, t),
    ];

    private static DiagnosticCheck CheckNetworkPath(AppSettings settings)
    {
        var addresses = AppNetworkAddresses.ListIpv4(settings);
        return new DiagnosticCheck(
            "network",
            addresses.Count > 0 ? DiagnosticStatus.Good : DiagnosticStatus.Warning,
            "DiagnosticNetworkTitle",
            addresses.Count > 0 ? "DiagnosticStatusAvailable" : "DiagnosticStatusUnavailable",
            [],
            addresses.Count == 0 ? null : string.Join(", ", addresses));
    }

    private static DiagnosticCheck CheckReceiver(AppRuntimeState runtime, AppSettings settings)
    {
        var listening = runtime.NodeState == LocalSendNodeState.Running;
        var protocol = runtime.Identity?.Protocol
                       ?? (settings.EnableHttps ? LocalSendProtocol.Https : LocalSendProtocol.Http);
        var port = runtime.Identity?.Port ?? settings.Port;
        return new DiagnosticCheck(
            "receiver",
            listening ? DiagnosticStatus.Good : DiagnosticStatus.Warning,
            "DiagnosticReceiverTitle",
            listening ? "DiagnosticStatusListening" : "DiagnosticStatusStopped",
            [],
            $"{protocol} · port {port}");
    }

    private static DiagnosticCheck CheckTlsIdentity(AppRuntimeState runtime, AppSettings settings)
    {
        var fingerprint = runtime.Identity?.Fingerprint;
        if (!string.IsNullOrEmpty(fingerprint))
            return new DiagnosticCheck(
                "tls",
                DiagnosticStatus.Good,
                "DiagnosticTlsTitle",
                "DiagnosticStatusReady",
                [],
                fingerprint.Length > 12 ? fingerprint[..12] : fingerprint);

        if (!settings.EnableHttps)
            return new DiagnosticCheck(
                "tls",
                DiagnosticStatus.Neutral,
                "DiagnosticTlsTitle",
                "DiagnosticStatusCompatibilityMode",
                []);

        return new DiagnosticCheck(
            "tls",
            DiagnosticStatus.Warning,
            "DiagnosticTlsTitle",
            "DiagnosticStatusUnavailable",
            []);
    }

    private static DiagnosticCheck CheckStorage(AppSettings settings)
    {
        var writable = IsDirectoryWritable(settings.DownloadDirectory);
        return new DiagnosticCheck(
            "storage",
            writable ? DiagnosticStatus.Good : DiagnosticStatus.Warning,
            "DiagnosticStorageTitle",
            writable ? "DiagnosticStatusWritable" : "DiagnosticStatusNeedsAttention",
            [],
            settings.DownloadDirectory);
    }

    private static DiagnosticCheck CheckAutomation(AppSettings settings)
    {
        var active = settings.NotificationsEnabled && settings.ReceiveInBackground;
        return new DiagnosticCheck(
            "automation",
            active ? DiagnosticStatus.Good : DiagnosticStatus.Neutral,
            "DiagnosticAutomationTitle",
            active ? "DiagnosticStatusActive" : "DiagnosticStatusIdle",
            [],
            $"Notifications {(settings.NotificationsEnabled ? "on" : "off")} · Background receive {(settings.ReceiveInBackground ? "on" : "off")}");
    }

    private static DiagnosticCheck CheckRuntime(AppRuntimeState runtime)
    {
        var protocolVersion = runtime.Identity?.ProtocolVersion ?? "unknown";
        return new DiagnosticCheck(
            "runtime",
            DiagnosticStatus.Good,
            "DiagnosticRuntimeTitle",
            "DiagnosticRuntimeValue",
            new Dictionary<string, object> { ["version"] = protocolVersion },
            $"{Environment.OSVersion.VersionString} · up {AppUptime.Elapsed:hh\\:mm\\:ss}");
    }

    private static DiagnosticCheck CheckCapabilities(AppSettings settings, IntlAccessor t)
    {
        var capabilities = new List<string>();
        if (AppPlatform.HasPackageIdentity())
            capabilities.Add(t.Message(new("App", "DiagnosticCapabilityNotifications")));
        if (settings.FilePreviewEnabled && settings.PreviewProviders is { Count: > 0 })
            capabilities.Add(t.Message(new("App", "DiagnosticCapabilityFilePreview")));
        if (settings.ShowExplorerContextMenu)
            capabilities.Add(t.Message(new("App", "DiagnosticCapabilityExplorerMenu")));
        if (settings.ShowInSendToMenu)
            capabilities.Add(t.Message(new("App", "DiagnosticCapabilitySendToMenu")));
        if (settings.ShowJumpList)
            capabilities.Add(t.Message(new("App", "DiagnosticCapabilityJumpList")));
        return new DiagnosticCheck(
            "capabilities",
            DiagnosticStatus.Good,
            "DiagnosticCapabilitiesTitle",
            "DiagnosticCapabilitiesValue",
            new Dictionary<string, object> { ["count"] = capabilities.Count },
            capabilities.Count == 0 ? null : string.Join(", ", capabilities));
    }

    private static bool IsDirectoryWritable(string directory)
    {
        try
        {
            if (!Directory.Exists(directory))
                return false;

            var probe = Path.Combine(directory, $".airlane-write-probe-{Guid.NewGuid():N}");
            File.WriteAllText(probe, string.Empty);
            File.Delete(probe);
            return true;
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
        {
            return false;
        }
    }
}
