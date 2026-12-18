using System.Net;
using System.Net.Http.Json;
using System.Net.Sockets;
using System.Text.Json;

namespace LocalSendDotNet.Core.Tests;

[TestClass]
public sealed class WebShareTests
{
    [TestMethod, Timeout(20_000)]
    [DataRow("decline")]
    [DataRow("disconnect")]
    [DataRow("stop")]
    [DataRow("timeout")]
    public async Task PendingSnapshotRemovesOffersAfterDecisionDisconnectOrShutdown(string ending)
    {
        var root = TestDirectory.Create();
        var port = GetFreePort();
        var webPort = GetFreePort();
        await using var node = CreateNode(root, port, webPort);
        try
        {
            Assert.IsEmpty(node.GetPendingIncomingTransfers());
            await node.StartAsync();
            await node.StartWebReceiveAsync();
            using var client = CreateClient();
            using var cancellation = new CancellationTokenSource();
            await using var incoming = node.WatchIncomingTransfersAsync().GetAsyncEnumerator();
            var arriving = incoming.MoveNextAsync().AsTask();
            var preparing = client.PostAsJsonAsync($"http://127.0.0.1:{webPort}/api/localsend/v2/prepare-web-upload",
                new { files = new[] { new { id = "pending", fileName = "pending.txt", size = 1, fileType = "text/plain" } } }, cancellation.Token);
            Assert.IsTrue(await arriving.WaitAsync(TimeSpan.FromSeconds(5)));
            var request = incoming.Current;
            Assert.AreEqual(request.RequestId, Assert.ContainsSingle(node.GetPendingIncomingTransfers()).RequestId);
            if (ending == "decline")
            {
                await node.DeclineAsync(request.RequestId);
                using var declined = await preparing;
                Assert.AreEqual(HttpStatusCode.Forbidden, declined.StatusCode);
            }
            else if (ending == "disconnect")
            {
                await cancellation.CancelAsync();
                await Assert.ThrowsAsync<OperationCanceledException>(async () =>
                {
                    using var response = await preparing;
                });
            }
            else if (ending == "stop")
            {
                await node.StopAsync();
                using var stopped = await preparing;
                // Stop cancels the decision wait and also declines pending
                // offers. Either terminal path can win, but not an accepted session.
                Assert.IsTrue(stopped.StatusCode is HttpStatusCode.Forbidden or HttpStatusCode.RequestTimeout);
            }
            else
            {
                using var timedOut = await preparing;
                Assert.AreEqual(HttpStatusCode.RequestTimeout, timedOut.StatusCode);
            }
            var deadline = DateTime.UtcNow.AddSeconds(5);
            while (node.GetPendingIncomingTransfers().Count > 0 && DateTime.UtcNow < deadline)
                await Task.Delay(20);
            Assert.IsEmpty(node.GetPendingIncomingTransfers());
            Assert.IsFalse(File.Exists(Path.Combine(root, "downloads", "pending.txt")));
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    [TestMethod]
    [Timeout(20_000)]
    public async Task ListenerRunsOnlyWhileWebShareSessionsAreActive()
    {
        var root = TestDirectory.Create();
        var port = GetFreePort();
        var webPort = GetFreePort();
        await using var node = CreateNode(root, port, webPort);
        try
        {
            await node.StartAsync();
            using var client = CreateClient();
            // 分享未开启（对齐 macOS 惰性形态）：明文监听不存在，连接直接被拒。
            await Assert.ThrowsAsync<HttpRequestException>(
                () => client.GetAsync($"http://127.0.0.1:{webPort}/"));

            // 主服务（register/prepare-upload/upload/cancel）不承载 Web 分享路由。
            using var notOnMain = await client.PostAsync($"http://127.0.0.1:{port}/api/localsend/v2/prepare-download", content: null);
            Assert.AreEqual(HttpStatusCode.NotFound, notOnMain.StatusCode);

            await node.StartWebShareAsync([new SendTextItem("hello", "hello.txt")], new WebShareOptions { AutoAccept = true });
            using var page = await client.GetAsync($"http://127.0.0.1:{webPort}/");
            Assert.AreEqual(HttpStatusCode.OK, page.StatusCode);
            var html = await page.Content.ReadAsStringAsync();
            Assert.Contains("AirLane", html, StringComparison.Ordinal);
            Assert.Contains("prepare-download", html, StringComparison.Ordinal);

            // 关闭分享即释放端口：之后不再接受连接。
            node.StopWebShare();
            var deadline = DateTime.UtcNow.AddSeconds(5);
            while (DateTime.UtcNow < deadline)
            {
                try
                {
                    using var refused = await client.GetAsync($"http://127.0.0.1:{webPort}/");
                }
                catch (HttpRequestException)
                {
                    return;
                }
            }
            Assert.Fail("The web share listener kept accepting connections after the session stopped.");
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    [TestMethod]
    [Timeout(20_000)]
    public async Task AutoAcceptAllowsImmediateDownload()
    {
        var root = TestDirectory.Create();
        var port = GetFreePort();
        var webPort = GetFreePort();
        await using var node = CreateNode(root, port, webPort);
        try
        {
            await node.StartAsync();
            await node.StartWebShareAsync([new SendTextItem("shared-body", "note.txt")], new WebShareOptions { AutoAccept = true });
            using var client = CreateClient();
            client.DefaultRequestHeaders.UserAgent.ParseAdd("Firefox/128.0 (Windows)");
            using var prepared = await client.PostAsync($"http://127.0.0.1:{webPort}/api/localsend/v2/prepare-download", content: null);
            prepared.EnsureSuccessStatusCode();
            using var document = JsonDocument.Parse(await prepared.Content.ReadAsStringAsync());
            var sessionId = document.RootElement.GetProperty("sessionId").GetString();
            var fileId = document.RootElement.GetProperty("files")[0].GetProperty("id").GetString();
            Assert.IsFalse(string.IsNullOrWhiteSpace(sessionId));
            Assert.IsFalse(string.IsNullOrWhiteSpace(fileId));

            var state = node.GetWebShare();
            Assert.IsTrue(state.Active);
            var request = Assert.ContainsSingle(state.Requests);
            Assert.IsFalse(request.Pending);
            Assert.Contains("Firefox", request.DeviceInfo, StringComparison.Ordinal);

            var download = await client.GetStringAsync($"http://127.0.0.1:{webPort}/api/localsend/v2/download?sessionId={sessionId}&fileId={fileId}");
            Assert.AreEqual("shared-body", download);
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    [TestMethod]
    [Timeout(20_000)]
    public async Task HostCanAcceptAPendingBrowser()
    {
        var root = TestDirectory.Create();
        var port = GetFreePort();
        var webPort = GetFreePort();
        await using var node = CreateNode(root, port, webPort);
        try
        {
            await node.StartAsync();
            await node.StartWebShareAsync([new SendTextItem("later", "later.txt")]);
            using var client = CreateClient();
            var prepareTask = client.PostAsync($"http://127.0.0.1:{webPort}/api/localsend/v2/prepare-download", content: null);
            WebShareRequest? request = null;
            var deadline = DateTime.UtcNow.AddSeconds(5);
            do
            {
                request = node.GetWebShare().Requests.FirstOrDefault();
                if (request is not null)
                    break;
                await Task.Delay(50);
            }
            while (DateTime.UtcNow < deadline);
            Assert.IsNotNull(request);
            Assert.IsTrue(request.Pending);
            Assert.IsTrue(node.AcceptWebShareRequest(request.SessionId));
            using var prepared = await prepareTask;
            prepared.EnsureSuccessStatusCode();
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    [TestMethod]
    [Timeout(20_000)]
    public async Task PinIsRequiredWhenConfigured()
    {
        var root = TestDirectory.Create();
        var port = GetFreePort();
        var webPort = GetFreePort();
        await using var node = CreateNode(root, port, webPort);
        try
        {
            await node.StartAsync();
            await node.StartWebShareAsync(
                [new SendTextItem("secret", "secret.txt")],
                new WebShareOptions { AutoAccept = true, Pin = "BtNqca" });
            using var client = CreateClient();
            using var denied = await client.PostAsync($"http://127.0.0.1:{webPort}/api/localsend/v2/prepare-download", content: null);
            Assert.AreEqual(HttpStatusCode.Unauthorized, denied.StatusCode);
            using var allowed = await client.PostAsync($"http://127.0.0.1:{webPort}/api/localsend/v2/prepare-download?pin=BtNqca", content: null);
            allowed.EnsureSuccessStatusCode();
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    [TestMethod]
    [Timeout(20_000)]
    public async Task BrowserUploadUsesTheNormalIncomingTransferFlow()
    {
        var root = TestDirectory.Create();
        var port = GetFreePort();
        var webPort = GetFreePort();
        await using var node = CreateNode(root, port, webPort);
        try
        {
            await node.StartAsync();
            await node.StartWebReceiveAsync();
            using var client = CreateClient();

            var page = await client.GetStringAsync($"http://127.0.0.1:{webPort}/");
            Assert.Contains("prepare-web-upload", page, StringComparison.Ordinal);

            await using var incoming = node.WatchIncomingTransfersAsync().GetAsyncEnumerator();
            var incomingMove = incoming.MoveNextAsync().AsTask();
            var prepareTask = client.PostAsJsonAsync(
                $"http://127.0.0.1:{webPort}/api/localsend/v2/prepare-web-upload",
                new
                {
                    files = new[]
                    {
                        new { id = "browser-file", fileName = "from-browser.txt", size = 12, fileType = "text/plain" }
                    }
                });

            Assert.IsTrue(await incomingMove);
            var request = incoming.Current;
            Assert.AreEqual(LocalSendDeviceType.Web, request.Sender.DeviceType);
            var offered = Assert.ContainsSingle(request.Items);
            Assert.AreEqual("from-browser.txt", offered.FileName);
            Assert.AreEqual(12L, offered.Size);
            var acceptTask = node.AcceptAsync(request.RequestId);
            Assert.IsEmpty(node.GetPendingIncomingTransfers());

            using var preparedResponse = await prepareTask;
            preparedResponse.EnsureSuccessStatusCode();
            using var prepared = JsonDocument.Parse(await preparedResponse.Content.ReadAsStringAsync());
            var sessionId = prepared.RootElement.GetProperty("sessionId").GetString();
            var token = prepared.RootElement.GetProperty("files").GetProperty("browser-file").GetString();
            using var content = new ByteArrayContent("browser-body"u8.ToArray());
            // 上传必须打 Web 端口（浏览器同源相对上传的真实路径），
            // 不得再借道主端口绕过 53319 无 /upload 路由的回归。
            using var upload = await client.PostAsync(
                $"http://127.0.0.1:{webPort}/api/localsend/v2/upload?sessionId={sessionId}&fileId=browser-file&token={token}",
                content);
            upload.EnsureSuccessStatusCode();

            var result = await acceptTask;
            _ = result.RequireCompleted();
            Assert.AreEqual("browser-body", await File.ReadAllTextAsync(Path.Combine(root, "downloads", "from-browser.txt")));
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    [TestMethod]
    [Timeout(20_000)]
    public async Task AutoAcceptedWebUploadReportsCompletionThroughTheNodeEvent()
    {
        var root = TestDirectory.Create();
        var port = GetFreePort();
        var webPort = GetFreePort();
        await using var node = CreateNode(root, port, webPort);
        try
        {
            await node.StartAsync();
            await node.StartWebReceiveAsync(new WebShareOptions { AutoAccept = true });
            using var client = CreateClient();

            // auto-accept 直收不经请求流（无裁决卡片）：完成态只从事件面出。
            var completions = new List<(IncomingTransferRequest Request, ReceiveOutcome Outcome)>();
            node.AutoAcceptedTransferCompleted += (request, outcome) => completions.Add((request, outcome));

            using var preparedResponse = await client.PostAsJsonAsync(
                $"http://127.0.0.1:{webPort}/api/localsend/v2/prepare-web-upload",
                new
                {
                    files = new[]
                    {
                        new { id = "auto-file", fileName = "auto-accepted.txt", size = 18, fileType = "text/plain" }
                    }
                });
            preparedResponse.EnsureSuccessStatusCode();
            using var prepared = JsonDocument.Parse(await preparedResponse.Content.ReadAsStringAsync());
            var sessionId = prepared.RootElement.GetProperty("sessionId").GetString();
            var token = prepared.RootElement.GetProperty("files").GetProperty("auto-file").GetString();

            using var content = new ByteArrayContent("auto-accepted-body"u8.ToArray());
            using var upload = await client.PostAsync(
                $"http://127.0.0.1:{webPort}/api/localsend/v2/upload?sessionId={sessionId}&fileId=auto-file&token={token}",
                content);
            upload.EnsureSuccessStatusCode();

            var deadline = DateTime.UtcNow.AddSeconds(5);
            while (completions.Count == 0 && DateTime.UtcNow < deadline)
                await Task.Delay(20);
            var (request, outcome) = Assert.ContainsSingle(completions);
            Assert.AreEqual(LocalSendDeviceType.Web, request.Sender.DeviceType);
            var completed = outcome.RequireCompleted();
            Assert.AreEqual(1, completed.Items.Count);
            Assert.AreEqual("auto-accepted-body", await File.ReadAllTextAsync(Path.Combine(root, "downloads", "auto-accepted.txt")));
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    [TestMethod]
    [Timeout(20_000)]
    public async Task AutoAcceptedClipboardTextUploadDeliversPayloadWithoutSavingToDisk()
    {
        var root = TestDirectory.Create();
        var port = GetFreePort();
        var webPort = GetFreePort();
        await using var node = CreateNode(root, port, webPort);
        try
        {
            await node.StartAsync();
            await node.StartWebReceiveAsync(new WebShareOptions { AutoAccept = true });
            using var client = CreateClient();
            var deliveries = new List<ClipboardDelivery>();
            node.AutoAcceptedClipboardDelivered += (_, delivery) => deliveries.Add(delivery);
            var completions = new List<ReceiveOutcome>();
            node.AutoAcceptedTransferCompleted += (_, outcome) => completions.Add(outcome);

            await UploadAsync(client, webPort, "clipboard.txt", "text/plain", "hello web!!"u8.ToArray());

            await UntilAsync(() => deliveries.Count == 1 && completions.Count == 1);
            Assert.IsFalse(deliveries[0].IsImage, "clipboard.txt 是文本负载。");
            CollectionAssert.AreEqual("hello web!!"u8.ToArray(), deliveries[0].Payload);
            var completed = completions[0].RequireCompleted();
            Assert.AreEqual(1, completed.Items.Count);
            Assert.IsNull(completed.Items[0].SavedPath, "剪贴板形态不落盘。");
            Assert.AreEqual(0, Directory.GetFiles(Path.Combine(root, "downloads"), "*", SearchOption.AllDirectories).Length, "下载目录不得出现剪贴板负载文件。");
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    [TestMethod]
    [Timeout(20_000)]
    public async Task AutoAcceptedPreviewClipboardTextShortCircuitRaisesCompletionWithoutPayload()
    {
        var root = TestDirectory.Create();
        var port = GetFreePort();
        var webPort = GetFreePort();
        await using var node = CreateNode(root, port, webPort);
        try
        {
            await node.StartAsync();
            await node.StartWebReceiveAsync(new WebShareOptions { AutoAccept = true });
            using var client = CreateClient();
            var deliveries = new List<ClipboardDelivery>();
            node.AutoAcceptedClipboardDelivered += (_, delivery) => deliveries.Add(delivery);
            var completions = new List<(IncomingTransferRequest Request, ReceiveOutcome Outcome)>();
            node.AutoAcceptedTransferCompleted += (request, outcome) => completions.Add((request, outcome));

            // 带 preview 的剪贴板三元组：prepare 剪贴板文本短路完成（204 无
            // 上传体），内容仅存 Preview——终态事件直发于短路处（剪贴板负载
            // 门位于文本短路之后恒不达，零负载事件）。
            using var preparedResponse = await client.PostAsJsonAsync(
                $"http://127.0.0.1:{webPort}/api/localsend/v2/prepare-web-upload",
                new
                {
                    files = new[]
                    {
                        new { id = "preview-file", fileName = "clipboard.txt", size = 16, fileType = "text/plain", preview = "preview snippet" }
                    }
                });
            Assert.AreEqual(HttpStatusCode.NoContent, preparedResponse.StatusCode, "prepare 剪贴板文本短路以 204 拦截完成。");

            await UntilAsync(() => completions.Count == 1);
            var (request, outcome) = Assert.ContainsSingle(completions);
            Assert.AreEqual(LocalSendDeviceType.Web, request.Sender.DeviceType);
            var completed = outcome.RequireCompleted();
            Assert.AreEqual(1, completed.Items.Count);
            Assert.IsNull(completed.Items[0].SavedPath, "短路终态无落盘副本。");
            Assert.AreEqual(0, deliveries.Count, "构造上恒无负载事件（无双写回前提）。");
            Assert.AreEqual(0, Directory.GetFiles(Path.Combine(root, "downloads"), "*", SearchOption.AllDirectories).Length, "下载目录不得出现短路形态文件。");
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    [TestMethod]
    [Timeout(20_000)]
    public async Task AutoAcceptedPreviewPlainTextUploadsAndLandsOnDisk()
    {
        // 普通文本带 preview 不短路（判据收敛剪贴板三元组单判）：prepare 返回
        // 200 会话，内容必经 upload 落盘——官方语义对齐＋与 Mac 双端统一，
        // 完成面走普通文件路径。
        var root = TestDirectory.Create();
        var port = GetFreePort();
        var webPort = GetFreePort();
        await using var node = CreateNode(root, port, webPort);
        try
        {
            await node.StartAsync();
            await node.StartWebReceiveAsync(new WebShareOptions { AutoAccept = true });
            using var client = CreateClient();
            var deliveries = new List<ClipboardDelivery>();
            node.AutoAcceptedClipboardDelivered += (_, delivery) => deliveries.Add(delivery);
            var completions = new List<ReceiveOutcome>();
            node.AutoAcceptedTransferCompleted += (_, outcome) => completions.Add(outcome);

            var payload = "regular text with preview"u8.ToArray();
            using var preparedResponse = await client.PostAsJsonAsync(
                $"http://127.0.0.1:{webPort}/api/localsend/v2/prepare-web-upload",
                new
                {
                    files = new[]
                    {
                        new { id = "preview-file", fileName = "notes.txt", size = payload.Length, fileType = "text/plain", preview = "regular text with preview" }
                    }
                });
            Assert.AreEqual(HttpStatusCode.OK, preparedResponse.StatusCode, "普通文本带 preview 不短路：prepare 返回 200 会话。");
            using var prepared = JsonDocument.Parse(await preparedResponse.Content.ReadAsStringAsync());
            var sessionId = prepared.RootElement.GetProperty("sessionId").GetString();
            var token = prepared.RootElement.GetProperty("files").GetProperty("preview-file").GetString();
            using var content = new ByteArrayContent(payload);
            using var upload = await client.PostAsync(
                $"http://127.0.0.1:{webPort}/api/localsend/v2/upload?sessionId={sessionId}&fileId=preview-file&token={token}",
                content);
            upload.EnsureSuccessStatusCode();

            await UntilAsync(() => completions.Count == 1);
            Assert.AreEqual(0, deliveries.Count, "普通文本零剪贴板负载事件。");
            var completed = completions[0].RequireCompleted();
            var item = Assert.ContainsSingle(completed.Items);
            Assert.AreEqual("notes.txt", Path.GetFileName(item.SavedPath!));
            Assert.AreEqual("regular text with preview", await File.ReadAllTextAsync(item.SavedPath!), "内容经上传体落盘（preview 仅为随行摘要）。");
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    [TestMethod]
    [Timeout(20_000)]
    public async Task AutoAcceptedClipboardImageUploadDeliversPayloadWithoutSavingToDisk()
    {
        var root = TestDirectory.Create();
        var port = GetFreePort();
        var webPort = GetFreePort();
        await using var node = CreateNode(root, port, webPort);
        try
        {
            await node.StartAsync();
            await node.StartWebReceiveAsync(new WebShareOptions { AutoAccept = true });
            using var client = CreateClient();
            var deliveries = new List<ClipboardDelivery>();
            node.AutoAcceptedClipboardDelivered += (_, delivery) => deliveries.Add(delivery);

            var payload = new byte[] { 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4 };
            await UploadAsync(client, webPort, "clipboard.png", "image/png", payload);

            await UntilAsync(() => deliveries.Count == 1);
            Assert.IsTrue(deliveries[0].IsImage, "clipboard.png 是图片负载。");
            CollectionAssert.AreEqual(payload, deliveries[0].Payload);
            Assert.AreEqual(0, Directory.GetFiles(Path.Combine(root, "downloads"), "*", SearchOption.AllDirectories).Length, "下载目录不得出现剪贴板负载文件。");
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    [TestMethod]
    [Timeout(20_000)]
    public async Task NonClipboardFilenamesStillSaveToDisk()
    {
        var root = TestDirectory.Create();
        var port = GetFreePort();
        var webPort = GetFreePort();
        await using var node = CreateNode(root, port, webPort);
        try
        {
            await node.StartAsync();
            await node.StartWebReceiveAsync(new WebShareOptions { AutoAccept = true });
            using var client = CreateClient();
            var deliveries = new List<ClipboardDelivery>();
            node.AutoAcceptedClipboardDelivered += (_, delivery) => deliveries.Add(delivery);
            var completions = new List<ReceiveOutcome>();
            node.AutoAcceptedTransferCompleted += (_, outcome) => completions.Add(outcome);

            await UploadAsync(client, webPort, "notes.txt", "text/plain", "regular notes"u8.ToArray());

            await UntilAsync(() => completions.Count == 1);
            Assert.AreEqual(0, deliveries.Count, "非判据文件名不走剪贴板短路。");
            var completed = completions[0].RequireCompleted();
            Assert.AreEqual("notes.txt", Path.GetFileName(completed.Items[0].SavedPath!));
            Assert.AreEqual("regular notes", await File.ReadAllTextAsync(Path.Combine(root, "downloads", "notes.txt")));
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    private static async Task UploadAsync(HttpClient client, int webPort, string fileName, string fileType, byte[] payload)
    {
        using var preparedResponse = await client.PostAsJsonAsync(
            $"http://127.0.0.1:{webPort}/api/localsend/v2/prepare-web-upload",
            new
            {
                files = new[]
                {
                    new { id = "clip-file", fileName, size = payload.Length, fileType }
                }
            });
        preparedResponse.EnsureSuccessStatusCode();
        using var prepared = JsonDocument.Parse(await preparedResponse.Content.ReadAsStringAsync());
        var sessionId = prepared.RootElement.GetProperty("sessionId").GetString();
        var token = prepared.RootElement.GetProperty("files").GetProperty("clip-file").GetString();
        using var content = new ByteArrayContent(payload);
        using var upload = await client.PostAsync(
            $"http://127.0.0.1:{webPort}/api/localsend/v2/upload?sessionId={sessionId}&fileId=clip-file&token={token}",
            content);
        upload.EnsureSuccessStatusCode();
    }

    [TestMethod]
    [Timeout(20_000)]
    public async Task StoppingWebShareCancelsInFlightAutoAcceptedSessions()
    {
        var root = TestDirectory.Create();
        var port = GetFreePort();
        var webPort = GetFreePort();
        await using var node = CreateNode(root, port, webPort);
        try
        {
            await node.StartAsync();
            await node.StartWebReceiveAsync(new WebShareOptions { AutoAccept = true });
            using var client = CreateClient();
            var completions = new List<(IncomingTransferRequest Request, ReceiveOutcome Outcome)>();
            node.AutoAcceptedTransferCompleted += (request, outcome) => completions.Add((request, outcome));

            using var preparedResponse = await client.PostAsJsonAsync(
                $"http://127.0.0.1:{webPort}/api/localsend/v2/prepare-web-upload",
                new
                {
                    files = new[]
                    {
                        new { id = "stop-file", fileName = "stopped.txt", size = 1024, fileType = "text/plain" }
                    }
                });
            preparedResponse.EnsureSuccessStatusCode();
            using var prepared = JsonDocument.Parse(await preparedResponse.Content.ReadAsStringAsync());
            var sessionId = prepared.RootElement.GetProperty("sessionId").GetString();
            var token = prepared.RootElement.GetProperty("files").GetProperty("stop-file").GetString();

            node.StopWebShare();

            var deadline = DateTime.UtcNow.AddSeconds(5);
            while (completions.Count == 0 && DateTime.UtcNow < deadline)
                await Task.Delay(20);
            var (_, outcome) = Assert.ContainsSingle(completions);
            Assert.IsTrue(outcome is ReceiveOutcome.Cancelled, $"Expected a cancelled outcome, got: {outcome}.");

            try
            {
                using var content = new ByteArrayContent(new byte[1024]);
                using var upload = await client.PostAsync(
                    $"http://127.0.0.1:{webPort}/api/localsend/v2/upload?sessionId={sessionId}&fileId=stop-file&token={token}",
                    content);
                Assert.AreNotEqual(HttpStatusCode.OK, upload.StatusCode, "分享停止后上传须被拒。");
            }
            catch (HttpRequestException)
            {
                // 明文监听随分享停止释放：连接被拒同属「停止后上传不可达」。
            }
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    [TestMethod]
    [Timeout(20_000)]
    public async Task OccupiedWebPortKeepsSharingUpWithListenErrorUntilPortIsFreed()
    {
        var root = TestDirectory.Create();
        var port = GetFreePort();
        var webPort = GetFreePort();
        await using var node = CreateNode(root, port, webPort);
        try
        {
            await node.StartAsync();
            var listener = new TcpListener(IPAddress.IPv6Any, webPort)
            {
                Server = { DualMode = true, ExclusiveAddressUse = true },
            };
            listener.Start();
            try
            {
                // 附属监听失败不得抛穿分享开启路径：状态机照常 active，错误如实进 ListenError。
                await node.StartWebReceiveAsync();
                var blocked = node.GetWebShare();
                Assert.IsTrue(blocked.Active);
                Assert.IsNotNull(blocked.ListenError);
            }
            finally { listener.Stop(); }

            // 端口释放后重开分享：监听恢复且错误清空。
            node.StopWebShare();
            await node.StartWebReceiveAsync();
            var recovered = node.GetWebShare();
            Assert.IsTrue(recovered.Active);
            Assert.IsNull(recovered.ListenError);
            using var client = CreateClient();
            var page = await client.GetStringAsync($"http://127.0.0.1:{webPort}/");
            Assert.Contains("prepare-web-upload", page, StringComparison.Ordinal);
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    private static LocalSendNode CreateNode(string root, int port, int webPort) => new(new LocalSendOptions
    {
        Alias = "AirLane",
        DataDirectory = Path.Combine(root, "data"),
        DownloadDirectory = Path.Combine(root, "downloads"),
        Port = port,
        WebSharePort = webPort,
        EnableHttps = false,
        IncomingDecisionTimeout = TimeSpan.FromSeconds(5),
        RequestTimeout = TimeSpan.FromSeconds(5)
    });

    private static HttpClient CreateClient() => new(new SocketsHttpHandler { ConnectTimeout = TimeSpan.FromSeconds(5) })
    {
        Timeout = TimeSpan.FromSeconds(10)
    };

    private static async Task UntilAsync(Func<bool> condition)
    {
        var deadline = DateTime.UtcNow.AddSeconds(5);
        while (!condition())
        {
            if (DateTime.UtcNow >= deadline)
                Assert.Fail("Timed out waiting for the web share upload flow.");
            await Task.Delay(20);
        }
    }

    private static int GetFreePort()
    {
        using var listener = new System.Net.Sockets.TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        var port = ((IPEndPoint)listener.LocalEndpoint).Port;
        listener.Stop();
        return port;
    }
}
