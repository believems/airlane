using System.Net;
using AirLane.Components.Tray;
using AirLane.Services.Devices;
using AirLane.TestSupport;
using LocalSendDotNet;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 托盘 PIN 重试记忆（I6，与发送链 D1 同语义）：浮层弹窗提交勾「记住此设备」
/// 仅重试 2xx 成功终态 SetPin 落库（store 级断言）；401（当次重弹）/取消/
/// 未勾均不落库。经 <see cref="TrustedDeviceStore.FilePathOverride"/> 落临时
/// 文件，不触碰真实用户数据。
/// </summary>
[TestClass]
[DoNotParallelize]
public sealed class TrayFlyoutPinMemoryTests
{
    private TemporaryDirectory? _directory;

    [TestInitialize]
    public void RedirectStore()
    {
        _directory = new TemporaryDirectory();
        TrustedDeviceStore.FilePathOverride = Path.Combine(_directory.Path, "trusted-devices.json");
        AppDiagnostics.LogDirectoryOverride = Path.Combine(_directory.Path, "logs");
    }

    [TestCleanup]
    public void RestoreStore()
    {
        TrustedDeviceStore.FilePathOverride = null;
        AppDiagnostics.LogDirectoryOverride = null;
        _directory?.Dispose();
    }

    [TestMethod]
    public void RememberedTrayPinRetryPersistsOnlyAfterASuccessfulOutcome()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        var device = TrayDevice(fingerprint);

        // 401 重弹链：勾记住提交被拒不落库，用户当场重输。
        TrayFlyoutPanel.PersistRememberedTrayPinRetry(
            device, "2222", remember: true, new OutgoingTransferResult.PinRequired(Guid.NewGuid(), InvalidPin: true));
        Assert.IsNull(TrustedDeviceStore.GetPin(fingerprint), "重试仍 401 ⇒ 不 SetPin。");

        // 重试 2xx 成功：勾记住的输入此时落库（与单发 D1 同口径）。
        TrayFlyoutPanel.PersistRememberedTrayPinRetry(
            device, "2222", remember: true, new OutgoingTransferResult.Completed(Guid.NewGuid(), []));
        Assert.AreEqual("2222", TrustedDeviceStore.GetPin(fingerprint), "重试 2xx 成功且勾记住 ⇒ SetPin 落库。");
    }

    [TestMethod]
    public void UnrememberedOrCancelledTrayPinRetryDoesNotPersist()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        var device = TrayDevice(fingerprint);
        var succeeded = new OutgoingTransferResult.Completed(Guid.NewGuid(), []);

        TrayFlyoutPanel.PersistRememberedTrayPinRetry(device, "2222", remember: false, succeeded);
        Assert.IsNull(TrustedDeviceStore.GetPin(fingerprint), "不勾「记住此设备」⇒ 重试成功也不落库。");

        TrayFlyoutPanel.PersistRememberedTrayPinRetry(device, "2222", remember: true, new OutgoingTransferResult.Cancelled(Guid.NewGuid(), []));
        Assert.IsNull(TrustedDeviceStore.GetPin(fingerprint), "取消弹窗 ⇒ 记忆保持空（无记忆意图）。");
    }

    [TestMethod]
    public void SavedTrayPinRejectionInvalidatesTheRememberedPin()
    {
        var fingerprint = $"TEST-{Guid.NewGuid():N}";
        var device = TrayDevice(fingerprint);

        // 保存值被拒（带保存 PIN 的 401 InvalidPin）：作废该设备 PIN 记忆
        // （I1，与主窗 UseSendTransfer 同规——错值不再被后续托盘发送携带）。
        TrustedDeviceStore.SetPin(fingerprint, "1111");
        TrayFlyoutPanel.InvalidateSavedTrayPin(
            device, new OutgoingTransferResult.PinRequired(Guid.NewGuid(), InvalidPin: true), usedSavedPin: true);
        Assert.IsNull(TrustedDeviceStore.GetPin(fingerprint), "托盘链保存值被拒 ⇒ 作废（GetPin 转空）。");

        // 未带保存值（无记忆）或非否定（InvalidPin=false）被拒：无记忆可作废。
        TrustedDeviceStore.SetPin(fingerprint, "1111");
        TrayFlyoutPanel.InvalidateSavedTrayPin(
            device, new OutgoingTransferResult.PinRequired(Guid.NewGuid(), InvalidPin: false), usedSavedPin: false);
        Assert.AreEqual("1111", TrustedDeviceStore.GetPin(fingerprint), "未携带保存值的被拒不作废。");

        // 成功终态不作废（保存值有效）。
        TrayFlyoutPanel.InvalidateSavedTrayPin(
            device, new OutgoingTransferResult.Completed(Guid.NewGuid(), []), usedSavedPin: true);
        Assert.AreEqual("1111", TrustedDeviceStore.GetPin(fingerprint), "成功终态不作废（保存值有效）。");
    }

    private static LocalSendDevice TrayDevice(string fingerprint) => new(
        "Tray peer", "2.2", null, LocalSendDeviceType.Desktop, fingerprint,
        SupportsDownload: false,
        (DeviceEndpoint[])[new DeviceEndpoint(IPAddress.Loopback, 53317, LocalSendProtocol.Http)],
        DateTimeOffset.Now);
}
