using System.Net;

namespace AirLane.Application;

public static class DeviceAddress
{
    // 与 Core 层 LocalSendOptions.DefaultPort 同值的第二口位表述：本库不依赖
    // Core（分层基座），无法直接引用常量；值一致性由 WinUI.Tests 断言
    // （DeviceAddressDefaultPortMatchesCoreDefault）守护。AirLaneSettings/
    // AirLaneAppState 对它的取值为休眠面（无活跃消费方），激活时自动跟随本值。
    public const int DefaultPort = 53318;

    public static bool TryParse(string? value, out IPAddress address, out int port)
    {
        address = IPAddress.None;
        port = DefaultPort;
        if (string.IsNullOrWhiteSpace(value))
            return false;

        var input = value.Trim();
        if (IPAddress.TryParse(input, out address!))
            return true;

        if (Uri.TryCreate($"tcp://{input}", UriKind.Absolute, out var uri)
            && IPAddress.TryParse(uri.Host, out address!)
            && uri.Port is >= 1 and <= ushort.MaxValue)
        {
            port = uri.Port;
            return true;
        }

        address = IPAddress.None;
        port = DefaultPort;
        return false;
    }

    public static string Format(IPAddress address, int port)
    {
        ArgumentNullException.ThrowIfNull(address);
        var host = address.AddressFamily == System.Net.Sockets.AddressFamily.InterNetworkV6
            ? $"[{address}]"
            : address.ToString();
        return port == DefaultPort ? host : $"{host}:{port}";
    }
}
