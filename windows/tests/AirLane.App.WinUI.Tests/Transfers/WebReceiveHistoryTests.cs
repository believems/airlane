using AirLane.Models;
using AirLane.Services.History;
using AirLane.Services.Settings;
using AirLane.Services.Transfers;
using LocalSendDotNet;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// Web 上传 auto-accept 直收的接收历史入账：开关开时与确认管线同映射同
/// 口径入账（含保存路径与发送方别名），开关关时不入账；单文件剪贴板形态
/// 不入账（负载事件承载，macOS 同形）。
/// </summary>
[TestClass]
[TestCategory("Unit")]
public sealed class WebReceiveHistoryTests
{
    private string? _directory;

    [TestInitialize]
    public void SetUp()
    {
        _directory = Path.Combine(Path.GetTempPath(), $"airlane-history-{Guid.NewGuid():N}");
        Directory.CreateDirectory(_directory);
        ReceiveHistoryStore.FilePathOverride = Path.Combine(_directory, "receive-history.json");
        ReceiveHistoryStore.Clear();
    }

    [TestCleanup]
    public void TearDown()
    {
        ReceiveHistoryStore.FilePathOverride = null;
        if (_directory is not null)
            Directory.Delete(_directory, recursive: true);
    }

    [TestMethod]
    public void WebAutoAcceptedCompletionIsRecordedWhenHistoryIsEnabled()
    {
        var request = WebRequest();
        var savedPath = Path.Combine(_directory!, "downloads", "web-upload.txt");
        var completed = new IncomingTransferResult.Completed(
            Guid.NewGuid(),
            (TransferredContentItem[])[new TransferredContentItem("f1", "web-upload.txt", 18, savedPath)]);

        Services.Transfers.IncomingTransferCoordinator.RecordWebCompletion(
            request, completed, AppSettings.Default with { SaveReceiveHistory = true });

        var entry = Assert.ContainsSingle(ReceiveHistoryStore.Entries);
        Assert.AreEqual("web-upload.txt", entry.FileName);
        Assert.AreEqual(savedPath, entry.Path);
        Assert.AreEqual(18L, entry.Size);
        Assert.AreEqual("Web browser", entry.SenderAlias);
    }

    [TestMethod]
    public void WebAutoAcceptedCompletionIsSkippedWhenHistoryIsDisabled()
    {
        var request = WebRequest();
        var completed = new IncomingTransferResult.Completed(
            Guid.NewGuid(),
            (TransferredContentItem[])[new TransferredContentItem("f1", "web-upload.txt", 18, Path.Combine(_directory!, "web-upload.txt"))]);

        Services.Transfers.IncomingTransferCoordinator.RecordWebCompletion(
            request, completed, AppSettings.Default with { SaveReceiveHistory = false });

        Assert.IsEmpty(ReceiveHistoryStore.Entries);
    }

    [TestMethod]
    public void ClipboardFormWebCompletionIsNotRecorded()
    {
        // 单文件剪贴板形态负载不落盘无路径可载（负载事件承载，macOS 同形
        // 不入账），即使开关开。
        var request = WebRequest("clipboard.txt", "text/plain", 18);
        var completed = new IncomingTransferResult.Completed(
            Guid.NewGuid(),
            (TransferredContentItem[])[new TransferredContentItem("f1", "clipboard.txt", 18, null)]);

        Services.Transfers.IncomingTransferCoordinator.RecordWebCompletion(
            request, completed, AppSettings.Default with { SaveReceiveHistory = true });

        Assert.IsEmpty(ReceiveHistoryStore.Entries);
    }

    private static IncomingTransferRequest WebRequest(string fileName = "web-upload.txt", string contentType = "text/plain", long size = 18) => new(
        Guid.NewGuid(),
        Guid.NewGuid(),
        "session",
        new LocalSendDevice(
            "Web browser",
            "2.2",
            null,
            LocalSendDeviceType.Web,
            "FINGERPRINT",
            false,
            (DeviceEndpoint[])[],
            DateTimeOffset.UtcNow),
        (IncomingItem[])[new IncomingItem("f1", fileName, size, contentType, null, null, null, null)],
        DateTimeOffset.UtcNow);
}
