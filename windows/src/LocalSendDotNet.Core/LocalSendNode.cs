using System.Collections.Concurrent;
using System.Net;
using System.Runtime.CompilerServices;
using System.Security.Cryptography;
using LocalSendDotNet.Protocol;
using LocalSendDotNet.Protocol.V2;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;

namespace LocalSendDotNet;

/// <summary>A UI-independent LocalSend v2.2 peer.</summary>
public sealed class LocalSendNode : IAsyncDisposable
{
    private readonly LocalSendOptions _options;
    private readonly ILogger _logger;
    private readonly ILocalSendProtocolAdapter _protocol = new V2ProtocolAdapter();
    private readonly BroadcastHub<DeviceChange> _deviceChanges = new(128);
    private readonly BroadcastHub<IncomingTransferRequest> _incomingTransfers = new(64, dropOldest: false);
    private readonly BroadcastHub<LocalSendNodeStateChange> _stateChanges = new(32);
    private readonly ConcurrentDictionary<Guid, IncomingSession> _pending = new();
    private readonly ConcurrentDictionary<string, IncomingSession> _incomingSessions = new(StringComparer.Ordinal);
    private readonly ConcurrentDictionary<string, OutgoingSession> _outgoingSessions = new(StringComparer.Ordinal);
    private readonly ConcurrentDictionary<Guid, CancellationTokenSource> _activeOutgoing = new();
    private readonly SemaphoreSlim _lifecycle = new(1, 1);
    private readonly object _stateGate = new();
    private readonly SemaphoreSlim _transferSlots;
    private readonly SemaphoreSlim _uploadSlots;
    private readonly CancellationTokenSource _lifetime = new();
    private readonly DeviceStore _devices;
    private readonly AnnouncementRegisterCooldown _registerCooldown = new(TimeSpan.FromSeconds(60));
    private DeviceIdentity? _identity;
    private V2HttpClient? _client;
    private V2Server? _server;
    private WebShareService? _webShare;
    private readonly BroadcastHub<WebShareState> _webShareChanges = new(32);
    private V2MulticastDiscovery? _discovery;
    private WebShareServer? _webShareServer;
    // Web 分享监听与分享会话同生命周期（对齐 macOS 惰性形态）：开关开才绑端口，
    // 关即释放；启动失败如实进 ListenError，端口释放后重开可恢复。
    private readonly SemaphoreSlim _webShareServerGate = new(1, 1);
    private string? _webShareListenError;
    private Task? _maintenance;
    private LocalSendNodeState _state = LocalSendNodeState.Created;
    private string? _discoveryError;
    private bool _started;
    private bool _stopped;
    private bool _disposed;

    /// <summary>Creates a LocalSend node. Call <see cref="StartAsync"/> before using network operations.</summary>
    /// <param name="options">Node identity, storage, transport, timeout, and limit settings.</param>
    /// <param name="loggerFactory">An optional structured logger factory.</param>
    public LocalSendNode(LocalSendOptions options, ILoggerFactory? loggerFactory = null)
    {
        _options = options ?? throw new ArgumentNullException(nameof(options));
        _options.Validate();
        _logger = (loggerFactory ?? NullLoggerFactory.Instance).CreateLogger<LocalSendNode>();
        _devices = new DeviceStore(_deviceChanges);
        _transferSlots = new SemaphoreSlim(options.MaxConcurrentTransfers, options.MaxConcurrentTransfers);
        _uploadSlots = new SemaphoreSlim(options.MaxConcurrentFileUploads, options.MaxConcurrentFileUploads);
    }

    /// <summary>Gets the current lifecycle state.</summary>
    public LocalSendNodeState State { get { lock (_stateGate) return _state; } }

    /// <summary>Gets why multicast discovery is unavailable after a successful HTTP start, or <see langword="null"/> when it is running.</summary>
    public string? DiscoveryError { get { lock (_stateGate) return _discoveryError; } }

    /// <summary>
    /// Gets the effective TCP listening port, or <see langword="null"/> before a listener is running.
    /// 备选链生效后的实际口（announce/register/prepare 端口字段的单源）；
    /// 意图口见 <see cref="LocalSendOptions.Port"/>。
    /// </summary>
    public int? EffectivePort => _server?.EffectivePort;

    /// <summary>Gets the persistent local identity after startup, or <see langword="null"/> before identity loading.</summary>
    public LocalSendIdentity? Identity => _identity is null ? null : new(
        _options.Alias, V2Constants.Version, _options.DeviceModel, _options.DeviceType, _identity.Fingerprint,
        _server?.EffectivePort ?? _options.Port, _options.EnableHttps ? LocalSendProtocol.Https : LocalSendProtocol.Http);

    /// <summary>
    /// 网关直收（auto-accept，当前唯一来源是 Web 上传）的终态通知：请求未经
    /// <see cref="WatchIncomingTransfersAsync"/> 发布、宿主无裁决参与，终态由本事件
    /// 交给宿主补完成面（Web 专属完成通知）。仅 Completed/Cancelled/Failed 终态触发
    /// 一次；prepare 剪贴板文本短路终态（无上传体）同样触发——直发于短路处。
    /// </summary>
    public event Action<IncomingTransferRequest, ReceiveOutcome>? AutoAcceptedTransferCompleted;

    /// <summary>
    /// 网关直收（Web 上传 auto-accept）剪贴板负载交付：命中剪贴板判据的会话
    /// 不落盘，内存负载与形态经此事件交宿主写回系统剪贴板。先于
    /// <see cref="AutoAcceptedTransferCompleted"/> 触发一次；剪贴板形态会话的
    /// 完成面由宿主在负载面呈现，不再走文件完成通知。
    /// </summary>
    public event Action<IncomingTransferRequest, ClipboardDelivery>? AutoAcceptedClipboardDelivered;

    /// <summary>
    /// 裁决管线（非 auto-accept）的待决请求在宿主未裁决时终结（决策超时、发送方
    /// 断连取消、节点停止）：请求经 <see cref="WatchIncomingTransfersAsync"/> 发布后
    /// 未经 Accept/Decline 即移出待决表，经此事件（携带请求标识）交宿主收回确认
    /// 卡，避免确认卡滞留已失效请求。Accept/Decline 的确认卡收回由宿主裁决路径
    /// 自行派发，不经此事件。
    /// </summary>
    public event Action<Guid>? IncomingRequestRemoved;

