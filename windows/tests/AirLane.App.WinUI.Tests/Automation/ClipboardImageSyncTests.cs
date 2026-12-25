using System.Runtime.InteropServices;
using System.Text;
using AirLane.TestSupport;
using AirLane.Services.Automation;
using AirLane.Services.Settings;
using AirLane.Services.Transfers;
using LocalSendDotNet;
using Microsoft.VisualStudio.TestTools.UnitTesting;
using Microsoft.UI.Reactor.Localization;
using static AirLane.Services.Transfers.TransferPresentation;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// 图片剪贴板批（M3a 任务 7-9）：probe 图片读写契约、watcher 双探测、
/// 自动同步图片分支（开关/预检/负载形态）、接收判定矩阵（四形态+边界）、
/// 写回编排（归一+带抑制+通知）。
/// </summary>
[TestClass]
public sealed class ClipboardImageSyncTests
{
    private static readonly byte[] PngPayload =
    [
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // PNG 签名
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, // IHDR
        .. new byte[24],
    ];

    /// <summary>可编程剪贴板探测桩：序列号手动推进，文本/图片按需返回。</summary>
    private sealed class FakeClipboardProbe : IClipboardProbe
    {
        private uint _sequence;
        private string? _text;
        private byte[]? _image;

        public List<string> WrittenTexts { get; } = [];
        public List<byte[]> WrittenImages { get; } = [];

        public uint AdvanceSequenceWithImage(byte[] image)
        {
            _sequence++;
            _text = null;
            _image = image;
            return _sequence;
        }

        public uint AdvanceSequence(string? text)
        {
            _sequence++;
            _text = text;
            _image = null;
            return _sequence;
        }

        public uint GetSequenceNumber() => _sequence;

        public Task<string?> TryGetTextAsync() => Task.FromResult(_text);

        public Task<bool> TrySetTextAsync(string text)
        {
            WrittenTexts.Add(text);
            return Task.FromResult(true);
        }

        public Task<byte[]?> TryGetImageAsync() => Task.FromResult(_image);

        public Task<bool> TrySetImageAsync(byte[] png)
        {
            WrittenImages.Add(png);
            return Task.FromResult(true);
        }
    }

    private static AppSettings ImageSyncSettings(Func<AppSettings, AppSettings> configure) =>
        configure(AppSettings.Default with { ClipboardImageSyncEnabled = true });

    private static LocalSendDevice Device(string alias, string fingerprint) => new(
        alias,
        "2.2",
        Environment.MachineName,
        LocalSendDeviceType.Desktop,
        fingerprint,
        true,
        (DeviceEndpoint[])[new DeviceEndpoint(System.Net.IPAddress.Loopback, 53317, LocalSendProtocol.Https)],
        DateTimeOffset.UtcNow);

    private static IncomingItem Item(
        string fileName,
        string contentType,
        long size = 1024) => new(
        "item-1",
        fileName,
        size,
        contentType,
        Sha256: null,
        Preview: null,
        Modified: null,
        Accessed: null);

    // ——— 任务 7：probe 图片读写契约（fake 注入） ———

    [TestMethod]
    public async Task ImageDetectionDeliversThePngBytesThroughOnNewImage()
    {
        var probe = new FakeClipboardProbe();
        var watcher = new ClipboardWatcher(probe, TimeSpan.FromMilliseconds(10));
        var delivered = new List<byte[]>();
        watcher.OnNewImage = image => { delivered.Add(image); return Task.CompletedTask; };

        probe.AdvanceSequenceWithImage(PngPayload);
        var triggered = await watcher.CheckOnceAsync();

        Assert.IsTrue(triggered, "A clipboard image change must be delivered.");
        CollectionAssert.AreEqual(new List<byte[]> { PngPayload }, delivered,
            "The watcher hands the raw PNG bytes to the image handler.");
    }

