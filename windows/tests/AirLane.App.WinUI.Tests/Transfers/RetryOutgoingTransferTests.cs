using AirLane.Services.Transfers;
using LocalSendDotNet;
using Microsoft.UI.Reactor.Localization;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 共享重发服务（RetryOutgoingTransfer）：源路径重读重建（size/mime 按
/// 文件名）、文件缺失守卫（缺失即失败回执不崩——对齐 Mac FileSender
/// 形态）、设备离线守卫、无源路径（文本会话）不可重发。
/// </summary>
[TestClass]
[TestCategory("Unit")]
public sealed class RetryOutgoingTransferTests
{
    private static readonly IntlAccessor English = new("en-US", global::AirLane.AppShell.Resources, new MessageCache());

    [TestMethod]
    public void ResolveRebuildsSendItemsFromPersistedSourcePaths()
    {
        var directory = Path.Combine(Path.GetTempPath(), $"airlane-retry-{Guid.NewGuid():N}");
        Directory.CreateDirectory(directory);
        try
        {
            var source = Path.Combine(directory, "photo.png");
            File.WriteAllText(source, "png-payload");
            var device = Device("FP-A");

            var resolution = RetryOutgoingTransfer.Resolve(
                (LocalSendDevice[])[device], "FP-A", (string[])[source], English);

            if (resolution is not OutgoingRetryResolution.Ready ready)
            {
                Assert.Fail("在线+文件在位=就绪重发计划。");
                return;
            }

            Assert.AreEqual(device, ready.Device);
            var item = Assert.ContainsSingle(ready.Items);
            Assert.IsInstanceOfType<SendFileItem>(item.Item);
            Assert.AreEqual("photo.png", item.DisplayName);
            Assert.AreEqual("png-payload".Length, item.Length);
            Assert.AreEqual(source, item.LocalPath);
            Assert.AreEqual("image/png", item.Item.ContentType, "mime 按文件名重建。");
        }
        finally
        {
            Directory.Delete(directory, recursive: true);
        }
    }

    [TestMethod]
    public void ResolveFailsWithAReceiptWhenASourceFileIsMissing()
    {
        var missing = Path.Combine(Path.GetTempPath(), $"airlane-retry-missing-{Guid.NewGuid():N}.txt");
        var resolution = RetryOutgoingTransfer.Resolve(
            (LocalSendDevice[])[Device("FP-A")], "FP-A", (string[])[missing], English);

        if (resolution is not OutgoingRetryResolution.Failed failed)
        {
            Assert.Fail("文件缺失=失败回执（守卫不崩）。");
            return;
        }

        Assert.IsTrue(failed.Reason.Contains(missing, StringComparison.Ordinal), "回执含缺失路径。");
        StringAssert.Contains(failed.Reason, English.Message(
            new("App", "RetryFileMissing"), ("path", string.Empty)).Split(':')[0]);
    }

    [TestMethod]
    public void ResolveFailsWhenThePeerIsNotCurrentlyDiscovered()
    {
        var resolution = RetryOutgoingTransfer.Resolve(
            (LocalSendDevice[])[Device("FP-B")], "FP-A", (string[])["C:\\exists-or-not.txt"], English);

        if (resolution is not OutgoingRetryResolution.Failed failed)
        {
            Assert.Fail("设备不在线=失败回执。");
            return;
        }

        Assert.Contains("FP-A", failed.Reason);
    }

    [TestMethod]
    public void ResolveFailsWithoutSourcePaths()
    {
        var resolution = RetryOutgoingTransfer.Resolve(
            (LocalSendDevice[])[Device("FP-A")], "FP-A", [], English);

        Assert.IsTrue(resolution is OutgoingRetryResolution.Failed, "无源路径（文本会话）不可重发。");
    }

    private static LocalSendDevice Device(string fingerprint) => new(
        "Peer",
        "2.2",
        null,
        LocalSendDeviceType.Desktop,
        fingerprint,
        SupportsDownload: false,
        (DeviceEndpoint[])[new DeviceEndpoint(System.Net.IPAddress.Loopback, 53318, LocalSendProtocol.Https)],
        DateTimeOffset.Now);
}
