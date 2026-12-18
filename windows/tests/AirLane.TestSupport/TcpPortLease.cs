using System.Net;
using System.Net.Sockets;

namespace AirLane.TestSupport;

/// <summary>
/// 测试空闲 TCP 端口占位：绑定回环 0 端口取得操作系统分配值，探针保持绑定
/// 直至 <see cref="Release"/>——端口号从「分配→使用」全程被本进程独占，其他
/// 进程无法在中间抢占（消「先取号后使用」的跨方法 TOCTOU 窗口：释放点由
/// 调用方紧贴真正监听器的启动语句，竞态窗口压缩到同线程相邻指令）。
/// </summary>
public sealed class TcpPortLease : IDisposable
{
    private readonly TcpListener _probe = new(IPAddress.Loopback, 0);
    private int? _port;

    public TcpPortLease()
    {
        _probe.Start();
        _port = ((IPEndPoint)_probe.LocalEndpoint).Port;
    }

    public static TcpPortLease Take() => new();

    /// <summary>占位端口（<see cref="Release"/> 前保持本进程绑定）。</summary>
    public int Port => _port ?? throw new ObjectDisposedException(nameof(TcpPortLease));

    /// <summary>释放占位（幂等）：调用方在启动真正监听器的紧邻语句调用。</summary>
    public void Release()
    {
        if (_port is null)
            return;
        _port = null;
        _probe.Stop();
    }

    public void Dispose() => Release();
}