    [TestMethod]
    public async Task ImageWriteBackRecordsBytesAndSuppressesTheNextPoll()
    {
        // 写回（I1 回环抑制的图片等价）：写入剪贴板并记录新序列号，下一轮
        // 轮询必须吞掉该变化——A↔B 双向开图片同步不会互相放大。
        var probe = new FakeClipboardProbe();
        var watcher = new ClipboardWatcher(probe, TimeSpan.FromMilliseconds(10));
        var delivered = new List<byte[]>();
        watcher.OnNewImage = image => { delivered.Add(image); return Task.CompletedTask; };

        Assert.IsTrue(await watcher.WriteBackImageAsync(PngPayload));
        CollectionAssert.AreEqual(new List<byte[]> { PngPayload }, probe.WrittenImages,
            "Write-back must go through the probe image write path.");
        Assert.IsFalse(await watcher.CheckOnceAsync(), "The write-back change must be suppressed.");
        Assert.AreEqual(0, delivered.Count);

        // 写回后用户复制新图片：正常触发（抑制不吞掉后续真实变化）。
        var nextImage = new byte[] { 0x89, 0x50, 0x4E, 0x47, 0x02 };
        probe.AdvanceSequenceWithImage(nextImage);
        Assert.IsTrue(await watcher.CheckOnceAsync());
        CollectionAssert.AreEqual(new List<byte[]> { nextImage }, delivered);
    }

    [TestMethod]
    public async Task IdenticalImageWithinTheDuplicateWindowIsDeliveredOnce()
    {
        var probe = new FakeClipboardProbe();
        var watcher = new ClipboardWatcher(probe, TimeSpan.FromMilliseconds(10));
        var delivered = 0;
        watcher.OnNewImage = _ => { delivered++; return Task.CompletedTask; };

        probe.AdvanceSequenceWithImage(PngPayload);
        await watcher.CheckOnceAsync();
        probe.AdvanceSequenceWithImage((byte[])PngPayload.Clone());
        var second = await watcher.CheckOnceAsync();

        Assert.IsFalse(second, "Identical image bytes inside the duplicate window are not delivered twice.");
        Assert.AreEqual(1, delivered);
    }

    [TestMethod]
    public async Task TextTakesPriorityWhenBothShapesAreProbed()
    {
        // 双探测回归：文本与图片不会同时命中（写板互斥），文本优先短路。
        var probe = new FakeClipboardProbe();
        var watcher = new ClipboardWatcher(probe, TimeSpan.FromMilliseconds(10));
        var texts = new List<string>();
        var images = 0;
        watcher.OnNewText = text => { texts.Add(text); return Task.CompletedTask; };
        watcher.OnNewImage = _ => { images++; return Task.CompletedTask; };

        probe.AdvanceSequence("plain text");
        Assert.IsTrue(await watcher.CheckOnceAsync());
        Assert.AreEqual(0, images, "A text change must not be treated as an image.");

        probe.AdvanceSequenceWithImage(PngPayload);
        Assert.IsTrue(await watcher.CheckOnceAsync());
        Assert.AreEqual(1, images, "An image change still delivers after text has been seen.");
    }

    // ——— 任务 8：自动图片同步决策 ———

    [TestMethod]
    public async Task ImageSyncSendsClipboardPngWithImagePngMimeTypePerTarget()
    {
        var sent = new List<(LocalSendDevice Device, IReadOnlyList<SendItem> Items)>();
        Task<bool> Sender(LocalSendDevice device, IReadOnlyList<SendItem> items, bool verify, CancellationToken token)
        {
            sent.Add((device, items));
            return Task.FromResult(true);
        }

        var settings = ImageSyncSettings(settings => settings with
        {
            ClipboardSyncTargetFingerprints = (string[])["AA11", "BB22"],
        });
        var targets = (LocalSendDevice[])[Device("Desktop A", "AA11"), Device("Laptop B", "BB22")];

        await AutoClipboardSync.SendImageAsync(
            Sender, targets, settings, PngPayload, notifyImageTooLarge: () => { }, CancellationToken.None);

        Assert.AreEqual(2, sent.Count, "Each configured target receives its own silent session.");
        foreach (var (device, items) in sent)
        {
            Assert.IsInstanceOfType<SendStreamItem>(items.Single());
            var item = (SendStreamItem)items.Single();
            Assert.AreEqual("clipboard.png", item.FileName, "The image payload uses the unified clipboard.png name.");
            Assert.AreEqual("image/png", item.ContentType, "The image payload uses the image/png MIME type.");
        }
    }