    /// <summary>Loads identity, starts the HTTP server, and starts multicast discovery when the UDP port is available.</summary>
    /// <param name="cancellationToken">Cancels startup. A cancelled startup may be retried.</param>
    /// <remarks>A multicast bind failure leaves the node running so transfers still work. Nearby devices are then found with an HTTP subnet scan.</remarks>
    public async Task StartAsync(CancellationToken cancellationToken = default)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        await _lifecycle.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            if (_started)
                return;
            if (_stopped)
                throw new InvalidOperationException(CoreText.NodeCannotRestart);
            SetState(LocalSendNodeState.Starting);
            try
            {
                Directory.CreateDirectory(_options.DownloadDirectory);
                _identity = await DeviceIdentityStore.LoadOrCreateAsync(_options.DataDirectory, cancellationToken).ConfigureAwait(false);
                _client = new V2HttpClient(_identity, _options);
                _webShare = new WebShareService(_options, _logger);
                _webShare.Changed += PublishWebShare;
                _server = new V2Server(_options, _identity, () => CreateLocalInfo(), OnRegisterAsync, OnPrepareAsync, OnUploadAsync, OnCancelAsync, _logger);
                await _server.StartAsync(cancellationToken).ConfigureAwait(false);
                await StartDiscoveryAsync(cancellationToken).ConfigureAwait(false);
                _started = true;
                SetState(LocalSendNodeState.Running);
                _maintenance = MaintainAsync(_lifetime.Token);
                if (_discovery is null)
                    _ = ScanSubnetsAsync(_lifetime.Token);
            }
            catch (Exception exception)
            {
                if (_discovery is not null)
                {
                    try { await _discovery.DisposeAsync().ConfigureAwait(false); }
                    catch (Exception cleanupException) { _logger.LogDebug(cleanupException, "Could not clean up discovery after startup failure"); }
                }
                if (_server is not null)
                {
                    try { await _server.DisposeAsync().ConfigureAwait(false); }
                    catch (Exception cleanupException) { _logger.LogDebug(cleanupException, "Could not clean up server after startup failure"); }
                }
                _discovery = null;
                await StopWebShareServerAsync().ConfigureAwait(false);
                if (_webShare is not null)
                {
                    _webShare.Changed -= PublishWebShare;
                    _webShare.Stop();
                }
                _webShare = null;
                _server = null;
                _client = null;
                _identity?.Dispose();
                _identity = null;
                _discoveryError = null;
                _started = false;
                SetState(exception is OperationCanceledException ? LocalSendNodeState.Created : LocalSendNodeState.Faulted,
                    exception is OperationCanceledException ? null : exception);
                throw;
            }
        }
        finally { _lifecycle.Release(); }
    }

    /// <summary>Stops discovery, rejects pending offers, cancels transfers, and releases listening ports.</summary>
    /// <param name="cancellationToken">Cancels the stop wait.</param>
    /// <remarks>A successfully stopped instance cannot be restarted.</remarks>
    public async Task StopAsync(CancellationToken cancellationToken = default)
    {
        await _lifecycle.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            if (!_started && _server is null)
                return;
            SetState(LocalSendNodeState.Stopping);
            // Notify peers while both HTTP endpoints are still usable. Aborting
            // local request bodies first turns an intentional stop into a
            // transport failure on the peer. Waiting for an outgoing upload's
            // catch block is too late: DisposeAsync can release its TLS identity
            // before that block creates the cancellation request.
            // Browser uploads have no callback.
            var incomingSessions = _incomingSessions.Values.ToArray();
            var outgoingSessions = _outgoingSessions.ToArray();
            await Task.WhenAll(incomingSessions.Select(NotifyIncomingSenderAsync)
                .Concat(outgoingSessions.Select(session => TryCancelRemoteAsync(
                    session.Value.Endpoint, session.Value.Fingerprint, session.Key)))).ConfigureAwait(false);
            await _lifetime.CancelAsync().ConfigureAwait(false);
            foreach (var session in _pending.Values)
                session.Decision.TrySetResult(new(false, null));
            foreach (var session in incomingSessions)
                await CancelIncomingSessionAsync(session).ConfigureAwait(false);
            // Every outgoing token is linked to _lifetime. Do not cancel a
            // snapshot of their CTS instances again; a finished send owns and
            // disposes its CTS concurrently with shutdown.
            if (_maintenance is not null)
            {
                try { await _maintenance.ConfigureAwait(false); }
                catch (OperationCanceledException)
                {
                    // The maintenance loop is cancelled as part of normal shutdown.
                }
            }
            if (_discovery is not null)
                await _discovery.DisposeAsync().ConfigureAwait(false);
            if (_server is not null)
                await _server.DisposeAsync().ConfigureAwait(false);
            await StopWebShareServerAsync().ConfigureAwait(false);
            if (_webShare is not null)
            {
                _webShare.Changed -= PublishWebShare;
                _webShare.Stop();
            }
            _discovery = null;
            _webShare = null;
            _server = null;
            _started = false;
            _stopped = true;
            SetState(LocalSendNodeState.Stopped);
            _deviceChanges.Complete();
            _incomingTransfers.Complete();
            _webShareChanges.Complete();
        }
        finally { _lifecycle.Release(); }
    }

    /// <summary>Rebinds multicast when possible, announces if it is running, and scans local /24 subnets over HTTP.</summary>
    /// <param name="cancellationToken">Cancels refresh.</param>
    public async Task RefreshAsync(CancellationToken cancellationToken = default)
    {
        EnsureStarted();
        await StartDiscoveryAsync(cancellationToken).ConfigureAwait(false);
        if (_discovery is not null)
        {
            try
            {
                await _discovery.RefreshInterfacesAsync(force: true, cancellationToken).ConfigureAwait(false);
                await _discovery.AnnounceAsync(cancellationToken).ConfigureAwait(false);
            }
            catch (Exception exception) when (exception is not OperationCanceledException)
            {
                _logger.LogWarning(exception, "LocalSend multicast refresh failed; continuing with HTTP discovery");
                SetDiscoveryError(exception.Message);
            }
        }

        if (_discovery is null)
            await ScanSubnetsAsync(cancellationToken).ConfigureAwait(false);
    }

    /// <summary>Gets an ordered snapshot of currently known devices.</summary>
    public IReadOnlyList<LocalSendDevice> GetDevices() => _devices.Snapshot();

    /// <summary>Watches node lifecycle transitions occurring after subscription.</summary>
    /// <param name="cancellationToken">Stops enumeration.</param>
    public IAsyncEnumerable<LocalSendNodeStateChange> WatchStateChangesAsync(CancellationToken cancellationToken = default) => _stateChanges.Subscribe(cancellationToken);

    /// <summary>Watches device additions, updates, and removals occurring after subscription.</summary>
    /// <param name="cancellationToken">Stops enumeration.</param>
    public IAsyncEnumerable<DeviceChange> WatchDeviceChangesAsync(CancellationToken cancellationToken = default) => _deviceChanges.Subscribe(cancellationToken);

    /// <summary>Watches incoming offers that require an accept or decline decision.</summary>
    /// <param name="cancellationToken">Stops enumeration.</param>
    public IAsyncEnumerable<IncomingTransferRequest> WatchIncomingTransfersAsync(CancellationToken cancellationToken = default) => _incomingTransfers.Subscribe(cancellationToken);

    /// <summary>Gets a snapshot of incoming offers still awaiting a decision.</summary>
    /// <remarks>An offer leaves this snapshot on acceptance, rejection, timeout, disconnection, or shutdown.
    /// The watch stream publishes arrivals only; hosts can use this snapshot to discard expired cached offers.</remarks>
    public IReadOnlyList<IncomingTransferRequest> GetPendingIncomingTransfers() => _pending.Values
        .Where(static session => !session.Decision.Task.IsCompleted)
        .Select(static session => session.PublicRequest)
        .ToArray();

    /// <summary>Gets the web share snapshot, including why the plain-HTTP listener is unavailable (端口占用等如实可见).</summary>
    public WebShareState GetWebShare() =>
        (_webShare?.Snapshot() ?? WebShareState.Inactive) with { ListenError = _webShareListenError };

    /// <summary>Watches browser share session changes occurring after subscription.</summary>
    /// <param name="cancellationToken">Stops enumeration.</param>
    public IAsyncEnumerable<WebShareState> WatchWebShareAsync(CancellationToken cancellationToken = default) => _webShareChanges.Subscribe(cancellationToken);

    /// <summary>Serves the given items to browsers at this node's HTTP root.</summary>
    /// <param name="items">Files and text offered for download.</param>
    /// <param name="options">PIN and auto-accept behavior.</param>
    /// <param name="cancellationToken">Cancels the start wait.</param>
    public async Task StartWebShareAsync(IReadOnlyList<SendItem> items, WebShareOptions? options = null, CancellationToken cancellationToken = default)
    {
        EnsureStarted();
        cancellationToken.ThrowIfCancellationRequested();
        _webShare!.Start(items, options);
        await EnsureWebShareServerAsync(cancellationToken).ConfigureAwait(false);
    }

    /// <summary>Serves a browser page that uploads files to this node.</summary>
    /// <param name="options">PIN and auto-accept behavior.</param>
    /// <param name="cancellationToken">Cancels the start wait.</param>
    public async Task StartWebReceiveAsync(WebShareOptions? options = null, CancellationToken cancellationToken = default)
    {
        EnsureStarted();
        cancellationToken.ThrowIfCancellationRequested();
        _webShare!.StartReceive(options);
        await EnsureWebShareServerAsync(cancellationToken).ConfigureAwait(false);
    }

    /// <summary>
    /// Stops serving browser downloads and releases the plain-HTTP listener.
    /// In-flight auto-accepted receive sessions are cancelled with the share:
    /// a stopped share no longer accepts their uploads.
    /// </summary>
    public void StopWebShare()
    {
        _webShare?.Stop();
        _ = StopWebShareServerAsync();
        foreach (var session in _incomingSessions.Values)
        {
            if (!session.AutoAccepted)
                continue;
            session.RequestCancellation();
            session.Cancellation.Cancel();
            session.Cancel();
        }
    }

    private async Task EnsureWebShareServerAsync(CancellationToken cancellationToken)
    {
        await _webShareServerGate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            if (_webShareServer is not null || _webShare is null)
                return;

            var server = new WebShareServer(_options, () => CreateLocalInfo(), OnPrepareAsync, OnUploadAsync, _webShare, _logger);
            try
            {
                await server.StartAsync(cancellationToken).ConfigureAwait(false);
            }
            catch (PortUnavailableException exception)
            {
                // 附属明文监听失败不拖垮分享状态机：如实标记不可用，
                // 端口释放后重新开关分享即可恢复。
                _webShareListenError = exception.Message;
                _logger.LogWarning(exception,
                    "The plain-HTTP web share port {Port} is unavailable; browser sharing stays unavailable",
                    _options.WebSharePort);
                await server.DisposeAsync().ConfigureAwait(false);
                PublishWebShare();
                return;
            }
            _webShareServer = server;
            _webShareListenError = null;
            PublishWebShare();
        }
        finally { _webShareServerGate.Release(); }
    }

    private async Task StopWebShareServerAsync()
    {
        await _webShareServerGate.WaitAsync().ConfigureAwait(false);
        try
        {
            var server = _webShareServer;
            if (server is null)
                return;
            _webShareServer = null;
            _webShareListenError = null;
            try { await server.DisposeAsync().ConfigureAwait(false); }
            catch (Exception exception) { _logger.LogWarning(exception, "Could not stop the plain-HTTP web share listener"); }
            PublishWebShare();
        }
        finally { _webShareServerGate.Release(); }
    }

    /// <summary>Sets whether new browser requests are accepted without confirmation.</summary>
    public void SetWebShareAutoAccept(bool autoAccept) => _webShare?.SetAutoAccept(autoAccept);

    /// <summary>Sets or clears the PIN browsers must enter.</summary>
    public void SetWebSharePin(string? pin) => _webShare?.SetPin(pin);

    /// <summary>Accepts a pending browser download request.</summary>
    public bool AcceptWebShareRequest(string sessionId)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(sessionId);
        return _webShare?.Accept(sessionId) == true;
    }

    /// <summary>Declines a pending browser download request.</summary>
    public bool DeclineWebShareRequest(string sessionId)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(sessionId);
        return _webShare?.Decline(sessionId) == true;
    }

    /// <summary>Registers with and retains a manually trusted peer until explicit removal or disposal.</summary>
    /// <param name="endpoint">The peer endpoint.</param>
    /// <param name="fingerprint">The trusted peer certificate fingerprint.</param>
    /// <param name="cancellationToken">Cancels registration.</param>
    /// <returns>The registered peer snapshot.</returns>
    public async Task<LocalSendDevice> AddKnownDeviceAsync(DeviceEndpoint endpoint, string fingerprint, CancellationToken cancellationToken = default)
    {
        EnsureStarted();
        ArgumentNullException.ThrowIfNull(endpoint);
        ArgumentException.ThrowIfNullOrWhiteSpace(fingerprint);
        RegisterResponseDto response;
        try { response = await _client!.RegisterAsync(endpoint, fingerprint, CreateLocalInfo(), cancellationToken).ConfigureAwait(false); }
        catch (HttpRequestException exception) when (ClassifyFailure(exception, string.Empty) == TransferFailureCodes.PeerIdentity)
        {
            throw new PeerIdentityException(CoreText.PeerIdentityInvalid, exception);
        }
        var device = new LocalSendDevice(response.Alias, response.Version, response.DeviceModel,
            V2ProtocolAdapter.ParseDeviceType(response.DeviceType), fingerprint, response.Download, [endpoint], DateTimeOffset.UtcNow);
        return _devices.Upsert(device, persistent: true);
    }

    /// <summary>Inspects a manually entered endpoint without adding it to the device list.</summary>
    /// <param name="endpoint">The endpoint to inspect.</param>
    /// <param name="cancellationToken">Cancels probing.</param>
    /// <returns>Peer metadata and whether HTTPS verified its identity binding.</returns>
    public async Task<DeviceProbeResult> ProbeDeviceAsync(DeviceEndpoint endpoint, CancellationToken cancellationToken = default)
    {
        EnsureStarted();
        ArgumentNullException.ThrowIfNull(endpoint);
        var result = await _client!.ProbeAsync(endpoint, cancellationToken).ConfigureAwait(false);
        var device = new LocalSendDevice(result.Info.Alias, result.Info.Version, result.Info.DeviceModel,
            V2ProtocolAdapter.ParseDeviceType(result.Info.DeviceType), result.Fingerprint, result.Info.Download, [endpoint], DateTimeOffset.UtcNow);
        return new(device, result.Verified);
    }

    /// <summary>Removes a known or manually trusted device.</summary>
    /// <param name="fingerprint">The device fingerprint.</param>
    /// <returns><see langword="true"/> when a device was removed.</returns>
    public bool RemoveDevice(string fingerprint)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(fingerprint);
        return _devices.Remove(fingerprint);
    }

    /// <summary>Cancels an active outgoing, pending incoming, or accepted incoming transfer.</summary>
    /// <param name="transferId">The transfer identifier reported by progress or an incoming request.</param>
    /// <param name="cancellationToken">Cancels the cancellation request.</param>
    /// <returns><see langword="true"/> when the transfer was active.</returns>
    public async Task<bool> CancelTransferAsync(Guid transferId, CancellationToken cancellationToken = default)
    {
        EnsureStarted();
        cancellationToken.ThrowIfCancellationRequested();
        if (_activeOutgoing.TryGetValue(transferId, out var outgoing))
        {
            await outgoing.CancelAsync().ConfigureAwait(false);
            return true;
        }
        var incoming = _incomingSessions.Values.FirstOrDefault(session => session.TransferId == transferId);
        var accepted = incoming is not null;
        incoming ??= _pending.Values.FirstOrDefault(session => session.TransferId == transferId);
        if (incoming is null)
            return false;
        incoming.Decision.TrySetResult(new(false, null));
        if (accepted)
            await NotifyIncomingSenderAsync(incoming).ConfigureAwait(false);
        await CancelIncomingSessionAsync(incoming).ConfigureAwait(false);
        return true;
    }

    /// <summary>Offers items to one peer and streams the receiver-selected content.</summary>
    /// <param name="device">The target peer.</param>
    /// <param name="items">Items to offer.</param>
    /// <param name="options">Optional PIN and checksum behavior.</param>
    /// <param name="progress">Optional aggregate progress callback.</param>
    /// <param name="cancellationToken">Cancels negotiation or upload.</param>
    /// <returns>The final transfer outcome.</returns>
    public async Task<SendOutcome> SendAsync(
        LocalSendDevice device,
        IReadOnlyCollection<SendItem> items,
        SendOptions? options = null,
        IProgress<TransferProgress>? progress = null,
        CancellationToken cancellationToken = default)
    {
        EnsureStarted();
        ArgumentNullException.ThrowIfNull(device);
        ArgumentNullException.ThrowIfNull(items);
        if (items.Count == 0)
            throw new ArgumentException(CoreText.AtLeastOneItem, nameof(items));
        options ??= new SendOptions();
        var endpoint = device.Endpoints.OrderByDescending(static x => x.Protocol == LocalSendProtocol.Https).FirstOrDefault()
            ?? throw new LocalSendException(CoreText.PeerEndpointMissing);
        var transferId = Guid.NewGuid();
        cancellationToken.ThrowIfCancellationRequested();
        using var linked = CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token);
        using var finished = new CancellationTokenSource();
        using var cancellationObservation = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken, finished.Token);
        _activeOutgoing[transferId] = linked;
        PrepareUploadResponseDto? prepared = null;
        OutgoingSession? outgoingSession = null;
        var results = new List<TransferredItemResult>();
        // Notify an accepted peer before aborting the HTTP body. Otherwise a
        // truncated-upload failure can win before the later /cancel arrives.
        var callerCancellation = ObserveCallerCancellationAsync();
        async Task ObserveCallerCancellationAsync()
        {
            try { await Task.Delay(Timeout.InfiniteTimeSpan, cancellationObservation.Token).ConfigureAwait(false); }
            catch (OperationCanceledException) when (cancellationObservation.IsCancellationRequested)
            {
                if (!cancellationToken.IsCancellationRequested) return;
                if (prepared is not null && outgoingSession?.PeerCancelled != true)
                    await TryCancelRemoteAsync(endpoint, device.Fingerprint, prepared.SessionId).ConfigureAwait(false);
                await linked.CancelAsync().ConfigureAwait(false);
            }
        }
        try
        {
            var itemMap = items.Select(item => (Id: Guid.NewGuid().ToString("N"), Item: item, Length: item.Length)).ToArray();
            var totalBytes = itemMap.Sum(static x => x.Length);
            progress?.Report(new(transferId, null, TransferDirection.Send, TransferState.Preparing, 0, totalBytes));
            var files = new Dictionary<string, FileDto>(StringComparer.Ordinal);
            var includeTextPreview = itemMap.Length == 1 && itemMap[0].Item is SendTextItem;
            foreach (var item in itemMap)
            {
                var sha256 = options.ComputeSha256 ? await ComputeSha256Async(item.Item, linked.Token).ConfigureAwait(false) : null;
                files[item.Id] = ToFileDto(item.Id, item.Item, item.Length, sha256, includeTextPreview);
            }
            var dto = new PrepareUploadRequestDto { Info = CreateLocalInfo(), Files = files };
            progress?.Report(new(transferId, null, TransferDirection.Send, TransferState.WaitingForAcceptance, 0, totalBytes));
            prepared = await _client!.PrepareUploadAsync(endpoint, device.Fingerprint, dto, options.Pin, linked.Token).ConfigureAwait(false);
            if (prepared is null)
            {
                progress?.Report(new(transferId, null, TransferDirection.Send, TransferState.Completed, totalBytes, totalBytes));
                return new SendOutcome.Completed(
                    transferId,
                    itemMap.Select(static item => new TransferredItemResult(item.Id, item.Item.FileName, item.Length, null)).ToArray());
            }
            _outgoingSessions[prepared.SessionId] = outgoingSession = new(endpoint, device.Fingerprint, linked);
            long completedBytes = 0;
            foreach (var (id, item, length) in itemMap)
            {
                if (!prepared.Files.TryGetValue(id, out var token))
                    continue;
                await using var source = await item.OpenReadAsync(linked.Token).ConfigureAwait(false);
                if (source.CanSeek && source.Length != length)
                    throw new IOException(CoreText.SourceLengthChangedNamed(item.FileName));
                await using var tracked = new ProgressReadStream(source, current => progress?.Report(new(
                    transferId, id, TransferDirection.Send, TransferState.Transferring, completedBytes + current, totalBytes)));
                await _client.UploadAsync(endpoint, device.Fingerprint, prepared.SessionId, id, token, tracked, length, item.ContentType, linked.Token).ConfigureAwait(false);
                completedBytes += length;
                results.Add(new(id, item.FileName, length, null));
            }
            progress?.Report(new(transferId, null, TransferDirection.Send, TransferState.Completed, completedBytes, totalBytes));
            return new SendOutcome.Completed(transferId, results);
        }
        catch (PinRequiredException exception)
        {
            return new SendOutcome.PinRequired(transferId, exception.InvalidPin);
        }
        catch (RateLimitedException)
        {
            return new SendOutcome.RateLimited(transferId);
        }
        catch (PeerBusyException)
        {
            return new SendOutcome.PeerBusy(transferId);
        }
        catch (TransferDeclinedException exception)
        {
            return new SendOutcome.Declined(transferId, exception.Reason);
        }
        catch (Exception) when (cancellationToken.IsCancellationRequested)
        {
            // 全部内容已被对端逐项确认（每项 upload 成功返回）后的收尾阶段取消
            // 不回退为取消：结果判定以协议响应为准。
            if (results.Count == items.Count)
                return new SendOutcome.Completed(transferId, results);
            await callerCancellation.ConfigureAwait(false);
            // The peer can close the body while acknowledging /cancel. Preserve
            // the caller's cancellation even if HTTP reports that as an error.
            throw new OperationCanceledException(cancellationToken);
        }
        // caller 已取消的异常已被上一个 catch 分档并 rethrow，走不到这里；本档
        // 只收 lifetime 取消、对端主动取消与停机。
        catch (Exception) when (linked.IsCancellationRequested || outgoingSession?.PeerCancelled == true
            || State == LocalSendNodeState.Stopping)
        {
            if (results.Count == items.Count)
                return new SendOutcome.Completed(transferId, results);
            if (prepared is not null && outgoingSession?.PeerCancelled != true)
                await TryCancelRemoteAsync(endpoint, device.Fingerprint, prepared.SessionId).ConfigureAwait(false);
            return new SendOutcome.Cancelled(transferId, results);
        }
        catch (Exception exception)
        {
            if (prepared is not null)
                await TryCancelRemoteAsync(endpoint, device.Fingerprint, prepared.SessionId).ConfigureAwait(false);
            _logger.LogWarning(exception, "Outgoing transfer {TransferId} failed", transferId);
            // 无取消源的 OperationCanceledException 即请求超时（带取消源的已在上
            // 面分档为取消）；超时给出稳定失败码与本地化消息。
            var timedOut = exception is TimeoutException or OperationCanceledException;
            return new SendOutcome.Failed(
                transferId,
                results,
                new TransferFailure(
                    timedOut
                        ? TransferFailureCodes.TimedOut
                        : ClassifyFailure(exception, prepared is null ? TransferFailureCodes.PrepareFailed : TransferFailureCodes.UploadFailed),
                    timedOut ? CoreText.OutboundTimedOut : exception.GetBaseException().Message));
        }
        finally
        {
            await finished.CancelAsync().ConfigureAwait(false);
            await callerCancellation.ConfigureAwait(false);
            _activeOutgoing.TryRemove(transferId, out _);
            if (prepared is not null)
                _outgoingSessions.TryRemove(prepared.SessionId, out _);
        }
    }

    /// <summary>Accepts all or selected items from a pending incoming offer and waits for completion.</summary>
    /// <param name="requestId">The incoming request identifier.</param>
    /// <param name="options">Selection, destination, and rename options.</param>
    /// <param name="progress">Optional aggregate receive progress callback.</param>
    /// <param name="cancellationToken">Cancels receiving and notifies the sender.</param>
    /// <returns>The final receive outcome.</returns>
    public async Task<ReceiveOutcome> AcceptAsync(Guid requestId, AcceptTransferOptions? options = null, IProgress<TransferProgress>? progress = null, CancellationToken cancellationToken = default)
    {
        EnsureStarted();
        if (!_pending.TryGetValue(requestId, out var session))
            throw new IncomingRequestMissingException(CoreText.RequestMissing);
        options ??= new AcceptTransferOptions();
        var knownIds = session.PublicRequest.Items.Select(static item => item.Id).ToHashSet(StringComparer.Ordinal);
        if (options.AcceptedItemIds?.Any(id => !knownIds.Contains(id)) == true)
            throw new ArgumentException(CoreText.SelectionUnknown, nameof(options));
        if (options.TargetFileNames?.Keys.Any(id => !knownIds.Contains(id)) == true)
            throw new ArgumentException(CoreText.TargetNameUnknown, nameof(options));
        session.Progress = progress;
        session.Decision.TrySetResult(new(true, options));
        try
        {
            return await session.Completion.Task.WaitAsync(cancellationToken).ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            await NotifyIncomingSenderAsync(session).ConfigureAwait(false);
            await CancelIncomingSessionAsync(session).ConfigureAwait(false);
            throw;
        }
    }

    /// <summary>Declines a pending incoming offer.</summary>
    /// <param name="requestId">The incoming request identifier.</param>
    /// <param name="cancellationToken">Cancels the local operation before the decision is applied.</param>
    /// <param name="declineReason">Why the offer is declined; policy auto-rejections carry
    /// <see cref="TransferDeclineReason.Untrusted"/> or <see cref="TransferDeclineReason.ReceivingOff"/>
    /// (surfaced on the 403 response header), manual rejections leave it unspecified.</param>
    public Task DeclineAsync(
        Guid requestId,
        CancellationToken cancellationToken = default,
        TransferDeclineReason declineReason = TransferDeclineReason.Unspecified)
    {
        EnsureStarted();
        cancellationToken.ThrowIfCancellationRequested();
        if (!_pending.TryGetValue(requestId, out var session))
            throw new IncomingRequestMissingException(CoreText.RequestMissing);
        session.Decision.TrySetResult(new(false, null, declineReason));
        return Task.CompletedTask;
    }

    private DeviceInfoDto CreateLocalInfo(bool announce = false) => _protocol.CreateDeviceInfo(
        _identity ?? throw new InvalidOperationException(CoreText.IdentityNotLoaded),
        _options,
        _server?.EffectivePort ?? _options.Port,
        announce);

    private async Task StartDiscoveryAsync(CancellationToken cancellationToken)
    {
        if (_discovery is not null)
            return;

        var discovery = new V2MulticastDiscovery(_options, () => CreateLocalInfo(announce: true), OnAnnouncementAsync, _logger);
        try
        {
            await discovery.StartAsync(cancellationToken).ConfigureAwait(false);
            _discovery = discovery;
            SetDiscoveryError(null);
            try { await discovery.AnnounceAsync(cancellationToken).ConfigureAwait(false); }
            catch (Exception exception) when (exception is not OperationCanceledException)
            {
                _logger.LogWarning(exception, "LocalSend multicast announce failed");
            }
        }
        catch (OperationCanceledException)
        {
            await discovery.DisposeAsync().ConfigureAwait(false);
            throw;
        }
        catch (Exception exception)
        {
            _logger.LogWarning(exception, "LocalSend multicast discovery is unavailable; HTTP subnet scan will be used");
            SetDiscoveryError(exception.Message);
            try { await discovery.DisposeAsync().ConfigureAwait(false); }
            catch (Exception cleanupException) { _logger.LogDebug(cleanupException, "Could not clean up failed LocalSend discovery"); }
        }
    }

    private void SetDiscoveryError(string? message)
    {
        lock (_stateGate)
            _discoveryError = message;
    }

    private async Task ScanSubnetsAsync(CancellationToken cancellationToken)
    {
        IReadOnlyList<IPAddress> localAddresses;
        try { localAddresses = LocalNetworkAddresses.GetUnicastIPv4(_options.NetworkWhitelist, _options.NetworkBlacklist); }
        catch (Exception exception)
        {
            _logger.LogDebug(exception, "Could not list interfaces for HTTP discovery");
            return;
        }

        var localSet = localAddresses.ToHashSet();
        var prefixes = localAddresses
            .Where(static address => !LocalNetworkAddresses.IsAutomaticPrivate(address))
            .Select(static address => address.GetAddressBytes())
            .Select(static octets => (octets[0], octets[1], octets[2]))
            .Distinct()
            .ToArray();
        if (prefixes.Length == 0)
            return;

        using var gate = new SemaphoreSlim(50, 50);
        var probes = new List<Task>();
        foreach (var (a, b, c) in prefixes)
        {
            for (var host = 1; host <= 254; host++)
            {
                var address = new IPAddress([(byte)a, (byte)b, (byte)c, (byte)host]);
                if (localSet.Contains(address))
                    continue;
                probes.Add(ProbeScannedHostAsync(address, gate, cancellationToken));
            }
        }

        try { await Task.WhenAll(probes).ConfigureAwait(false); }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            // Subnet probing was cancelled by the caller.
        }
    }

    /// <summary>
    /// 对端子网探测候选口序（Mac candidateProbePorts 对偶）：https 模式
    /// [53318, 53319, 53317]（备选链序对齐）、http 模式 [53319, 53318, 53317]；
    /// 序尾追加意图口去重兜底（企业统一自选口的两台 AirLane 互扫场景保持可用）。
    /// </summary>
    internal static IReadOnlyList<int> CandidateProbePorts(LocalSendOptions options)
    {
        int[] ordered = options.EnableHttps
            ? [LocalSendOptions.DefaultPort, LocalSendOptions.DefaultWebSharePort, V2Constants.DiscoveryPort]
            : [LocalSendOptions.DefaultWebSharePort, LocalSendOptions.DefaultPort, V2Constants.DiscoveryPort];
        return ordered.Append(options.Port).Distinct().ToArray();
    }

    internal async Task ProbeScannedHostAsync(IPAddress address, SemaphoreSlim gate, CancellationToken cancellationToken)
    {
        await gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            foreach (var port in CandidateProbePorts(_options))
            {
                // 每口独立预算：防火墙静默 drop 的口吃满整窗也不侵蚀后续
                // 候选口预算；命中口的 register 沿用该口预算。
                using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                timeout.CancelAfter(_options.DiscoveryTimeout);
                var endpoint = new DeviceEndpoint(address, port, _options.EnableHttps ? LocalSendProtocol.Https : LocalSendProtocol.Http);
                (RegisterResponseDto Info, string Fingerprint, bool Verified) result;
                try { result = await _client!.ProbeAsync(endpoint, timeout.Token, _options.DiscoveryTimeout).ConfigureAwait(false); }
                catch (Exception exception) when (exception is not OperationCanceledException || !cancellationToken.IsCancellationRequested)
                {
                    // 口内失败续探：单口超时/拒绝记日志后继续下一候选口，全口耗尽才弃该 host。
                    _logger.LogDebug(exception, "Could not probe LocalSend host {Address} on port {Port}", address, port);
                    continue;
                }
                if (StringComparer.OrdinalIgnoreCase.Equals(result.Fingerprint, _identity!.Fingerprint))
                    return;
                try { await _client.RegisterAsync(endpoint, result.Fingerprint, CreateLocalInfo(), timeout.Token, _options.DiscoveryTimeout).ConfigureAwait(false); }
                catch (Exception exception) { _logger.LogDebug(exception, "Could not register with scanned peer {Address}", address); }
                _devices.Upsert(new LocalSendDevice(result.Info.Alias, result.Info.Version, result.Info.DeviceModel,
                    V2ProtocolAdapter.ParseDeviceType(result.Info.DeviceType), result.Fingerprint, result.Info.Download,
                    [endpoint], DateTimeOffset.UtcNow));
                return;
            }
        }
        catch (Exception exception) when (exception is not OperationCanceledException || !cancellationToken.IsCancellationRequested)
        {
            _logger.LogDebug(exception, "Could not probe LocalSend host {Address}", address);
        }
        finally { gate.Release(); }
    }

    private async Task OnAnnouncementAsync(DeviceInfoDto announcement, IPAddress source, CancellationToken cancellationToken)
    {
        if (StringComparer.OrdinalIgnoreCase.Equals(announcement.Fingerprint, _identity!.Fingerprint) || announcement.Port is < 1 or > 65535)
            return;
        var endpoint = new DeviceEndpoint(source, announcement.Port, StringComparer.OrdinalIgnoreCase.Equals(announcement.Protocol, "https") ? LocalSendProtocol.Https : LocalSendProtocol.Http);
        var now = DateTimeOffset.UtcNow;
        if (!_registerCooldown.ShouldRegister(announcement.Fingerprint, now))
        {
            // 冷却窗内的重复 announce 不回发：announce 信息与在场刷新照常
            // （lastSeen＝本条时刻，设备表信息直接以 announce 自述为准）。
            _devices.Upsert(new LocalSendDevice(announcement.Alias, announcement.Version, announcement.DeviceModel,
                V2ProtocolAdapter.ParseDeviceType(announcement.DeviceType), announcement.Fingerprint, announcement.Download, [endpoint], now));
            return;
        }

        try
        {
            var response = await _client!.RegisterAsync(endpoint, announcement.Fingerprint, CreateLocalInfo(), cancellationToken).ConfigureAwait(false);
            // 观察日志在回发成功后打印：RegisterAsync 返回＝请求已送达并取得
            // 应答，「sent」断言与事实一致。
            _logger.LogInformation("LocalSend register sent to {Fingerprint} at {Address}", announcement.Fingerprint, source);
            _registerCooldown.Record(announcement.Fingerprint, now);
            var candidate = new LocalSendDevice(response.Alias, response.Version, response.DeviceModel,
                V2ProtocolAdapter.ParseDeviceType(response.DeviceType), announcement.Fingerprint, response.Download, [endpoint], DateTimeOffset.UtcNow);
            _devices.Upsert(candidate);
        }
        catch (PeerIdentityException exception)
        {
            // 证书指纹异于 announce 指纹（HTTPS 证书校验或 register 应答指纹
            // 比对失败）是永久身份形态而非瞬时故障：逐条 announce 重试永不成。
            // 按 announce 指纹记窗（冷却键自洽，见冷却类注）把重试收敛到
            // 冷却窗节奏；瞬时网络故障仍不记窗（下条 announce 即重试）。
            _registerCooldown.Record(announcement.Fingerprint, now);
            _logger.LogDebug(exception, "Register to announced peer {Fingerprint} at {Address} failed identity validation",
                announcement.Fingerprint, source);
        }
    }

    private Task OnRegisterAsync(DeviceInfoDto info, IPAddress source, string? certificateFingerprint)
    {
        if (StringComparer.OrdinalIgnoreCase.Equals(info.Fingerprint, _identity!.Fingerprint) || info.Port is < 1 or > 65535)
            return Task.CompletedTask;
        var fingerprint = certificateFingerprint ?? info.Fingerprint;
        var endpoint = new DeviceEndpoint(source, info.Port, StringComparer.OrdinalIgnoreCase.Equals(info.Protocol, "https") ? LocalSendProtocol.Https : LocalSendProtocol.Http);
        _devices.Upsert(new(info.Alias, info.Version, info.DeviceModel, V2ProtocolAdapter.ParseDeviceType(info.DeviceType), fingerprint, info.Download, [endpoint], DateTimeOffset.UtcNow));
        return Task.CompletedTask;
    }

    private async Task<PrepareOutcome> OnPrepareAsync(
        PrepareUploadRequestDto request,
        IPAddress remote,
        string? certificateFingerprint,
        bool autoAccept,
        bool canCancelSender,
        CancellationToken requestCancellation)
    {
        if (!await _transferSlots.WaitAsync(0, requestCancellation).ConfigureAwait(false))
            return new(HttpStatusCode.Conflict, Message: CoreText.TransferBusy);
        var requestId = Guid.NewGuid();
        var sessionId = Guid.NewGuid().ToString("N");
        var transferId = Guid.NewGuid();
        var endpoint = new DeviceEndpoint(remote, request.Info.Port, StringComparer.OrdinalIgnoreCase.Equals(request.Info.Protocol, "https") ? LocalSendProtocol.Https : LocalSendProtocol.Http);
        var sender = new LocalSendDevice(request.Info.Alias, request.Info.Version, request.Info.DeviceModel,
            V2ProtocolAdapter.ParseDeviceType(request.Info.DeviceType), certificateFingerprint ?? request.Info.Fingerprint, request.Info.Download, [endpoint], DateTimeOffset.UtcNow);
        var items = request.Files.Values.Select(ToIncomingItem).ToArray();
        var publicRequest = new IncomingTransferRequest(requestId, transferId, sessionId, sender, items, DateTimeOffset.UtcNow);
        var session = new IncomingSession
        {
            RequestId = requestId,
            TransferId = transferId,
            SessionId = sessionId,
            RemoteAddress = remote,
            Request = request,
            PublicRequest = publicRequest,
            CanCancelSender = canCancelSender,
            Decision = new(TaskCreationOptions.RunContinuationsAsynchronously),
            Completion = new(TaskCreationOptions.RunContinuationsAsynchronously)
        };
        IncomingDecision decision;
        if (autoAccept)
        {
            session.AutoAccepted = true;
            decision = new(true, new AcceptTransferOptions());
        }
        else
        {
            _pending[requestId] = session;
            await _incomingTransfers.PublishAsync(publicRequest, requestCancellation).ConfigureAwait(false);
            using var timeout = new CancellationTokenSource(_options.IncomingDecisionTimeout);
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(requestCancellation, timeout.Token, _lifetime.Token);
            try { decision = await session.Decision.Task.WaitAsync(linked.Token).ConfigureAwait(false); }
            catch (OperationCanceledException)
            {
                // 待决请求未经宿主裁决即终结（超时/断连/节点停止）：发布收回事件，
                // 宿主据此剔除确认卡快照，避免卡片滞留已失效请求。
                if (_pending.TryRemove(requestId, out _))
                    RaiseIncomingRequestRemoved(requestId);
                _transferSlots.Release();
                return new(HttpStatusCode.RequestTimeout, Message: CoreText.DecisionTimedOut);
            }
            _pending.TryRemove(requestId, out _);
        }
        if (!decision.Accepted)
        {
            _transferSlots.Release();
            session.Completion.TrySetResult(new ReceiveOutcome.Cancelled(transferId, []));
            return new(HttpStatusCode.Forbidden, Message: CoreText.TransferDeclined, DeclineReason: decision.DeclineReason);
        }

        var selected = decision.Options!.AcceptedItemIds is null
            ? request.Files.Keys.ToHashSet(StringComparer.Ordinal)
            : decision.Options.AcceptedItemIds.Where(request.Files.ContainsKey).ToHashSet(StringComparer.Ordinal);
        if (selected.Count == 0)
        {
            _transferSlots.Release();
            session.Completion.TrySetResult(new ReceiveOutcome.Completed(transferId, []));
            return new(HttpStatusCode.NoContent);
        }

        if (request.Files.Count == 1 && selected.Count == 1)
        {
            var message = request.Files.Values.Single();
            // 剪贴板文本短路判据（名+MIME+大小三元组，对齐 Mac isClipboardPayload
            // 纯负载形态）：preview 为内容载体（AirLane 双端剪贴板同步发送方带
            // preview），命中项完成于 prepare 不上传——双端内部优化，零官方兼容
            // 面（官方语义 preview 仅是确认弹窗摘要、内容必经 upload）；无
            // preview 的命中项无内容载体不短路（上传照常落盘），宿主完成面以
            // 同一三元组分派剪贴板路径（写回+删源+不入史+剪贴板专用单发）。
            // 普通文本（text/* 非剪贴板名）带 preview 不短路：上传落盘，官方
            // 语义对齐＋与 Mac 双端统一（Mac admitUpload 无 prepare 短路）。
            if (message.Preview is not null
                && ClipboardPayloadRules.IsClipboardTextPayload(message.FileName, message.FileType, message.Size))
            {
                _transferSlots.Release();
                var completed = new ReceiveOutcome.Completed(
                    transferId,
                    [new(message.Id, message.FileName, message.Size, null)]);
                session.Completion.TrySetResult(completed);
                // 网关直收（Web 上传 auto-accept）的短路终态无上传体：会话不入
                // 会话表、完成监听未挂（槽位已就地释放），终态事件在此直发交宿
                // 主补完成面（剪贴板判据项旁路处补读 Preview 写回）；裁决管线
                // 的短路终态由 AcceptAsync 返回值承载（AutoAccepted=false，
                // 零事件）。
                if (session.AutoAccepted)
                    RaiseAutoAcceptedTransferCompleted(session, completed);
                return new(HttpStatusCode.NoContent);
            }
        }

        // Web 上传 auto-accept 的剪贴板形态（macOS 同形短路）：命中判据的单
        // 文件会话不落盘——上传体进内存，完成经剪贴板负载事件交宿主写回
        // 系统剪贴板。判据经公共规则与宿主完成面同源。
        if (session.AutoAccepted
            && request.Files.Count == 1
            && selected.Count == 1
            && ClipboardPayloadRules.TryMatch(
                request.Files.Values.Single().FileName,
                request.Files.Values.Single().FileType,
                request.Files.Values.Single().Size,
                out var isImage))
        {
            var clipboardFile = request.Files.Values.Single();
            session.ClipboardCapture = true;
            session.ClipboardPayloadIsImage = isImage;
            session.Tokens[clipboardFile.Id] = Guid.NewGuid().ToString("N");
            session.InitializeAccepted(selected);
            _incomingSessions[sessionId] = session;
            _ = ExpireIncomingSessionAsync(session);
            _ = ReleaseIncomingSlotWhenDoneAsync(session);
            return new(HttpStatusCode.OK, new PrepareUploadResponseDto { SessionId = sessionId, Files = session.TokenSnapshot() });
        }

        try
        {
            var destinationRoot = decision.Options.DestinationDirectory ?? _options.DownloadDirectory;
            var reserved = new HashSet<string>(OperatingSystem.IsWindows() ? StringComparer.OrdinalIgnoreCase : StringComparer.Ordinal);
            foreach (var id in selected)
            {
                var file = request.Files[id];
                var targetName = decision.Options.TargetFileNames?.GetValueOrDefault(id) ?? file.FileName;
                session.Destinations[id] = SafeFileTarget.ResolveUnique(destinationRoot, targetName, reserved);
                session.Tokens[id] = Guid.NewGuid().ToString("N");
            }
        }
        catch (Exception exception)
        {
            _transferSlots.Release();
            session.Fail(TransferFailureCodes.InvalidDestination, exception.Message);
            return new(HttpStatusCode.BadRequest, Message: exception.Message);
        }
        session.InitializeAccepted(selected);
        session.VerifySha256 = decision.Options.VerifySha256;
        _incomingSessions[sessionId] = session;
        _ = ExpireIncomingSessionAsync(session);
        _ = ReleaseIncomingSlotWhenDoneAsync(session);
        return new(HttpStatusCode.OK, new PrepareUploadResponseDto { SessionId = sessionId, Files = session.TokenSnapshot() });
    }

    private async Task<HttpStatusCode> OnUploadAsync(string sessionId, string fileId, string token, IPAddress remote, Stream body, long? contentLength, CancellationToken requestCancellation)
    {
        if (!_incomingSessions.TryGetValue(sessionId, out var session) || !session.RemoteAddress.Equals(remote))
            return HttpStatusCode.NotFound;
        if (!await _uploadSlots.WaitAsync(0, requestCancellation).ConfigureAwait(false))
            return HttpStatusCode.Conflict;
        try
        {
            if (!session.TryConsumeToken(fileId, token) || !session.Request.Files.TryGetValue(fileId, out var file))
                return HttpStatusCode.Forbidden;
            if (contentLength is not null && contentLength != file.Size)
            {
                session.Fail(TransferFailureCodes.LengthMismatch, CoreText.LengthMismatch(file.Size, contentLength), fileId);
                return HttpStatusCode.BadRequest;
            }

            // 剪贴板形态直收：上传体进内存（大小经判据封顶），不落盘。
            if (session.ClipboardCapture)
            {
                using var linkedClipboard = CancellationTokenSource.CreateLinkedTokenSource(requestCancellation, session.Cancellation.Token, _lifetime.Token);
                var buffer = new byte[file.Size];
                var received = 0;
                while (received < buffer.Length)
                {
                    var read = await body.ReadAsync(buffer.AsMemory(received), linkedClipboard.Token).ConfigureAwait(false);
                    if (read == 0)
                        break;
                    received += read;
                }

                if (received != file.Size)
                {
                    session.Fail(TransferFailureCodes.LengthMismatch, CoreText.LengthMismatch(file.Size, received), fileId);
                    return HttpStatusCode.BadRequest;
                }

                session.ClipboardPayload = buffer;
                session.FileCompleted(fileId, file.FileName, received, null);
                return HttpStatusCode.OK;
            }

            var destination = session.Destinations[fileId];
            var temporary = destination + $".part-{Guid.NewGuid():N}";
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(requestCancellation, session.Cancellation.Token, _lifetime.Token);
            long written = 0;
            using var sha256 = session.VerifySha256 && file.Sha256 is not null
                ? IncrementalHash.CreateHash(HashAlgorithmName.SHA256)
                : null;
            try
            {
                await using (var output = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None, 512 * 1024, FileOptions.Asynchronous | FileOptions.SequentialScan))
                {
                    var buffer = new byte[512 * 1024];
                    while (true)
                    {
                        var read = await body.ReadAsync(buffer, linked.Token).ConfigureAwait(false);
                        if (read == 0) break;
                        written += read;
                        if (written > file.Size)
                            throw new IncomingContentException(TransferFailureCodes.LengthMismatch, CoreText.BodyTooLong);
                        sha256?.AppendData(buffer, 0, read);
                        await output.WriteAsync(buffer.AsMemory(0, read), linked.Token).ConfigureAwait(false);
                        session.ReportProgress(fileId, written);
                    }
                    await output.FlushAsync(linked.Token).ConfigureAwait(false);
                }
                if (written != file.Size)
                    throw new IncomingContentException(TransferFailureCodes.LengthMismatch, CoreText.LengthMismatch(file.Size, written));
                if (sha256 is not null && !MatchesSha256(sha256.GetHashAndReset(), file.Sha256!))
                    throw new IncomingContentException(TransferFailureCodes.ChecksumMismatch, CoreText.ChecksumMismatch);
                File.Move(temporary, destination);
                RestoreTimestamps(destination, file.Metadata);
                session.FileCompleted(fileId, file.FileName, written, destination);
                return HttpStatusCode.OK;
            }
            catch (OperationCanceledException)
            {
                TryDelete(temporary);
                session.Cancel();
                return HttpStatusCode.BadRequest;
            }
            catch (Exception exception)
            {
                TryDelete(temporary);
                var code = exception is IncomingContentException contentError ? contentError.Code : TransferFailureCodes.ReceiveFailed;
                session.Fail(code, exception.Message, fileId);
                return code == TransferFailureCodes.ChecksumMismatch ? HttpStatusCode.UnprocessableEntity : HttpStatusCode.BadRequest;
            }
        }
        finally { _uploadSlots.Release(); }
    }

    private async Task<bool> OnCancelAsync(string sessionId, IPAddress remote, CancellationToken cancellationToken)
    {
        if (_incomingSessions.TryGetValue(sessionId, out var incoming) && incoming.RemoteAddress.Equals(remote))
        {
            incoming.RequestCancellation();
            await incoming.Cancellation.CancelAsync().ConfigureAwait(false);
            incoming.Cancel();
            return true;
        }
        if (_outgoingSessions.TryGetValue(sessionId, out var outgoing) && outgoing.Endpoint.Address.Equals(remote))
        {
            outgoing.MarkPeerCancellation();
            await outgoing.Cancellation.CancelAsync().ConfigureAwait(false);
            return true;
        }
        return false;
    }

    private async Task ReleaseIncomingSlotWhenDoneAsync(IncomingSession session)
    {
        var outcome = await session.Completion.Task.ConfigureAwait(false);
        _incomingSessions.TryRemove(session.SessionId, out _);
        if (session.AutoAccepted)
        {
            if (session.ClipboardCapture && session.ClipboardPayload is { } payload)
                RaiseAutoAcceptedClipboardDelivered(session, payload);
            RaiseAutoAcceptedTransferCompleted(session, outcome);
        }
        session.Cancellation.Dispose();
        _transferSlots.Release();
    }

    private void RaiseAutoAcceptedClipboardDelivered(IncomingSession session, byte[] payload)
    {
        var handler = AutoAcceptedClipboardDelivered;
        if (handler is null)
            return;
        try { handler(session.PublicRequest, new ClipboardDelivery(session.ClipboardPayloadIsImage, payload)); }
        catch (Exception exception)
        {
            // 宿主侧处理失败不拖垮会话清理收尾：留痕即可。
            _logger.LogWarning(exception, "An auto-accepted clipboard delivery handler failed");
        }
    }

    private void RaiseAutoAcceptedTransferCompleted(IncomingSession session, ReceiveOutcome outcome)
    {
        var handler = AutoAcceptedTransferCompleted;
        if (handler is null)
            return;
        try { handler(session.PublicRequest, outcome); }
        catch (Exception exception)
        {
            // 宿主侧处理失败不拖垮会话清理收尾：留痕即可。
            _logger.LogWarning(exception, "An auto-accepted transfer completion handler failed");
        }
    }

    private void RaiseIncomingRequestRemoved(Guid requestId)
    {
        var handler = IncomingRequestRemoved;
        if (handler is null)
            return;
        try { handler(requestId); }
        catch (Exception exception)
        {
            // 宿主侧收回处理失败不拖垮请求收尾：留痕即可。
            _logger.LogWarning(exception, "An incoming request removal handler failed");
        }
    }

    private async Task ExpireIncomingSessionAsync(IncomingSession session)
    {
        try
        {
            var timeout = Task.Delay(_options.IncomingTransferTimeout, _lifetime.Token);
            if (await Task.WhenAny(session.Completion.Task, timeout).ConfigureAwait(false) == timeout && !_lifetime.IsCancellationRequested)
            {
                await session.Cancellation.CancelAsync().ConfigureAwait(false);
                session.Fail(TransferFailureCodes.TransferTimeout, CoreText.TransferExpired);
            }
        }
        catch (OperationCanceledException) when (_lifetime.IsCancellationRequested)
        {
            // Incoming request publication ended with node shutdown.
        }
    }

    private static FileDto ToFileDto(string id, SendItem item, long length, string? sha256, bool includeTextPreview)
    {
        FileMetadataDto? metadata = null;
        if (item is SendFileItem file)
        {
            var info = new FileInfo(file.Path);
            metadata = new() { Modified = info.LastWriteTimeUtc.ToString("O"), Accessed = info.LastAccessTimeUtc.ToString("O") };
        }
        return new()
        {
            Id = id,
            FileName = item.FileName,
            Size = length,
            FileType = item.ContentType,
            Sha256 = sha256,
            Preview = includeTextPreview && item is SendTextItem text ? text.Text : null,
            Metadata = metadata
        };
    }

    private static async Task<string> ComputeSha256Async(SendItem item, CancellationToken cancellationToken)
    {
        await using var stream = await item.OpenReadAsync(cancellationToken).ConfigureAwait(false);
        var hash = await SHA256.HashDataAsync(stream, cancellationToken).ConfigureAwait(false);
        return Convert.ToHexString(hash).ToLowerInvariant();
    }

    private static bool MatchesSha256(byte[] actual, string expected)
    {
        try
        {
            byte[] parsed;
            if (expected.Length == 64)
                parsed = Convert.FromHexString(expected);
            else
                parsed = Convert.FromBase64String(expected);
            return parsed.Length == actual.Length && CryptographicOperations.FixedTimeEquals(actual, parsed);
        }
        catch (FormatException) { return false; }
    }

    private static string ClassifyFailure(Exception exception, string fallback)
    {
        for (var current = exception; current is not null; current = current.InnerException!)
        {
            if (current is PeerIdentityException) return TransferFailureCodes.PeerIdentity;
            if (current is PeerBusyException) return TransferFailureCodes.PeerBusy;
            if (current is TransferDeclinedException) return TransferFailureCodes.Declined;
            if (current is IOException) return TransferFailureCodes.SourceIo;
        }
        return fallback;
    }

    private async Task TryCancelRemoteAsync(DeviceEndpoint endpoint, string fingerprint, string sessionId)
    {
        using var timeout = new CancellationTokenSource(_options.CancelRequestTimeout);
        try { await _client!.CancelAsync(endpoint, fingerprint, sessionId, timeout.Token).ConfigureAwait(false); }
        catch (Exception exception) { _logger.LogDebug(exception, "Could not cancel remote session {SessionId}", sessionId); }
    }

    private Task NotifyIncomingSenderAsync(IncomingSession session)
    {
        session.RequestCancellation();
        var endpoint = session.PublicRequest.Sender.Endpoints.FirstOrDefault();
        return session.CanCancelSender && endpoint is not null
            ? TryCancelRemoteAsync(endpoint, session.PublicRequest.Sender.Fingerprint, session.SessionId)
            : Task.CompletedTask;
    }

    private static async Task CancelIncomingSessionAsync(IncomingSession session)
    {
        session.RequestCancellation();
        try { await session.Cancellation.CancelAsync().ConfigureAwait(false); }
        // The peer can acknowledge cancellation by calling back before our
        // notification returns. Completion then releases/disposes this session.
        catch (ObjectDisposedException) when (session.Completion.Task.IsCompleted) { }
        session.Cancel();
    }

    private async Task MaintainAsync(CancellationToken cancellationToken)
    {
        using var timer = new PeriodicTimer(_options.AnnouncementInterval);
        try
        {
            while (await timer.WaitForNextTickAsync(cancellationToken).ConfigureAwait(false))
            {
                try
                {
                    if (_discovery is not null)
                    {
                        await _discovery.RefreshInterfacesAsync(force: false, cancellationToken).ConfigureAwait(false);
                        await _discovery.AnnounceAsync(cancellationToken).ConfigureAwait(false);
                    }
                    _devices.RemoveExpired(DateTimeOffset.UtcNow - _options.DeviceExpiration);
                    // 冷却记录随设备表过期清理一并收缩（同 cutoff：在场设备
                    // 界外的冷却记录无消费方，且过期再现身按无记录口径立即回发）。
                    _registerCooldown.RemoveExpired(DateTimeOffset.UtcNow - _options.DeviceExpiration);
                }
                catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested) { throw; }
                catch (Exception exception) { _logger.LogWarning(exception, "LocalSend maintenance iteration failed"); }
            }
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            // The maintenance loop was cancelled by its owner.
        }
    }

    private void SetState(LocalSendNodeState state, Exception? error = null)
    {
        LocalSendNodeState previous;
        lock (_stateGate)
        {
            previous = _state;
            if (previous == state)
                return;
            _state = state;
        }
        _stateChanges.Publish(new(previous, state, error));
    }

    private void TryDelete(string path)
    {
        try { if (File.Exists(path)) File.Delete(path); }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
        {
            _logger.LogDebug(exception, "Could not delete temporary transfer file {Path}", path);
        }
    }

    private static IncomingItem ToIncomingItem(FileDto file) => new(file.Id, file.FileName, file.Size, file.FileType, file.Sha256, file.Preview,
        ParseTimestamp(file.Metadata?.Modified), ParseTimestamp(file.Metadata?.Accessed));

    private static DateTimeOffset? ParseTimestamp(string? value) => DateTimeOffset.TryParse(value, System.Globalization.CultureInfo.InvariantCulture,
        System.Globalization.DateTimeStyles.RoundtripKind, out var parsed) ? parsed : null;

    private static void RestoreTimestamps(string path, FileMetadataDto? metadata)
    {
        if (metadata is null) return;
        if (ParseTimestamp(metadata.Modified) is { } modified) File.SetLastWriteTimeUtc(path, modified.UtcDateTime);
        if (ParseTimestamp(metadata.Accessed) is { } accessed) File.SetLastAccessTimeUtc(path, accessed.UtcDateTime);
    }

    private void PublishWebShare() => _webShareChanges.Publish(GetWebShare());

    private void EnsureStarted()
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (!_started || State != LocalSendNodeState.Running) throw new InvalidOperationException(CoreText.NodeNotRunning);
    }

    /// <summary>Stops the node and releases identities, sockets, channels, and synchronization resources.</summary>
    public async ValueTask DisposeAsync()
    {
        if (_disposed) return;
        await StopAsync().ConfigureAwait(false);
        _disposed = true;
        SetState(LocalSendNodeState.Disposed);
        _stateChanges.Complete();
        _identity?.Dispose();
        _lifetime.Dispose();
        _transferSlots.Dispose();
        _uploadSlots.Dispose();
        _lifecycle.Dispose();
        _webShareServerGate.Dispose();
    }
}
