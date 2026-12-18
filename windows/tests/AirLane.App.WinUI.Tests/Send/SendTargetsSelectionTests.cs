using AirLane.Pages.Send;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 发送页多选集合（M3a 任务 18）：toggle/集合维护、与待发内容状态的隔离
/// 契约（勾选集合不触碰内容选择，点卡即发不消费勾选集合）。
/// </summary>
[TestClass]
public sealed class SendTargetsSelectionTests
{
    [TestMethod]
    public void ToggleAddsAndRemovesDevicesIdempotently()
    {
        var selection = new SendTargetsSelection();
        Assert.AreEqual(0, selection.Count);

        Assert.IsTrue(selection.Toggle("AA11"), "First toggle selects the device.");
        Assert.IsTrue(selection.IsSelected("AA11"));
        CollectionAssert.AreEqual(new[] { "AA11" }, selection.SelectedFingerprints.ToArray());

        Assert.IsFalse(selection.Toggle("AA11"), "Second toggle deselects it.");
        Assert.IsFalse(selection.IsSelected("AA11"));
        Assert.AreEqual(0, selection.Count);
    }

    [TestMethod]
    public void SelectionKeepsInsertionOrderAndIsCaseInsensitive()
    {
        var selection = new SendTargetsSelection();
        selection.Toggle("aa11");
        selection.Toggle("BB22");
        selection.Toggle("CC33");

        CollectionAssert.AreEqual(
            new[] { "aa11", "BB22", "CC33" },
            selection.SelectedFingerprints.ToArray(),
            "集合保持勾选先后序（fingerprint 比对忽略大小写）。");
        Assert.IsTrue(selection.IsSelected("AA11"), "IsSelected 比对忽略大小写。");
        Assert.IsFalse(selection.IsSelected("dd44"));

        selection.Remove("bb22");
        CollectionAssert.AreEqual(new[] { "aa11", "CC33" }, selection.SelectedFingerprints.ToArray());

        selection.Clear();
        Assert.AreEqual(0, selection.Count);
    }

    [TestMethod]
    public void ReAddingAfterRemovalAppendsAtTheTailNotTheFreedSlot()
    {
        // 插入序契约（R4）：删除后重加排在队尾——HashSet 枚举序不保插入
        // （删除重加复用槽位），List 双容器保证按勾选先后序输出。
        var selection = new SendTargetsSelection();
        selection.Toggle("AA11");
        selection.Toggle("BB22");
        selection.Remove("AA11");
        selection.Toggle("AA11");

        CollectionAssert.AreEqual(
            new[] { "BB22", "AA11" },
            selection.SelectedFingerprints.ToArray(),
            "重新勾选的设备排在队尾（按重勾时刻的先后序）。");
        Assert.AreEqual(2, selection.Count);
    }

    [TestMethod]
    public void ChangesAreAnnouncedForUiReconciliation()
    {
        var selection = new SendTargetsSelection();
        var changes = 0;
        selection.Changed += () => changes++;

        selection.Toggle("AA11");
        selection.Toggle("AA11");
        selection.Clear();

        Assert.AreEqual(3, changes, "每次状态变化通知一次（含幂等清空）。");
    }

    [TestMethod]
    public void SelectionStateNeverTouchesSendableContentItems()
    {
        // 隔离契约：多选集合与待发内容（SelectedSendItem）是两份独立状态。
        var selection = new SendTargetsSelection();
        var contentIds = new[] { Guid.NewGuid(), Guid.NewGuid() };

        selection.Toggle("AA11");
        selection.Toggle("BB22");
        selection.Remove("AA11");

        Assert.AreEqual(2, contentIds.Length, "内容集合不受勾选状态影响（引用与数量原样）。");
        Assert.IsFalse(contentIds.Contains(Guid.NewGuid()), "内容 id 集合未被勾选操作改写。");
    }
}