    [TestMethod]
    public async Task ImageOverTheLimitIsNotSentAndNotifies()
    {
        var sent = 0;
        var notified = 0;
        var oversized = new byte[Services.Transfers.TransferPresentation.ClipboardImageByteLimit + 1];

        await AutoClipboardSync.SendImageAsync(
            (_, _, _, _) => { sent++; return Task.FromResult(true); },
            (LocalSendDevice[])[Device("Desktop A", "AA11")],
            ImageSyncSettings(settings => settings),
            oversized,
            notifyImageTooLarge: () => notified++,
            CancellationToken.None);

        Assert.AreEqual(0, sent, "An image over 64MB must not be sent (send-side pre-check).");
        Assert.AreEqual(1, notified, "The too-large image notification fires exactly once.");
    }

    /// <summary>分类门控（剪贴板同步分类关）：超限预检仍拦发，但不再弹提示。</summary>
    [TestMethod]
    public async Task ImageOverTheLimitStaysSilentWhenClipboardSyncNotificationsAreOff()
    {
        var sent = 0;
        var notified = 0;
        var oversized = new byte[Services.Transfers.TransferPresentation.ClipboardImageByteLimit + 1];

        await AutoClipboardSync.SendImageAsync(
            (_, _, _, _) => { sent++; return Task.FromResult(true); },
            (LocalSendDevice[])[Device("Desktop A", "AA11")],
            ImageSyncSettings(settings => settings with { NotificationsClipboardSyncEnabled = false }),
            oversized,
            notifyImageTooLarge: () => notified++,
            CancellationToken.None);

        Assert.AreEqual(0, sent, "The pre-check still blocks the send regardless of notification gating.");
        Assert.AreEqual(0, notified, "A disabled clipboard-sync category must suppress the too-large notice.");
    }

    [TestMethod]
    public async Task ImageSyncStaysSilentWhenTheImageToggleIsOff()
    {
        var sent = 0;
        var notified = 0;

        await AutoClipboardSync.SendImageAsync(
            (_, _, _, _) => { sent++; return Task.FromResult(true); },
            (LocalSendDevice[])[Device("Desktop A", "AA11")],
            ImageSyncSettings(settings => settings with { ClipboardImageSyncEnabled = false }),
            PngPayload,
            notifyImageTooLarge: () => notified++,
            CancellationToken.None);

        Assert.AreEqual(0, sent, "The image branch is gated by ClipboardImageSyncEnabled.");
        Assert.AreEqual(0, notified, "A disabled toggle is silent, not a size failure.");
    }

    [TestMethod]
    public async Task ImageSyncSkipsSuppressedTargetsWhileServingTheRest()
    {
        // 图片分支与文本分支同口径（对齐 macOS dad7559）：连续失败达阈值的
        // 目标本轮跳过，其余目标照常；键为测试内唯一指纹（闸为进程级静态）。
        var suppressed = $"BK-{Guid.NewGuid():N}";
        var healthy = $"BK-{Guid.NewGuid():N}";
        for (var i = 0; i < 3; i++)
            AutoSyncBackoffGate.RecordFailure(suppressed);

        var sent = new List<string>();
        await AutoClipboardSync.SendImageAsync(
            (device, _, _, _) => { sent.Add(device.Fingerprint); return Task.FromResult(true); },
            (LocalSendDevice[])[Device("Suppressed", suppressed), Device("Healthy", healthy)],
            ImageSyncSettings(settings => settings),
            PngPayload,
            notifyImageTooLarge: () => { },
            CancellationToken.None);

        CollectionAssert.AreEqual(
            new[] { healthy },
            sent.ToArray(),
            "图片分支暂停中的目标本轮跳过（不发），其余目标照常。");
    }

