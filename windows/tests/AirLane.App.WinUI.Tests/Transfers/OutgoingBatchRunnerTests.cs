using AirLane.Models;
using AirLane.Services.Transfers;
using LocalSendDotNet;
using Microsoft.UI.Reactor.Localization;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 批次失败全清单（OutgoingBatchOutcome.Failures）：逐台 displayName/
/// fingerprint/failureCode 三字段（对齐 Mac SendBatchFailure 形态）＋
/// toast 截断纯函数（前 3 台＋「等 N 台」，完整清单在发送页汇总区）。
/// </summary>
[TestClass]
[TestCategory("Unit")]
[DoNotParallelize]
public sealed class OutgoingBatchRunnerTests
{
    private static readonly IntlAccessor English = new("en-US", global::AirLane.AppShell.Resources, new MessageCache());

    [TestMethod]
    public async Task RunAsyncCollectsTheFullFailureTargetList()
    {
        var completed = Device("FP-A", "Alpha");
        var failed = Device("FP-B", "Beta");
        var pinRejected = Device("FP-C", "Gamma");
        var devices = (LocalSendDevice[])[completed, failed, pinRejected];
        var results = new Dictionary<string, OutgoingTransferResult>(StringComparer.Ordinal)
        {
            ["FP-A"] = new OutgoingTransferResult.Completed(Guid.NewGuid(), []),
            ["FP-B"] = new OutgoingTransferResult.Failed(
                Guid.NewGuid(), [], new TransferFailureInfo("failed", "connection refused", null)),
            ["FP-C"] = new OutgoingTransferResult.PinRequired(Guid.NewGuid(), InvalidPin: true),
        };

        var outcome = await OutgoingBatchRunner.RunAsync(
            devices,
            device => Task.FromResult(results[device.Fingerprint]),
            exception => exception.Message);

        Assert.AreEqual(BroadcastOutcomeKind.PartiallySucceeded, outcome.Kind);
        Assert.AreEqual(3, outcome.TotalCount);
        Assert.AreEqual(1, outcome.SucceededCount);
        var failures = outcome.Failures;
        Assert.AreEqual(2, failures.Count);
        Assert.AreEqual(("Beta", "FP-B", "connection refused"),
            (failures[0].DisplayName, failures[0].Fingerprint, failures[0].FailureCode));
        Assert.AreEqual(("Gamma", "FP-C", "pin-rejected"),
            (failures[1].DisplayName, failures[1].Fingerprint, failures[1].FailureCode));
    }

    [TestMethod]
    public async Task RunAsyncLeavesTheFailureListEmptyWhenAllSucceed()
    {
        var devices = (LocalSendDevice[])[Device("FP-A", "Alpha"), Device("FP-B", "Beta")];

        var outcome = await OutgoingBatchRunner.RunAsync(
            devices,
            _ => Task.FromResult<OutgoingTransferResult>(new OutgoingTransferResult.Completed(Guid.NewGuid(), [])),
            exception => exception.Message);

        Assert.AreEqual(BroadcastOutcomeKind.AllSucceeded, outcome.Kind);
        Assert.IsEmpty(outcome.Failures);
        Assert.IsNull(outcome.FirstError);
    }

    [TestMethod]
    public async Task StarterExceptionsBecomePerTargetFailures()
    {
        var devices = (LocalSendDevice[])[Device("FP-X", "Xray")];

        var outcome = await OutgoingBatchRunner.RunAsync(
            devices,
            _ => Task.FromException<OutgoingTransferResult>(new InvalidOperationException("boom")),
            exception => exception.Message);

        Assert.AreEqual(BroadcastOutcomeKind.Failed, outcome.Kind);
        var failure = Assert.ContainsSingle(outcome.Failures);
        Assert.AreEqual("boom", failure.FailureCode);
    }

    [TestMethod]
    public async Task DeclinedTargetsCarryTheReasonShortCodeForFirstErrorAndFailureList()
    {
        // 拒绝原因短码单源汇合点：批次首因与逐台失败清单同经
        // DeclineShortCode 取值（declined-untrusted 等，区别于通用 declined）。
        var declined = Device("FP-D", "Delta");
        var devices = (LocalSendDevice[])[declined];

        var outcome = await OutgoingBatchRunner.RunAsync(
            devices,
            _ => Task.FromResult<OutgoingTransferResult>(
                new OutgoingTransferResult.Declined(Guid.NewGuid(), TransferDeclineReason.Untrusted)),
            exception => exception.Message);

        Assert.AreEqual("declined-untrusted", outcome.FirstError, "批次首因短码带拒绝原因。");
        var failure = Assert.ContainsSingle(outcome.Failures);
        Assert.AreEqual("declined-untrusted", failure.FailureCode, "逐台失败清单短码带拒绝原因。");
    }

