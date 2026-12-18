using Microsoft.VisualStudio.TestTools.UnitTesting;
using AirLane.Services.Transfers;

namespace AirLane.App.WinUI.Tests;

[TestClass]
public sealed class SendBroadcastSummaryTests
{
    [TestMethod]
    [DataRow(3, 3, 0)]
    [DataRow(1, 1, 0)]
    [DataRow(3, 2, 1)]
    [DataRow(3, 1, 1)]
    [DataRow(2, 0, 2)]
    [DataRow(1, 0, 2)]
    public void ClassifySummarizesPerDeviceResults(int total, int succeeded, int expectedKind)
    {
        Assert.AreEqual((BroadcastOutcomeKind)expectedKind, SendBroadcastSummary.Classify(total, succeeded));
    }

    [TestMethod]
    public void StatusKeysCoverTheThreeOutcomeKinds()
    {
        Assert.AreEqual("SendBroadcastComplete", SendBroadcastSummary.StatusResourceKey(BroadcastOutcomeKind.AllSucceeded));
        Assert.AreEqual("SendBroadcastPartial", SendBroadcastSummary.StatusResourceKey(BroadcastOutcomeKind.PartiallySucceeded));
        Assert.AreEqual("SendBroadcastFailed", SendBroadcastSummary.StatusResourceKey(BroadcastOutcomeKind.Failed));
    }
}
