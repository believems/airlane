using System.Collections.Concurrent;
using AirLane.Services.Activation;
using AirLane.Services.Devices;
using LocalSendDotNet;
using Microsoft.UI.Reactor.Localization;
using Microsoft.VisualStudio.TestTools.UnitTesting.AppContainer;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 群发 D2（批路径不逐台弹 PIN）：批次被拒台静默终态（有记忆台 401 仍先作废
/// 库存、无记忆台无提示），不出现任何 PIN 弹窗（pinGate 仅手动单发用）；
/// 失败面收敛到批汇总首因＋单次批通知（首因文案含 PIN 被拒）。通知计数与
/// 文案经 <see cref="AppNotificationService.ShowSink"/> 注入捕获——未注册
/// 宿主的真实链静默失败，计数面只能经钩子实证（单次批通知 ⇒ 1；逐台通知
/// 泄漏 ⇒ &gt;1）。
/// </summary>
[TestClass]
[TestCategory("UI")]
[DoNotParallelize]
public sealed class UseSendTransferBatchPinSilenceTests
{
    private static readonly IntlAccessor English = new("en-US", global::AirLane.AppShell.Resources, new MessageCache());

    [UITestMethod]
    public async Task BatchDoesNotPromptPerDeviceAndReportsASingleSummaryNotification()
    {
        var fingerprintWithSavedPin = $"TEST-{Guid.NewGuid():N}";
        var fingerprintWithoutSavedPin = $"TEST-{Guid.NewGuid():N}";
        await using var fixture = await PinMemoryFixture.CreateAsync(Items());
        TrustedDeviceStore.SetPin(fingerprintWithSavedPin, "1111");
        // 保存值 "1111" 被拒（401 InvalidPin）；无 PIN 请求同样 401（对端要求 PIN）。
        fixture.RespondToPin = static _ => 401;

        var notifications = new ConcurrentQueue<(string Title, string Message, string Kind)>();
        AppNotificationService.ShowSink = (title, message, kind) => notifications.Enqueue((title, message, kind));
        try
        {
            var sendTask = fixture.StartBroadcastAsync(
                (LocalSendDevice[])[
                    fixture.Device(fingerprintWithSavedPin),
                    fixture.Device(fingerprintWithoutSavedPin),
                ]);

            // 群发不得逐台弹 PIN 窗：短窗轮询「弹窗曾出现」立即红。
            var noPromptDeadline = DateTime.UtcNow.AddSeconds(4);
            while (DateTime.UtcNow < noPromptDeadline)
            {
                Assert.IsFalse(
                    fixture.SawPrompt,
                    "群发批路径不得出现 PIN 弹窗（D2：被拒台静默收敛到批汇总）。");
                await Task.Delay(50);
            }

            await sendTask.WaitAsync(TimeSpan.FromSeconds(30));
            Assert.IsFalse(fixture.SawPrompt, "批次全程无 PIN 弹窗。");
            Assert.IsNull(
                TrustedDeviceStore.GetPin(fingerprintWithSavedPin),
                "批路径 401 仍先行作废保存值（I1 前置不因不弹窗而跳过）。");
            Assert.IsNull(
                TrustedDeviceStore.GetPin(fingerprintWithoutSavedPin),
                "无保存值台不落库。");
            await UntilAsync(
                () => notifications.Count >= 1,
                () => $"notifications=[{string.Join("; ", notifications.Select(static n => n.Kind))}]");
            Assert.AreEqual(
                1,
                notifications.Count,
                "被拒批收敛到单次批通知（无逐台失败通知）。");
            var summary = notifications.Single();
            Assert.AreEqual("send-broadcast-failed", summary.Kind, "批失败通知的 kind。");
            Assert.IsTrue(
                summary.Message.Contains(English.Message(new("App", "BatchPinRejected"))),
                "批汇总首因文案含 PIN 被拒（BatchPinRejected）。");
        }
        finally
        {
            AppNotificationService.ShowSink = null;
        }
    }

    private static IReadOnlyList<SelectedSendItem> Items()
    {
        const string payload = "batch pin silence test payload";
        var item = new SendTextItem(payload);
        return (SelectedSendItem[])[new SelectedSendItem(
            Guid.NewGuid(), item, "message.txt", System.Text.Encoding.UTF8.GetByteCount(payload), SelectedSendItemKind.Text)];
    }

    private static async Task UntilAsync(Func<bool> condition, Func<string>? diagnostic = null)
    {
        var deadline = DateTime.UtcNow.AddSeconds(10);
        while (!condition())
        {
            if (DateTime.UtcNow >= deadline)
                Assert.Fail("Timed out waiting for the batch PIN silence test condition. " + diagnostic?.Invoke());
            await Task.Delay(25);
        }
    }
}
