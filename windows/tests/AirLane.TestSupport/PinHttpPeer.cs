using System.Net;
using System.Text;

namespace AirLane.TestSupport;

/// <summary>
/// PIN 场景假对端（对端 PIN 记忆链测试共用）：HttpListener 应答
/// prepare-upload 按 <see cref="RespondToPin"/>（401=被拒——请求带 pin 即
/// InvalidPin；204=Completed 短路）并记录最近到达的 pin 查询参数；register
/// 应答固定身份（截图链/CLI 的目标注册）；其他端点 204。监听端口经
/// <see cref="TcpPortLease"/> 占位后绑定（释放点紧贴启动语句）。
/// </summary>
public sealed class PinHttpPeer : IDisposable
{
    private readonly HttpListener _listener = new();
    private readonly TcpPortLease _lease = TcpPortLease.Take();
    private readonly int _port;

    public PinHttpPeer()
    {
        _port = _lease.Port;
        _listener.Prefixes.Add($"http://127.0.0.1:{_port}/");
    }

    /// <summary>prepare-upload 的应答裁决：入参＝到达的 pin 查询参数（null＝未携带）。</summary>
    public Func<string?, int> RespondToPin { get; set; } = static _ => 401;

    /// <summary>
    /// 最近一次 prepare-upload 到达的 pin 查询参数（直通判据）。监听循环
    /// （线程池）写、测试断言线程读——字段 volatile 保跨线程可见（属性
    /// backing field 无此保证）。
    /// </summary>
    private volatile string? _lastPin;
    public string? LastPin => _lastPin;

    /// <summary>假对端监听端口（回环；构造期定值，不随占位释放失效）。</summary>
    public int Port => _port;

    /// <summary>假对端回环地址（LocalSendDevice 端点构造用）。</summary>
    public IPAddress Address => IPAddress.Loopback;

    public void Start()
    {
        // 端口占位在监听器启动的紧邻语句释放：窗口压缩到同线程相邻指令。
        _lease.Release();
        _listener.Start();
        _ = RespondLoopAsync();
    }

    public void Dispose()
    {
        try { _listener.Stop(); } catch { }
        ((IDisposable)_listener).Dispose();
        _lease.Dispose();
    }

    private async Task RespondLoopAsync()
    {
        try
        {
            while (_listener.IsListening)
            {
                var received = await _listener.GetContextAsync();
                try
                {
                    var path = received.Request.Url!.AbsolutePath;
                    if (path.EndsWith("/prepare-upload", StringComparison.Ordinal))
                    {
                        _lastPin = QueryPin(received.Request);
                        received.Response.StatusCode = RespondToPin(_lastPin);
                        received.Response.Close();
                    }
                    else if (path.EndsWith("/register", StringComparison.Ordinal))
                    {
                        var buffer = Encoding.UTF8.GetBytes(
                            """{"alias":"Pin peer","version":"2.2","deviceType":"desktop","download":false}""");
                        received.Response.ContentType = "application/json";
                        received.Response.ContentLength64 = buffer.Length;
                        await received.Response.OutputStream.WriteAsync(buffer);
                        received.Response.Close();
                    }
                    else
                    {
                        received.Response.StatusCode = 204;
                        received.Response.Close();
                    }
                }
                catch
                {
                    // 单请求应答失败不终止对端循环。
                }
            }
        }
        catch
        {
            // Stop 后 GetContextAsync 抛出：对端循环退场。
        }
    }

    private static string? QueryPin(HttpListenerRequest request)
    {
        foreach (var pair in (request.Url?.Query ?? string.Empty).TrimStart('?').Split('&'))
        {
            var parts = pair.Split('=', 2);
            if (parts.Length == 2 && parts[0] == "pin")
                return Uri.UnescapeDataString(parts[1]);
        }

        return null;
    }
}
