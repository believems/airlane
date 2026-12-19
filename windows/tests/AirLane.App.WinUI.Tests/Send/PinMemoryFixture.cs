using System.Net;
using AirLane.Hooks.LocalSendNode;
using AirLane.Pages.Send;
using AirLane.Services.Devices;
using AirLane.Services.Settings;
using AirLane.TestSupport;
using LocalSendDotNet;
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Hosting;
using Microsoft.UI.Reactor.Localization;
using static Microsoft.UI.Reactor.Factories;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// PIN 记忆测试宿主：真 node（临时目录、随机口、纯 HTTP）对共享假对端
/// <see cref="PinHttpPeer"/>（按 pin 应答 401/204——401 映射 PinRequired、
/// 204 映射 NoContent 成功短路终态）挂 UseSendTransfer hook；overlay 状态经
/// 回调捕获供轮询（含「PIN 弹窗曾出现」捕获——群发批路径断言不逐台弹的
/// 判据源）。信任设备档与设置档均重定向临时目录：通知门控走默认开，不触碰
/// 真实用户数据。
/// </summary>
internal sealed class PinMemoryFixture : IAsyncDisposable
{
    private static readonly IntlAccessor English = new("en-US", global::AirLane.AppShell.Resources, new MessageCache());

    private readonly TemporaryDirectory _directory;
    private readonly PinHttpPeer _peer;
    private readonly LocalSendNode _node;
    private Func<LocalSendDevice, string?, string?, Task> _startSend = null!;
    private Func<IReadOnlyList<LocalSendDevice>, Task> _startBroadcast = null!;
    private OutgoingPinPrompt? _prompt;
    private long _sawPrompt;

    /// <summary>prepare-upload 的应答裁决（共享假对端口径）：401=被拒、204=成功短路。</summary>
    public Func<string?, int> RespondToPin
    {
        get => _peer.RespondToPin;
        set => _peer.RespondToPin = value;
    }

    /// <summary>PIN 弹窗是否出现过（overlay 呈现过 AwaitingPin）——群发不逐台弹的断言判据。</summary>
    public bool SawPrompt => Volatile.Read(ref _sawPrompt) != 0;

    private PinMemoryFixture(
        TemporaryDirectory directory,
        PinHttpPeer peer,
        LocalSendNode node)
    {
        _directory = directory;
        _peer = peer;
        _node = node;
    }

    public static async Task<PinMemoryFixture> CreateAsync(IReadOnlyList<SelectedSendItem> items)
    {
        var directory = new TemporaryDirectory();
        TrustedDeviceStore.FilePathOverride = Path.Combine(directory.Path, "trusted-devices.json");
        AppSettingsStore.FilePathOverride = Path.Combine(directory.Path, "settings.json");
        AppDiagnostics.LogDirectoryOverride = Path.Combine(directory.Path, "logs");
        // 发送历史（记录点=UseSendTransfer 终态统一处理）随会话重定向：不重
        // 定向会把测试条目漏进真实用户数据档。
        Services.History.OutgoingHistoryStore.FilePathOverride = Path.Combine(directory.Path, "outgoing-history.json");

        var peer = new PinHttpPeer();
        peer.Start();
        // node 意图口占位：释放点紧贴 StartAsync（消「先取号后使用」的跨语句窗口）。
        var nodePort = TcpPortLease.Take();
        var node = new LocalSendNode(new LocalSendOptions
        {
            Alias = "Pin memory sender",
            DataDirectory = directory.Path,
            DownloadDirectory = directory.Path,
            Port = nodePort.Port,
            EnableHttps = false,
        });
        var fixture = new PinMemoryFixture(directory, peer, node);
        nodePort.Release();

        using var startup = new CancellationTokenSource(TimeSpan.FromSeconds(30));
        await fixture._node.StartAsync(startup.Token);
        await fixture.MountHookAsync(items);
        return fixture;
    }

    public LocalSendDevice Device(string fingerprint) => new(
        "Pin peer", "2.2", null, LocalSendDeviceType.Desktop, fingerprint,
        SupportsDownload: false,
        (DeviceEndpoint[])[new DeviceEndpoint(IPAddress.Loopback, _peer.Port, LocalSendProtocol.Http)],
        DateTimeOffset.Now);

    public Task StartSendAsync(LocalSendDevice device) => _startSend(device, null, null);

    public Task StartBroadcastAsync(IReadOnlyList<LocalSendDevice> devices) => _startBroadcast(devices);

    public async Task<OutgoingPinPrompt> NextPromptAsync(OutgoingPinPrompt? previous = null)
    {
        var deadline = DateTime.UtcNow.AddSeconds(10);
        while (DateTime.UtcNow < deadline)
        {
            var prompt = Volatile.Read(ref _prompt);
            if (prompt is not null && !ReferenceEquals(prompt, previous))
                return prompt;
            await Task.Delay(25);
        }

        Assert.Fail("Timed out waiting for the PIN prompt.");
        return null!;
    }

    private async Task MountHookAsync(IReadOnlyList<SelectedSendItem> items)
    {
        var firstFrame = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        Host.OnRenderComplete = (_, _, _) => firstFrame.TrySetResult();
        TestApplication.TestWindow.Content = Host;
        Host.Mount(context =>
        {
            var controller = context.UseSendTransfer(
                _node,
                AppRuntimeState.Initial,
                items,
                _ => { },
                keepItemsForMultipleReceivers: false,
                verifyChecksums: false,
                state =>
                {
                    Volatile.Write(ref _prompt, state?.PinPrompt);
                    if (state?.PinPrompt is not null)
                        Volatile.Write(ref _sawPrompt, 1);
                },
                _ => { },
                _ => { },
                English);
            _startSend = controller.StartAsync;
            _startBroadcast = controller.StartBroadcastAsync;
            return LocaleProvider(
                "en-US",
                TextBlock("Pin memory host"),
                global::AirLane.AppShell.Resources,
                defaultLocale: "en-US");
        });
        // Mount 的首帧渲染异步提交：等到 hook 挂载完成再交还测试驱动。
        await firstFrame.Task.WaitAsync(TimeSpan.FromSeconds(10));
    }

    public ReactorHostControl Host { get; } = new();

    public async ValueTask DisposeAsync()
    {
        try { Host.Dispose(); }
        finally { TestApplication.TestWindow.Content = new Microsoft.UI.Xaml.Controls.Grid(); }
        await _node.DisposeAsync();
        _peer.Dispose();
        TrustedDeviceStore.FilePathOverride = null;
        AppSettingsStore.FilePathOverride = null;
        AppDiagnostics.LogDirectoryOverride = null;
        Services.History.OutgoingHistoryStore.FilePathOverride = null;
        await _directory.DisposeAsync();
    }
}
