using System.Globalization;
using AirLane.Cli;
using AirLane.Services.Devices;
using AirLane.TestSupport;
using LocalSendDotNet;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// CLI send 的设备级 PIN 记忆回退（I2）：--pin 缺席或空串时补 GetPin(fp) 直
/// 通（带记忆链对端验证成功，空串不得作为空 pin 参数上送）；无记忆被 401
/// 拒 ⇒ 直接报错（CLI 定案文案、exit 5）；带记忆值被 401 拒 ⇒
/// 同规作废（GetPin 转空＋作废报错文案，--pin 显式值被拒不作废）
/// ——脚本入口禁交互弹窗（CliCommands 无任何 PIN 弹窗路径，静态结构保证）。
/// 真 node 对共享假对端（register 应答＋prepare 按 pin 应答 401/204）驱动；
/// 信任设备档重定向临时目录，不触碰真实用户数据。
/// </summary>
[TestClass]
[DoNotParallelize]
public sealed class CliSendPinFallbackTests
{
    [TestMethod]
    public async Task CliSendFallsBackToTheRememberedDevicePin()
    {
        await using var fixture = await CliPinFixture.CreateAsync();
        TrustedDeviceStore.SetPin(fixture.Fingerprint, "2468");
        fixture.Runtime.DevicePin = TrustedDeviceStore.GetPin;
        fixture.Peer.RespondToPin = pin => pin == "2468" ? 204 : 401;

        using var culture = CliText.UseCulture(CultureInfo.GetCultureInfo("en-US"));
        var response = await fixture.SendAsync(pin: null);

        Assert.AreEqual(0, response.ExitCode, "--pin 缺席时凭保存的设备级 PIN 直通，对端验证成功。");
        StringAssert.Contains(response.Message, "Completed");
        Assert.AreEqual("2468", fixture.Peer.LastPin, "记忆值作为 pin 查询参数到达对端（带记忆直通）。");
    }

    [TestMethod]
    public async Task CliSendWithAnEmptyPinArgumentFallsBackToTheRememberedDevicePin()
    {
        await using var fixture = await CliPinFixture.CreateAsync();
        TrustedDeviceStore.SetPin(fixture.Fingerprint, "2468");
        fixture.Runtime.DevicePin = TrustedDeviceStore.GetPin;
        fixture.Peer.RespondToPin = pin => pin == "2468" ? 204 : 401;

        using var culture = CliText.UseCulture(CultureInfo.GetCultureInfo("en-US"));
        var response = await fixture.SendAsync(pin: "");

        Assert.AreEqual(0, response.ExitCode, "--pin 空串同缺席：回退记忆 PIN 直通，对端验证成功。");
        StringAssert.Contains(response.Message, "Completed");
        Assert.AreEqual("2468", fixture.Peer.LastPin, "空串不作为空 pin 查询参数上送对端，记忆值直通。");
    }

    [TestMethod]
    public async Task CliSendWithoutMemoryReportsThePinRequirementAsAnError()
    {
        await using var fixture = await CliPinFixture.CreateAsync();
        fixture.Peer.RespondToPin = static _ => 401;

        using var culture = CliText.UseCulture(CultureInfo.GetCultureInfo("en-US"));
        var response = await fixture.SendAsync(pin: null);

        Assert.AreEqual(5, response.ExitCode, "无记忆 401 ⇒ 直接报错（exit 5），不转交互输入。");
        Assert.AreEqual("Target requires a PIN; supply it with --pin", response.Message,
            "报错文案为 CLI 定案文案，不含任何 PIN 值。");
    }

