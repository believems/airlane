using AirLane.Services.Transfers;
using Microsoft.VisualStudio.TestTools.UnitTesting;
using static AirLane.Services.Transfers.TransferPresentation;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 接收完成标签键（CompletedLabelKey 单源）：剪贴板图片同步会话完成标签
/// 取剪贴板口径（判定＝剪贴板同步来源会话而非落盘计数——带落盘副本的
/// 写回暂存不出现「已保存」）；零落盘项同口径；文本与通用落盘会话不变。
/// </summary>
[TestClass]
[TestCategory("Unit")]
public sealed class IncomingCompletionLabelTests
{
    [TestMethod]
    public void ClipboardImageSyncSessionsUseTheClipboardCompletionLabel()
    {
        // 剪贴板图片同步会话：零落盘（现行管线形态——写回＋删源）。
        Assert.AreEqual(
            "WrittenToClipboard",
            CompletedLabelKey(showText: false, clipboardImageSyncSession: true, persistedCount: 0));

        // 带落盘副本的剪贴板图片同步会话（防御面：落盘视图含写回暂存项）：
        // 标签仍是剪贴板口径——判定=来源会话，非落盘计数。
        Assert.AreEqual(
            "WrittenToClipboard",
            CompletedLabelKey(showText: false, clipboardImageSyncSession: true, persistedCount: 1));
    }

    [TestMethod]
    public void ZeroPersistedGenericSessionsKeepTheClipboardWording()
    {
        // 零落盘项（全判据多文件剪贴板文本会话——剪贴板同步单发承载）。
        Assert.AreEqual(
            "WrittenToClipboard",
            CompletedLabelKey(showText: false, clipboardImageSyncSession: false, persistedCount: 0));
    }

    [TestMethod]
    public void TextAndGenericPersistedSessionsAreUnchanged()
    {
        Assert.AreEqual(
            "TextReceived",
            CompletedLabelKey(showText: true, clipboardImageSyncSession: false, persistedCount: 1));
        Assert.AreEqual(
            "ContentSaved",
            CompletedLabelKey(showText: false, clipboardImageSyncSession: false, persistedCount: 2));
    }
}
