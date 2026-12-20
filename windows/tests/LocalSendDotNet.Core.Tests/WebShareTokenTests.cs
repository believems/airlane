using System.Net;
using System.Net.Sockets;

namespace LocalSendDotNet.Core.Tests;

/// <summary>
/// /t/{token} 路径令牌门矩阵：命中（口令装回页面）/错 token 计入 3 试锁定
/// （与表单错口令同计数器合一）/锁定窗口 60 秒（PinLockoutDuration 默认）/
/// 分享未开启 404/空 token 404/大小写敏感（Ordinal 口令比对）/口令关闭后
/// 旧 token 视同根路径。
/// </summary>
[TestClass]
public sealed class WebShareTokenTests
{
    private const string Pin = "BtNqca";

    [TestMethod, Timeout(20_000)]
    public async Task ValidTokenServesThePageWithTheEmbeddedPin()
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
                new WebShareOptions { AutoAccept = true, Pin = Pin });
            using var client = CreateClient();

            using var page = await client.GetAsync($"http://127.0.0.1:{webPort}/t/{Pin}");
            Assert.AreEqual(HttpStatusCode.OK, page.StatusCode);
            var html = await page.Content.ReadAsStringAsync();
            Assert.Contains("prepare-download", html, StringComparison.Ordinal);
            Assert.Contains(Pin, html, StringComparison.Ordinal, "命中 token 的页面内嵌口令（JS 装回 API 请求，免表单）。");
            // 内嵌形态钉守：JS 字面量必须是合法字符串（引号＋转义，Utf8JsonWriter
            // 口径）——裸值会让 JS 引用未定义变量、错误转义会破坏装回。
            Assert.Contains($"const pinKnown = \"{Pin}\";", html, StringComparison.Ordinal);

            // 表单形态不出现（免输路径直达文件清单）。
            var session = await PrepareAsync(client, webPort, Pin);
            Assert.AreEqual(HttpStatusCode.OK, session.StatusCode);
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    [TestMethod, Timeout(20_000)]
    public async Task WrongTokensCountIntoTheSharedLockout()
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
                new WebShareOptions { AutoAccept = true, Pin = Pin });
            using var client = CreateClient();

            // 前两次错 token：表单形态页（未内嵌口令）。
            for (var attempt = 0; attempt < 2; attempt++)
            {
                using var wrong = await client.GetAsync($"http://127.0.0.1:{webPort}/t/wrong{attempt}");
                Assert.AreEqual(HttpStatusCode.OK, wrong.StatusCode);
                var html = await wrong.Content.ReadAsStringAsync();
                Assert.IsFalse(html.Contains(Pin, StringComparison.Ordinal), "错 token 页面不内嵌口令。");
                Assert.Contains("pinForm", html, StringComparison.Ordinal, "错 token 以表单形态出页供当场改输。");
            }

            // 第三次错 token（任意形态）触发锁定：正确 token 也被 429 拒。
            using var third = await client.GetAsync($"http://127.0.0.1:{webPort}/t/wrong2");
            Assert.AreEqual(HttpStatusCode.OK, third.StatusCode);
            using var locked = await client.GetAsync($"http://127.0.0.1:{webPort}/t/{Pin}");
            Assert.AreEqual(HttpStatusCode.TooManyRequests, locked.StatusCode, "3 试锁定窗口内（默认 60 秒）正确 token 同被拒。");
            using var lockedSession = await PrepareAsync(client, webPort, Pin);
            Assert.AreEqual(HttpStatusCode.TooManyRequests, lockedSession.StatusCode, "锁定窗口对 API 形态同生效。");
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    [TestMethod, Timeout(20_000)]
    public async Task FormFailuresAndTokenFailuresShareOneCounter()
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
                new WebShareOptions { AutoAccept = true, Pin = Pin });
            using var client = CreateClient();

            // 表单错口令两次（API 401）＋错 token 一次＝3 试。
            using var first = await PrepareAsync(client, webPort, "form-bad-1");
            Assert.AreEqual(HttpStatusCode.Unauthorized, first.StatusCode);
            using var second = await PrepareAsync(client, webPort, "form-bad-2");
            Assert.AreEqual(HttpStatusCode.Unauthorized, second.StatusCode);
            using var token = await client.GetAsync($"http://127.0.0.1:{webPort}/t/token-bad");
            Assert.AreEqual(HttpStatusCode.OK, token.StatusCode);

            // 计数合一：第三次失败已锁定，正确口令的表单提交也 429。
            using var locked = await PrepareAsync(client, webPort, Pin);
            Assert.AreEqual(HttpStatusCode.TooManyRequests, locked.StatusCode, "表单与 /t/ 并存锁定计数合一。");
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    [TestMethod, Timeout(20_000)]
    public async Task ValidTokenResetsTheFailureCounter()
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
                new WebShareOptions { AutoAccept = true, Pin = Pin });
            using var client = CreateClient();

            using var first = await PrepareAsync(client, webPort, "bad");
            Assert.AreEqual(HttpStatusCode.Unauthorized, first.StatusCode);
            using var second = await PrepareAsync(client, webPort, "bad");
            Assert.AreEqual(HttpStatusCode.Unauthorized, second.StatusCode);
            using var hit = await client.GetAsync($"http://127.0.0.1:{webPort}/t/{Pin}");
            Assert.AreEqual(HttpStatusCode.OK, hit.StatusCode);

            // 命中清空失败计数（API 口令命中同语义）：再两次失败不锁。
            using var third = await PrepareAsync(client, webPort, "bad");
            Assert.AreEqual(HttpStatusCode.Unauthorized, third.StatusCode);
            using var allowed = await PrepareAsync(client, webPort, Pin);
            Assert.AreEqual(HttpStatusCode.OK, allowed.StatusCode);
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    [TestMethod, Timeout(20_000)]
    public async Task TokenPathIsCaseSensitiveAnd404FormsHold()
    {
        var root = TestDirectory.Create();
        var port = GetFreePort();
        var webPort = GetFreePort();
        await using var node = CreateNode(root, port, webPort);
        try
        {
            // 分享未开启＝明文监听不存在（既有惰性形态，连接被拒），404 形态
            // 只覆盖「路由不匹配」与防御性未激活分支。
            await node.StartAsync();
            using var client = CreateClient();
            await node.StartWebShareAsync(
                [new SendTextItem("secret", "secret.txt")],
                new WebShareOptions { AutoAccept = true, Pin = Pin });

            // 空 token（/t/ 无段）：路由不匹配 404 形态。
            using var empty = await client.GetAsync($"http://127.0.0.1:{webPort}/t/");
            Assert.AreEqual(HttpStatusCode.NotFound, empty.StatusCode);

            // 大小写敏感（口令 Ordinal 比对）：错大小写 token 不命中（表单页、无内嵌）。
            using var wrongCase = await client.GetAsync($"http://127.0.0.1:{webPort}/t/{Pin.ToLowerInvariant()}");
            Assert.AreEqual(HttpStatusCode.OK, wrongCase.StatusCode);
            var html = await wrongCase.Content.ReadAsStringAsync();
            Assert.IsFalse(html.Contains(Pin, StringComparison.Ordinal));
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    [TestMethod, Timeout(20_000)]
    public async Task DisablingThePinTurnsOldTokensIntoPlainRootAccess()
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
                new WebShareOptions { AutoAccept = true, Pin = Pin });
            using var client = CreateClient();

            // 显式关闭口令：任意旧 token 视同根路径（无门），不再 429/401。
            node.SetWebSharePin(null);
            using var legacy = await client.GetAsync($"http://127.0.0.1:{webPort}/t/{Pin}");
            Assert.AreEqual(HttpStatusCode.OK, legacy.StatusCode);
            var html = await legacy.Content.ReadAsStringAsync();
            Assert.Contains("prepare-download", html, StringComparison.Ordinal);
            using var other = await client.GetAsync($"http://127.0.0.1:{webPort}/t/anything-else");
            Assert.AreEqual(HttpStatusCode.OK, other.StatusCode);
            using var session = await PrepareAsync(client, webPort, null);
            Assert.AreEqual(HttpStatusCode.OK, session.StatusCode);
        }
        finally { Directory.Delete(root, recursive: true); }
    }

    private static async Task<HttpResponseMessage> PrepareAsync(HttpClient client, int webPort, string? pin)
    {
        var query = pin is null ? string.Empty : $"?pin={Uri.EscapeDataString(pin)}";
        return await client.PostAsync($"http://127.0.0.1:{webPort}/api/localsend/v2/prepare-download{query}", content: null);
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

    private static int GetFreePort()
    {
        using var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        var port = ((IPEndPoint)listener.LocalEndpoint).Port;
        listener.Stop();
        return port;
    }
}