    /// <summary>CLI 带记忆被拒同规作废（I1，与 GUI 链一致）：GetPin 转空＋作废报错新文案。</summary>
    [TestMethod]
    public async Task CliSendWithTheRememberedPinRejectedInvalidatesMemoryAndReportsTheDiscard()
    {
        await using var fixture = await CliPinFixture.CreateAsync();
        TrustedDeviceStore.SetPin(fixture.Fingerprint, "2468");
        fixture.Runtime.DevicePin = TrustedDeviceStore.GetPin;
        fixture.Runtime.InvalidateDevicePin = static fp => TrustedDeviceStore.SetPin(fp, null);
        fixture.Peer.RespondToPin = static _ => 401;

        using var culture = CliText.UseCulture(CultureInfo.GetCultureInfo("en-US"));
        var response = await fixture.SendAsync(pin: null);

        Assert.AreEqual(5, response.ExitCode, "带记忆值被 401 ⇒ 报错（exit 5），不转交互输入。");
        Assert.IsNull(TrustedDeviceStore.GetPin(fixture.Fingerprint),
            "记忆值被拒 ⇒ 经写面作废（GetPin 转空，错值不再被后续 CLI 发送携带）。");
        Assert.AreEqual("The remembered PIN was rejected and discarded; supply a new one with --pin", response.Message,
            "报错文案为 CLI 作废定案文案（记忆 PIN 被拒已作废，引导 --pin 重输），不含任何 PIN 值。");
    }

    /// <summary>--pin 显式值被拒不作废记忆（未参与本次发送；作废只发生在记忆链被拒）。</summary>
    [TestMethod]
    public async Task CliSendWithAnExplicitWrongPinKeepsTheRememberedPinAndReportsThePlainError()
    {
        await using var fixture = await CliPinFixture.CreateAsync();
        TrustedDeviceStore.SetPin(fixture.Fingerprint, "2468");
        fixture.Runtime.DevicePin = TrustedDeviceStore.GetPin;
        fixture.Runtime.InvalidateDevicePin = static fp => TrustedDeviceStore.SetPin(fp, null);
        fixture.Peer.RespondToPin = pin => pin == "2468" ? 204 : 401;

        using var culture = CliText.UseCulture(CultureInfo.GetCultureInfo("en-US"));
        var response = await fixture.SendAsync(pin: "9999");

        Assert.AreEqual(5, response.ExitCode, "--pin 显式错误值被拒 ⇒ 报错（exit 5）。");
        Assert.AreEqual("2468", TrustedDeviceStore.GetPin(fixture.Fingerprint),
            "显式值被拒不作废记忆（记忆未被携带，无作废前提）。");
        Assert.AreEqual("The PIN is incorrect", response.Message,
            "无记忆参与的错值报错为普通 PIN 错误文案（不作废引导文案）。");
    }

    /// <summary>App 宿主的写面实现直通 store（与读面对称的静态写面；GUI 链同规）。</summary>
    [TestMethod]
    public async Task AppCliRuntimeInvalidatesThroughTheDeviceStore()
    {
        await using var fixture = await CliPinFixture.CreateAsync();
        var runtime = new AppCliRuntime(static () => throw new CliException("bindings are not required by the PIN write facet."));
        TrustedDeviceStore.SetPin(fixture.Fingerprint, "2468");

        await runtime.InvalidateDevicePinAsync(fixture.Fingerprint, CancellationToken.None);

        Assert.IsNull(TrustedDeviceStore.GetPin(fixture.Fingerprint),
            "InvalidateDevicePinAsync 经 SetPin(fp, null) 作废（GUI 链同规写面）。");
    }

    /// <summary>
    /// CLI 测试宿主：真 node（临时目录、随机口、纯 HTTP）对共享假对端
    /// <see cref="PinHttpPeer"/> 注册目标设备；runtime 为 ICliRuntime 桩
    /// （设备级 PIN 读/写作废闭包注入，其余通道最小应答）。
    /// </summary>
    private sealed class CliPinFixture : IAsyncDisposable
    {
        private readonly TemporaryDirectory _directory;
        private readonly LocalSendNode _node;

        private CliPinFixture(TemporaryDirectory directory, LocalSendNode node, PinHttpPeer peer, FakeCliRuntime runtime, string fingerprint)
        {
            _directory = directory;
            _node = node;
            Peer = peer;
            Runtime = runtime;
            Fingerprint = fingerprint;
        }

        public PinHttpPeer Peer { get; }

        public FakeCliRuntime Runtime { get; }

        public string Fingerprint { get; }