    [TestMethod]
    public void ClipboardImageLimitMatchesTheMacSharedConstant()
    {
        Assert.AreEqual(67108864L, ClipboardImageByteLimit, "64MB 常量双端同值（67108864）。");
    }

    // ——— 任务 9：接收判定矩阵（与 macOS ClipboardPayloadRules 同口径） ———

    [TestMethod]
    public void ClipboardImageTransferMatchesTheFourSupportedFileNameShapes()
    {
        // 形态①：双端自动同步统一形态。
        Assert.IsTrue(IsClipboardImageTransfer([Item("clipboard.png", "image/png")]));
        // 形态②：Windows 手动发送既有（png|jpg|bmp|gif，不含 jpeg）。
        Assert.IsTrue(IsClipboardImageTransfer([Item("clipboard-image.png", "image/png")]));
        Assert.IsTrue(IsClipboardImageTransfer([Item("clipboard-image.jpg", "image/jpeg")]));
        Assert.IsTrue(IsClipboardImageTransfer([Item("clipboard-image.bmp", "image/bmp")]));
        Assert.IsTrue(IsClipboardImageTransfer([Item("clipboard-image.gif", "image/gif")]));
        // 形态③：macOS 旧版互通（Mac_Clipboard_<非空纯数字>.png）。
        Assert.IsTrue(IsClipboardImageTransfer([Item("Mac_Clipboard_1760000000.png", "image/png")]));
        // 形态④：官方宽化（clipboard_ 前缀 + png|jpg|jpeg|gif|bmp 扩展，不校验日期结构）。
        Assert.IsTrue(IsClipboardImageTransfer([Item("clipboard_2026-12-10_10-30.png", "image/png")]));
        Assert.IsTrue(IsClipboardImageTransfer([Item("clipboard_something.jpeg", "image/jpeg")]));
        Assert.IsTrue(IsClipboardImageTransfer([Item("clipboard_1.gif", "image/gif")]));
    }

    [TestMethod]
    public void ClipboardImageTransferRejectsOrdinaryImagesAndWrongExtensions()
    {
        Assert.IsFalse(IsClipboardImageTransfer([Item("photo.png", "image/png")]), "普通图片文件名不命中。");
        Assert.IsFalse(IsClipboardImageTransfer([Item("clipboard-image.jpeg", "image/jpeg")]),
            "形态②不含 jpeg 扩展（jpeg 只在形态④命中）。");
        Assert.IsFalse(IsClipboardImageTransfer([Item("clipboard.txt", "text/plain")]), "文本负载不进图片判定。");
        Assert.IsFalse(IsClipboardImageTransfer([Item("clipboard_x.txt", "image/png")]), "扩展不在集合内不命中。");
        Assert.IsFalse(IsClipboardImageTransfer([Item("Mac_Clipboard_.png", "image/png")]), "空数字段不命中。");
        Assert.IsFalse(IsClipboardImageTransfer([Item("Mac_Clipboard_abc.png", "image/png")]), "非纯数字不命中。");
        Assert.IsFalse(IsClipboardImageTransfer([Item("report.pdf", "application/pdf")]), "MIME 不在四类集合内。");
    }