    [TestMethod]
    public void BatchFailureBodyTruncatesAtThreeDevicesAndCountsTheRest()
    {
        var failures = (OutgoingBatchFailure[])
        [
            new("D1", "FP-1", "pin"),
            new("D2", "FP-2", "rate-limited"),
            new("D3", "FP-3", "declined"),
            new("D4", "FP-4", "pin-rejected"),
            new("D5", "FP-5", "failed"),
        ];

        var body = TransferPresentation.BatchFailureBody(English, "status line", failures);

        var lines = body.Split('\n');
        Assert.AreEqual(5, lines.Length, "状态行+3 明细行+等 N 台");
        Assert.AreEqual("status line", lines[0]);
        Assert.IsTrue(lines[1].StartsWith("D1:", StringComparison.Ordinal));
        Assert.IsTrue(lines[2].StartsWith("D2:", StringComparison.Ordinal));
        Assert.IsTrue(lines[3].StartsWith("D3:", StringComparison.Ordinal));
        Assert.AreEqual(
            English.Message(new("App", "SendBroadcastFailureMore"), ("count", 2)),
            lines[^1]);
        Assert.IsFalse(body.Contains("D4", StringComparison.Ordinal), "截断后不出现第 4 台明细。");
    }

    [TestMethod]
    public void BatchFailureBodyListsEveryDeviceUpToThree()
    {
        var failures = (OutgoingBatchFailure[])
        [
            new("D1", "FP-1", "pin"),
            new("D2", "FP-2", "peer-busy"),
            new("D3", "FP-3", "cancelled"),
        ];

        var body = TransferPresentation.BatchFailureBody(English, "status line", failures);

        Assert.IsFalse(body.Contains(
            English.Message(new("App", "SendBroadcastFailureMore"), ("count", 0)),
            StringComparison.Ordinal), "不超过 3 台不出现「等 N 台」。");
        Assert.IsTrue(body.Contains("D3", StringComparison.Ordinal));
    }

    private static LocalSendDevice Device(string fingerprint, string alias) => new(
        alias,
        "2.2",
        null,
        LocalSendDeviceType.Desktop,
        fingerprint,
        SupportsDownload: false,
        (DeviceEndpoint[])[new DeviceEndpoint(System.Net.IPAddress.Loopback, 53318, LocalSendProtocol.Https)],
        DateTimeOffset.Now);

    [TestCleanup]
    public void ResetSummaryStore() => OutgoingBatchSummaryStore.Dismiss();

    [TestMethod]
    public void SummaryStoreRemovesRetriedRowsAndEmptiesTheSlot()
    {
        var summary = new OutgoingBatchSummary(
            2,
            0,
            (OutgoingBatchSummaryRow[])
            [
                new("Alpha", "FP-A", "pin"),
                new("Beta", "FP-B", "failed"),
            ],
            (string[])["C:\\a.txt"]);
        OutgoingBatchSummaryStore.Publish(summary);
        Assert.AreEqual(summary, OutgoingBatchSummaryStore.Current);

        OutgoingBatchSummaryStore.RemoveRow("FP-A");
        var remaining = OutgoingBatchSummaryStore.Current!;
        Assert.AreEqual(1, remaining.Failures.Count);
        Assert.AreEqual("Beta", remaining.Failures[0].DisplayName);
        Assert.AreSequenceEqual((string[])["C:\\a.txt"], remaining.SourcePaths, "源路径不随行出列（后续行重试共用）。");

        OutgoingBatchSummaryStore.RemoveRow("fp-b");
        Assert.IsNull(OutgoingBatchSummaryStore.Current, "末行出列即单槽归空（指纹大小写不敏感）。");

        // 未发布态的出列/收起为无操作。
        OutgoingBatchSummaryStore.RemoveRow("FP-A");
        OutgoingBatchSummaryStore.Dismiss();
        Assert.IsNull(OutgoingBatchSummaryStore.Current);
    }
}