        public static async Task<CliPinFixture> CreateAsync()
        {
            var directory = new TemporaryDirectory();
            TrustedDeviceStore.FilePathOverride = Path.Combine(directory.Path, "trusted-devices.json");
            AppDiagnostics.LogDirectoryOverride = Path.Combine(directory.Path, "logs");

            var peer = new PinHttpPeer();
            peer.Start();
            // node 意图口占位：释放点紧贴 StartAsync（消「先取号后使用」的跨语句窗口）。
            var nodePort = TcpPortLease.Take();
            var node = new LocalSendNode(new LocalSendOptions
            {
                Alias = "CLI pin sender",
                DataDirectory = Path.Combine(directory.Path, "node"),
                DownloadDirectory = Path.Combine(directory.Path, "downloads"),
                Port = nodePort.Port,
                EnableHttps = false,
            });
            nodePort.Release();
            using var startup = new CancellationTokenSource(TimeSpan.FromSeconds(30));
            await node.StartAsync(startup.Token);
            var fingerprint = $"TEST-{Guid.NewGuid():N}";
            await node.AddKnownDeviceAsync(
                new DeviceEndpoint(peer.Address, peer.Port, LocalSendProtocol.Http),
                fingerprint, CancellationToken.None);
            return new CliPinFixture(directory, node, peer, new FakeCliRuntime(node), fingerprint);
        }

        public Task<CliResponse> SendAsync(string? pin) =>
            new CliCommands(Runtime).SendAsync(
                new CliRequest([], Environment.CurrentDirectory, null),
                paths: [],
                text: "cli pin payload",
                Fingerprint,
                pin,
                noChecksum: true,
                emit: static _ => { },
                CancellationToken.None);

        public async ValueTask DisposeAsync()
        {
            await _node.DisposeAsync();
            Peer.Dispose();
            TrustedDeviceStore.FilePathOverride = null;
            AppDiagnostics.LogDirectoryOverride = null;
            _directory.Dispose();
        }
    }

    /// <summary>ICliRuntime 桩：设备级 PIN 读/写作废两闭包注入，其余通道最小应答。</summary>
    private sealed class FakeCliRuntime(LocalSendNode node) : ICliRuntime
    {
        public Func<string, string?>? DevicePin { get; set; }

        public Action<string>? InvalidateDevicePin { get; set; }

        public bool Integrated => true;

        public Task<CliState> ReadAsync(CancellationToken token) => Task.FromResult(new CliState(
            node, IsServerDesired: true, node.State, node.Identity, null, null, [],
            new CliPreferences(Path.GetTempPath(), VerifyChecksumsOnSend: false,
                VerifyChecksumsOnReceive: false, SaveReceiveHistory: false, "en-US")));

        public Task<CliResponse> ServerAsync(CliServerAction action, CancellationToken token) =>
            Task.FromResult(CliProtocol.Success("server"));

        public Task<CliSetting[]> ReadSettingsAsync(bool showSecrets, CancellationToken token) =>
            Task.FromResult(Array.Empty<CliSetting>());

        public Task<CliResponse> SaveSettingAsync(string key, string value, string workingDirectory, bool restart, CancellationToken token) =>
            Task.FromResult(CliProtocol.Success("saved"));

        public Task<CliFavorite[]> FavoritesAsync(CancellationToken token) =>
            Task.FromResult(Array.Empty<CliFavorite>());

        public Task SaveFavoriteAsync(LocalSendDevice device, CancellationToken token) => Task.CompletedTask;

        public Task RemoveFavoriteAsync(string fingerprint, CancellationToken token) => Task.CompletedTask;

        public Task<CliHistory[]> HistoryAsync(CancellationToken token) =>
            Task.FromResult(Array.Empty<CliHistory>());

        public Task RemoveHistoryAsync(Guid? id, CancellationToken token) => Task.CompletedTask;

        public Task RecordReceiveAsync(IncomingTransferRequest request, ReceiveOutcome.Completed result, CancellationToken token) => Task.CompletedTask;

        public Task<string?> DevicePinAsync(string fingerprint, CancellationToken token) =>
            Task.FromResult(DevicePin?.Invoke(fingerprint));

        public Task InvalidateDevicePinAsync(string fingerprint, CancellationToken token)
        {
            InvalidateDevicePin?.Invoke(fingerprint);
            return Task.CompletedTask;
        }

        public Task DismissIncomingAsync(Guid id, CancellationToken token) => Task.CompletedTask;

        public IDisposable BeginReceiveWatch() => new CliScope(static () => { });

        public Task OpenAppAsync(string? favorite, Guid? history, CancellationToken token) => Task.CompletedTask;

        public Task QuitAsync(CancellationToken token) => Task.CompletedTask;
    }
}