    [TestMethod]
    public void ClipboardImageTransferRejectsBoundaryViolations()
    {
        Assert.IsFalse(IsClipboardImageTransfer([Item("clipboard.png", "image/png", ClipboardImageByteLimit + 1)]),
            "超过 64MB 上限不命中（判定与发送预检共用常量）。");
        Assert.IsTrue(IsClipboardImageTransfer([Item("clipboard.png", "image/png", ClipboardImageByteLimit)]),
            "恰为 64MB 上限命中（开下闭上）。");
        Assert.IsFalse(IsClipboardImageTransfer([Item("clipboard.png", "image/png", 0)]), "0 字节负载不命中。");
        Assert.IsFalse(IsClipboardImageTransfer([
                Item("clipboard.png", "image/png"),
                Item("second.png", "image/png")]),
            "整会话单文件条件：多项会话不命中（第一项也不短路写回）。");
    }

    [TestMethod]
    public void ClipboardImageTransferIsCaseInsensitiveAndToleratesMimeParameters()
    {
        Assert.IsTrue(IsClipboardImageTransfer([Item("CLIPBOARD.PNG", "IMAGE/PNG")]), "文件名与 MIME 大小写不敏感。");
        Assert.IsTrue(IsClipboardImageTransfer([Item("Clipboard-Image.JPG", "Image/JPEG")]));
        Assert.IsTrue(IsClipboardImageTransfer([Item("mac_clipboard_1700000000.PNG", "image/png")]));
        Assert.IsTrue(IsClipboardImageTransfer([Item("clipboard_2026-12-10_10-30.PNG", "IMAGE/PNG")]));
        Assert.IsTrue(IsClipboardImageTransfer([Item("clipboard.png", "image/png; charset=binary")]),
            "MIME 带 charset 参数取分号前比较。");
        Assert.IsTrue(IsClipboardImageTransfer([Item("photos/clipboard.png", "image/png")]),
            "带相对路径分量的文件名按末段名判定。");
    }

    // ——— 任务 9：写回编排（fake 注入） ———

    [TestMethod]
    public async Task WriteBackFlowNormalizesNonPngPayloadsAndNotifiesOnSuccess()
    {
        // 转码真机路径：构造真实 PNG（WIC 编码 2×2 BGRA），再验证非 PNG 负载归一。
        var encoded = Services.Platform.WicImageCodec.TryEncodePng(2, 2, [0xFF, 0x00, 0x00, 0xFF, 0x00, 0xFF, 0x00, 0xFF, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]);
        Assert.IsNotNull(encoded, "WIC PNG 编码在本机可用（编码回环的前置）。");
        Assert.IsTrue(Services.Platform.WicImageCodec.HasPngSignature(encoded));

        await using var directory = new TemporaryDirectory();
        var path = Path.Combine(directory.Path, "clipboard.png");
        await File.WriteAllBytesAsync(path, encoded);

        var writeBacks = new List<byte[]>();
        var notifications = new List<string>();
        var t = new IntlAccessor("en-US", global::AirLane.AppShell.Resources, new MessageCache());
        var copied = await ClipboardImageReceiveFlow.WriteBackAsync(
            path,
            "Desktop A",
            () => t,
            writeBack: async image =>
            {
                writeBacks.Add(image);
                return await Task.FromResult(true);
            },
            notify: (title, message, kind) => notifications.Add($"{title}|{message}|{kind}"));

        Assert.IsTrue(copied, "A valid PNG payload writes back successfully.");
        CollectionAssert.AreEqual(new List<byte[]> { encoded }, writeBacks,
            "PNG 负载直通写回（不再重编码）。");
        Assert.AreEqual(1, notifications.Count);
        StringAssert.Contains(notifications[0], "Clipboard image");
        StringAssert.Contains(notifications[0], "Desktop A");
        StringAssert.Contains(notifications[0], "clipboard-image-received");
    }

