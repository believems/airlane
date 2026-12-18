using AirLane.Services.Transfers;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 受信任档后台接收浮层的 store 契约：完成短窗自动清空、短窗内被新接收覆盖
/// 时不误清、已完成请求的迟到进度帧按代次丢弃、Clear 带所有权校验。
/// </summary>
[TestClass]
public sealed class IncomingReceptionStoreTests
{
    [TestInitialize]
    public void ResetStore() => IncomingReceptionStore.Reset();

    [TestMethod]
    public void LateProgressFrameAfterCompletionIsDropped()
    {
        IncomingReceptionStore.PublishCompleted(Guid.Parse("00000000-0000-0000-0000-000000000001"), "Mac", 2);
        // 完成后同请求的迟到进度帧不得把浮层回退为进行中。
        IncomingReceptionStore.PublishProgress(Guid.Parse("00000000-0000-0000-0000-000000000001"), "Mac", 2, 1, 100);

        var current = IncomingReceptionStore.Current;
        Assert.IsNotNull(current);
        Assert.IsTrue(current.IsCompleted, "迟到进度帧按代次丢弃，完成态不回退。");

        // 新请求的进度正常覆盖。
        IncomingReceptionStore.PublishProgress(Guid.Parse("00000000-0000-0000-0000-000000000002"), "Phone", 3, 10, 100);
        current = IncomingReceptionStore.Current;
        Assert.IsNotNull(current);
        Assert.AreEqual(Guid.Parse("00000000-0000-0000-0000-000000000002"), current.RequestId);
        Assert.IsFalse(current.IsCompleted);
    }

    [TestMethod]
    public void ClearOnlyRemovesTheOwningRequestBanner()
    {
        IncomingReceptionStore.PublishProgress(Guid.Parse("00000000-0000-0000-0000-000000000001"), "Mac", 1, 5, 100);
        // 别的请求失败清浮层：所有权不符，不动当前展示。
        IncomingReceptionStore.Clear(Guid.Parse("00000000-0000-0000-0000-000000000099"));
        Assert.IsNotNull(IncomingReceptionStore.Current);

        // 本请求失败清浮层：正常清除。
        IncomingReceptionStore.Clear(Guid.Parse("00000000-0000-0000-0000-000000000001"));
        Assert.IsNull(IncomingReceptionStore.Current);
    }

    [TestMethod]
    [Timeout(20_000)]
    public async Task CompletedBannerClearsItselfAfterTheShortWindow()
    {
        IncomingReceptionStore.PublishCompleted(Guid.Parse("00000000-0000-0000-0000-000000000001"), "Mac", 2);

        var completed = IncomingReceptionStore.Current;
        Assert.IsNotNull(completed);
        Assert.IsTrue(completed.IsCompleted);
        Assert.AreEqual("Mac", completed.SenderAlias);

        await Task.Delay(TimeSpan.FromSeconds(5));
        Assert.IsNull(IncomingReceptionStore.Current, "完成态短窗到期后浮层自动清空。");
    }

    [TestMethod]
    [Timeout(20_000)]
    public async Task CompletedBannerDoesNotClearANewerReception()
    {
        IncomingReceptionStore.PublishCompleted(Guid.Parse("00000000-0000-0000-0000-000000000001"), "Mac", 1);
        // 短窗内新的入站接收到达（覆盖为进行中）。
        await Task.Delay(TimeSpan.FromMilliseconds(200));
        IncomingReceptionStore.PublishProgress(Guid.Parse("00000000-0000-0000-0000-000000000002"), "Phone", 3, 10, 100);

        await Task.Delay(TimeSpan.FromSeconds(5));
        var current = IncomingReceptionStore.Current;
        Assert.IsNotNull(current, "旧完成态的短窗到期不得清掉新的进行中接收。");
        Assert.AreEqual("Phone", current.SenderAlias);
        Assert.IsFalse(current.IsCompleted);
    }
}
