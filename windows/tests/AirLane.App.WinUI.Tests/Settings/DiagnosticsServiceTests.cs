using LocalSendDotNet;
using Microsoft.UI.Reactor.Localization;
using Microsoft.VisualStudio.TestTools.UnitTesting;
using AirLane.Hooks.LocalSendNode;
using AirLane.Services.Platform;

namespace AirLane.App.WinUI.Tests;

[TestClass]
public sealed class DiagnosticsServiceTests
{
    private static readonly string Fingerprint = string.Concat(Enumerable.Repeat("AB12", 16));

    // 与 BuildReport 用例同一构造形态（AppShell.Resources + MessageCache），供各用例复用。
    private static readonly IntlAccessor EnglishIntl =
        new IntlAccessor("en-US", global::AirLane.AppShell.Resources, new MessageCache());

    [TestMethod]
    public void RunChecksProducesTheSevenFixedSectionsInOrder()
    {
        var checks = DiagnosticsService.RunChecks(AppRuntimeState.Initial, AppSettings.Default, EnglishIntl);
        var ids = string.Join(",", checks.Select(static check => check.Id));
        Assert.AreEqual("network,receiver,tls,storage,automation,runtime,capabilities", ids);
        Assert.IsTrue(checks.All(static check => check.TitleKey.StartsWith("Diagnostic", StringComparison.Ordinal)));
        Assert.IsTrue(checks.All(static check => check.ValueKey.StartsWith("Diagnostic", StringComparison.Ordinal)));
    }

    [TestMethod]
    [DataRow(LocalSendNodeState.Running, 0)]
    [DataRow(LocalSendNodeState.Starting, 1)]
    [DataRow(LocalSendNodeState.Stopped, 1)]
    public void ReceiverFollowsTheActualNodeState(LocalSendNodeState state, int expectedStatus)
    {
        var runtime = AppRuntimeState.Initial with
        {
            NodeState = state,
            Identity = new("Diag identity", "2.2", null, LocalSendDeviceType.Desktop, Fingerprint, 53317, LocalSendProtocol.Https),
        };
        var receiver = DiagnosticsService.RunChecks(runtime, AppSettings.Default, EnglishIntl).Single(check => check.Id == "receiver");
        Assert.AreEqual((DiagnosticStatus)expectedStatus, receiver.Status);
        StringAssert.Contains(receiver.Detail, "53317");
    }

    [TestMethod]
    public void TlsIdentityIsReadyWithFingerprintAndCompatibilityWithoutHttps()
    {
        var withIdentity = AppRuntimeState.Initial with
        {
            Identity = new("Diag identity", "2.2", null, LocalSendDeviceType.Desktop, Fingerprint, 53317, LocalSendProtocol.Https),
        };
        var ready = DiagnosticsService.RunChecks(withIdentity, AppSettings.Default, EnglishIntl).Single(check => check.Id == "tls");
        Assert.AreEqual(DiagnosticStatus.Good, ready.Status);
        StringAssert.Contains(ready.Detail, Fingerprint[..12]);

        var withoutHttps = DiagnosticsService.RunChecks(AppRuntimeState.Initial, AppSettings.Default with { EnableHttps = false }, EnglishIntl)
            .Single(check => check.Id == "tls");
        Assert.AreEqual(DiagnosticStatus.Neutral, withoutHttps.Status);
        Assert.AreEqual("DiagnosticStatusCompatibilityMode", withoutHttps.ValueKey);
    }

    [TestMethod]
    public void StorageProbesTheConfiguredDownloadDirectory()
    {
        var writable = DiagnosticsService.RunChecks(AppRuntimeState.Initial, AppSettings.Default with
        {
            DownloadDirectory = Path.GetTempPath(),
        }, EnglishIntl).Single(check => check.Id == "storage");
        Assert.AreEqual(DiagnosticStatus.Good, writable.Status);
        Assert.AreEqual(Path.GetTempPath(), writable.Detail);

        var missing = DiagnosticsService.RunChecks(AppRuntimeState.Initial, AppSettings.Default with
        {
            DownloadDirectory = Path.Combine(Path.GetTempPath(), "airlane-missing-diagnostics"),
        }, EnglishIntl).Single(check => check.Id == "storage");
        Assert.AreEqual(DiagnosticStatus.Warning, missing.Status);
    }

    [TestMethod]
    [DataRow(true, true, 0)]
    [DataRow(true, false, 2)]
    [DataRow(false, true, 2)]
    public void AutomationReportsTheReachablePipelineWithoutInventingMetrics(
        bool notifications,
        bool background,
        int expectedStatus)
    {
        var automation = DiagnosticsService.RunChecks(AppRuntimeState.Initial, AppSettings.Default with
        {
            NotificationsEnabled = notifications,
            ReceiveInBackground = background,
        }, EnglishIntl).Single(check => check.Id == "automation");
        Assert.AreEqual((DiagnosticStatus)expectedStatus, automation.Status);
        StringAssert.Contains(automation.Detail, notifications ? "on" : "off");
    }

    [TestMethod]
    public void RuntimeCarriesTheProtocolVersionAndCapabilitiesCarriesACount()
    {
        var runtime = AppRuntimeState.Initial with
        {
            Identity = new("Diag identity", "2.2", null, LocalSendDeviceType.Desktop, Fingerprint, 53317, LocalSendProtocol.Https),
        };
        var checks = DiagnosticsService.RunChecks(runtime, AppSettings.Default, EnglishIntl);
        Assert.AreEqual("2.2", checks.Single(check => check.Id == "runtime").ValueArguments!["version"]);
        Assert.IsTrue(checks.Single(check => check.Id == "capabilities").ValueArguments!.ContainsKey("count"));
    }

    [TestMethod]
    public void ExportReportIncludesEverySectionAndTheApplicationLog()
    {
        var runtime = AppRuntimeState.Initial with
        {
            Identity = new("Diag identity", "2.2", null, LocalSendDeviceType.Desktop, Fingerprint, 53317, LocalSendProtocol.Https),
        };
        var checks = DiagnosticsService.RunChecks(runtime, AppSettings.Default, EnglishIntl);
        var report = Pages.Settings.AboutSettingsSection.BuildReport(EnglishIntl, checks);
        StringAssert.Contains(report, "AirLane diagnostics");
        StringAssert.Contains(report, "---- application log ----");
        Assert.AreEqual(7, report.Split(Environment.NewLine).Count(line => line.StartsWith("[", StringComparison.Ordinal)));
    }

    [TestMethod]
    public void CapabilitiesDetailLocalizesTheIntegrationPhrasesForChinese()
    {
        // 「通知」项取决于 AppPlatform.HasPackageIdentity()（包身份），测试宿主下取值不可控，
        // 故只断言由设置开关控制的四项（zh-CN 资源短语以 ", " 拼接）。
        var settings = AppSettings.Default with
        {
            FilePreviewEnabled = true,
            PreviewProviders = (FilePreviewProvider[])[FilePreviewProvider.QuickLook],
            ShowExplorerContextMenu = true,
            ShowInSendToMenu = true,
            ShowJumpList = true,
        };
        var chineseIntl = new IntlAccessor("zh-CN", global::AirLane.AppShell.Resources, new MessageCache());
        var detail = DiagnosticsService.RunChecks(AppRuntimeState.Initial, settings, chineseIntl)
            .Single(check => check.Id == "capabilities").Detail;
        StringAssert.Contains(detail, "文件预览, 资源管理器菜单, “发送到”菜单, 跳转列表");
    }
}