    [TestMethod]
    public async Task WriteBackFlowNotifiesClipboardImageWriteFailedWhenWritingFails()
    {
        await using var directory = new TemporaryDirectory();
        var path = Path.Combine(directory.Path, "clipboard.png");
        await File.WriteAllBytesAsync(path, PngPayload);

        var notifications = new List<string>();
        var t = new IntlAccessor("en-US", global::AirLane.AppShell.Resources, new MessageCache());
        var copied = await ClipboardImageReceiveFlow.WriteBackAsync(
            path,
            "Desktop A",
            () => t,
            writeBack: _ => Task.FromResult(false),
            notify: (title, message, kind) => notifications.Add($"{title}|{message}|{kind}"));

        Assert.IsFalse(copied);
        Assert.AreEqual(1, notifications.Count, "写回失败必须通知 ClipboardImageWriteFailed。");
        StringAssert.Contains(notifications[0], "clipboard-image-write-failed");
    }

    [TestMethod]
    public async Task WriteBackFlowTreatsUndecodablePayloadAsWriteFailure()
    {
        await using var directory = new TemporaryDirectory();
        var path = Path.Combine(directory.Path, "clipboard.png");
        await File.WriteAllBytesAsync(path, [0x00, 0x01, 0x02, 0x03, 0x04]);

        var writeBacks = 0;
        var notifications = new List<string>();
        var t = new IntlAccessor("en-US", global::AirLane.AppShell.Resources, new MessageCache());
        var copied = await ClipboardImageReceiveFlow.WriteBackAsync(
            path,
            "Desktop A",
            () => t,
            writeBack: _ => { writeBacks++; return Task.FromResult(true); },
            notify: (title, message, kind) => notifications.Add(kind));

        Assert.IsFalse(copied, "非图片负载（解码失败）按写回失败处理，不把原字节写进 PNG 槽位。");
        Assert.AreEqual(0, writeBacks, "写回路径未被调用。");
        CollectionAssert.AreEqual(new List<string> { "clipboard-image-write-failed" }, notifications);
    }

    // ——— 任务 7：WIC 与 Win32 真机路径（本机自测口径） ———

    /// <summary>最小合法 PNG（8×8 纯红，IHDR/IDAT/IEND 齐全）——解码路径对照负载。</summary>
    private static readonly byte[] MinimalPng =
    [
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x08, 0x00, 0x00, 0x00, 0x08, 0x08, 0x06, 0x00, 0x00, 0x00, 0xC4, 0x0F, 0xBE,
        0x8B, 0x00, 0x00, 0x00, 0x11, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x60, 0x60, 0xF8, 0xFF,
        0x1F, 0x3F, 0x1E, 0x11, 0x0A, 0x00, 0x43, 0x57, 0x7F, 0x81, 0x9B, 0x5B, 0x75, 0x3B, 0x00, 0x00,
        0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
    ];

    [TestMethod]
    public void WicCodecDecodesACompleteMinimalPng()
    {
        var decoded = Services.Platform.WicImageCodec.TryDecodeToBgra(MinimalPng);
        Assert.IsNotNull(decoded, "A complete minimal PNG must decode through the WIC stream path.");
        Assert.AreEqual(8, decoded!.Value.Width);
        Assert.AreEqual(8, decoded.Value.Height);
    }

    [TestMethod]
    public void WicCodecRoundTripsBgraPixelsThroughPng()
    {
        // 2×1 BGRA：红/绿像素（top-down）。
        var bgra = new byte[]
        {
            0x00, 0x00, 0xFF, 0xFF, // B G R A = red
            0x00, 0xFF, 0x00, 0xFF, // green
        };
        var png = Services.Platform.WicImageCodec.TryEncodePng(2, 1, bgra);
        Assert.IsNotNull(png, "Encoding must succeed on a real WIC factory.");
        Assert.IsTrue(Services.Platform.WicImageCodec.HasPngSignature(png));

        var decoded = Services.Platform.WicImageCodec.TryDecodeToBgra(png!);
        Assert.IsNotNull(decoded);
        Assert.AreEqual(2, decoded!.Value.Width);
        Assert.AreEqual(1, decoded.Value.Height);
        CollectionAssert.AreEqual(bgra, decoded.Value.Pixels, "BGRA 像素经 PNG 编解码往返保持一致。");
    }

    [TestMethod]
    public async Task WindowsClipboardProbeReadsBackItsOwnImageWriteFromThreadPoolThreads()
    {
        // 生产轮询链路线程池 MTA 语境的 Win32 probe 图片读写（真剪贴板）。
        // 写入负载用 WIC 编码的完整 PNG（写板需要解码为 DIBV5 像素）。
        var png = Services.Platform.WicImageCodec.TryEncodePng(2, 2,
            [0x00, 0x00, 0xFF, 0xFF, 0x00, 0xFF, 0x00, 0xFF, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]);
        Assert.IsNotNull(png, "WIC 编码可用是本测试的前置。");

        var probe = new WindowsClipboardProbe();
        string? beforeText = null;
        try
        {
            beforeText = await probe.TryGetTextAsync().ConfigureAwait(false);

            Assert.IsTrue(
                await probe.TrySetImageAsync(png!).ConfigureAwait(false),
                "Writing a CF_DIBV5+PNG image from a thread-pool thread must succeed.");
            var sequenceAfterWrite = probe.GetSequenceNumber();
            Assert.AreNotEqual(0u, sequenceAfterWrite, "An image write must bump the clipboard sequence number.");

            // 直取路径：PNG 优先口径下读回字节与写入 PNG 字节逐字节相等。
            var read = await probe.TryGetImageAsync().ConfigureAwait(false);
            Assert.IsNotNull(read, "The written image must be readable (PNG format attached first).");
            CollectionAssert.AreEqual(png, read,
                "PNG 优先直取：读回字节与原写入 PNG 字节相等。");
        }
        finally
        {
            // 无条件还原为文本形态：不在开发机上留测试残留图片。
            await probe.TrySetTextAsync(beforeText ?? string.Empty).ConfigureAwait(false);
        }
    }

    [TestMethod]
    public async Task WindowsClipboardProbeReencodesWhenOnlyDibIsAvailable()
    {
        // 仅 DIB 无 PNG：读回走 CF_DIBV5 解析重编码，负载为合法 PNG 签名。
        var probe = new WindowsClipboardProbe();
        string? beforeText = null;
        try
        {
            beforeText = await probe.TryGetTextAsync().ConfigureAwait(false);
            ClipboardRaw.WriteFormats(DibV5Only(RawDib()));

            var read = await probe.TryGetImageAsync().ConfigureAwait(false);
            Assert.IsNotNull(read, "A CF_DIBV5-only clipboard must be readable through DIB conversion.");
            Assert.IsTrue(Services.Platform.WicImageCodec.HasPngSignature(read!),
                "DIB 回退路径输出重编码的 PNG 负载。");
        }
        finally
        {
            await probe.TrySetTextAsync(beforeText ?? string.Empty).ConfigureAwait(false);
        }
    }

    [TestMethod]
    public async Task WindowsClipboardProbeFallsBackToPngWhenDibParsingFails()
    {
        // 非标 DIB（解析失败）+PNG 格式可用：兜底直取 PNG，不得静默漏发。
        var png = Services.Platform.WicImageCodec.TryEncodePng(2, 1,
            [0x00, 0x00, 0xFF, 0xFF, 0x00, 0xFF, 0x00, 0xFF]);
        Assert.IsNotNull(png);

        var probe = new WindowsClipboardProbe();
        string? beforeText = null;
        try
        {
            beforeText = await probe.TryGetTextAsync().ConfigureAwait(false);
            ClipboardRaw.WriteFormats((17, new byte[10]), (ClipboardRaw.PngFormat, png!));

            var read = await probe.TryGetImageAsync().ConfigureAwait(false);
            Assert.IsNotNull(read, "DIB 解析失败时 PNG 格式兜底命中。");
            CollectionAssert.AreEqual(png, read, "兜底直取返回 PNG 格式的原始字节。");
        }
        finally
        {
            await probe.TrySetTextAsync(beforeText ?? string.Empty).ConfigureAwait(false);
        }
    }

    /// <summary>构造 2×1 32bpp BI_RGB 的最小合法 DIB（BITMAPINFOHEADER+像素）。</summary>
    private static byte[] RawDib()
    {
        var dib = new byte[48];
        BitConverter.GetBytes(40u).CopyTo(dib, 0);   // biSize
        BitConverter.GetBytes(2).CopyTo(dib, 4);     // biWidth
        BitConverter.GetBytes(1).CopyTo(dib, 8);     // biHeight（bottom-up 正高度）
        BitConverter.GetBytes((ushort)1).CopyTo(dib, 12);   // biPlanes
        BitConverter.GetBytes((ushort)32).CopyTo(dib, 14);  // biBitCount
        // 16..19 biCompression = BI_RGB（0，默认）
        BitConverter.GetBytes(8u).CopyTo(dib, 20);   // biSizeImage
        // 40..47 像素：2×1 BGRA（红/绿）。
        dib[40] = 0x00; dib[41] = 0x00; dib[42] = 0xFF; dib[43] = 0xFF;
        dib[44] = 0x00; dib[45] = 0xFF; dib[46] = 0x00; dib[47] = 0xFF;
        return dib;
    }

    private static (uint Format, byte[] Payload) DibV5Only(byte[] dib) => (17, dib);

    /// <summary>测试内直接写剪贴板原始格式（构造 DIB-only / DIB+PNG 场景，不经 probe 写路径）。</summary>
    private static class ClipboardRaw
    {
        private const uint GMEM_MOVEABLE = 0x0002;

        public static readonly uint PngFormat = RegisterClipboardFormat("PNG");

        public static void WriteFormats(params (uint Format, byte[] Payload)[] entries)
        {
            Assert.IsTrue(OpenClipboard(IntPtr.Zero), "OpenClipboard");
            try
            {
                Assert.IsTrue(EmptyClipboard(), "EmptyClipboard");
                foreach (var (format, payload) in entries)
                {
                    var handle = GlobalAlloc(GMEM_MOVEABLE, (nuint)payload.Length);
                    Assert.AreNotEqual(IntPtr.Zero, handle, "GlobalAlloc");
                    var pointer = GlobalLock(handle);
                    Assert.AreNotEqual(IntPtr.Zero, pointer, "GlobalLock");
                    try
                    {
                        Marshal.Copy(payload, 0, pointer, payload.Length);
                    }
                    finally
                    {
                        GlobalUnlock(handle);
                    }

                    Assert.AreNotEqual(IntPtr.Zero, SetClipboardData(format, handle), "SetClipboardData");
                    // 成功后内存所有权移交系统剪贴板，不可 free。
                }
            }
            finally
            {
                CloseClipboard();
            }
        }

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool OpenClipboard(IntPtr hWndNewOwner);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool CloseClipboard();

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool EmptyClipboard();

        [DllImport("user32.dll", SetLastError = true)]
        private static extern IntPtr SetClipboardData(uint format, IntPtr hMem);

        [DllImport("user32.dll", EntryPoint = "RegisterClipboardFormatW", CharSet = CharSet.Unicode)]
        private static extern uint RegisterClipboardFormat(string lpszFormat);

        [DllImport("kernel32.dll")]
        private static extern IntPtr GlobalAlloc(uint uFlags, nuint dwBytes);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr GlobalLock(IntPtr hMem);

        [DllImport("kernel32.dll")]
        private static extern bool GlobalUnlock(IntPtr hMem);
    }

    private static bool IsClipboardImageTransfer(IncomingItem[] items) =>
        Services.Transfers.TransferPresentation.IsClipboardImageTransfer(items);
}
