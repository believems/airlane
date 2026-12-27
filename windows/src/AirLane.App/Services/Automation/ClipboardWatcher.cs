namespace AirLane.Services.Automation;

/// <summary>剪贴板探测抽象：序列号、读文本/图片、写文本/图片。测试注入 fake，生产走 Win32。</summary>
interface IClipboardProbe
{
    /// <summary>全局剪贴板序列号（每次内容变化单调递增，对应 macOS NSPasteboard.changeCount）。</summary>
    uint GetSequenceNumber();

    Task<string?> TryGetTextAsync();

    Task<bool> TrySetTextAsync(string text);

    /// <summary>读取剪贴板图片：优先注册 PNG 格式直取 PNG 字节，回退 CF_DIBV5 解析并转码 PNG；无图片返回 null。</summary>
    Task<byte[]?> TryGetImageAsync();

    /// <summary>把 PNG 字节写入剪贴板（CF_DIBV5 负载 + 附加注册 PNG 格式）；写入失败返回 false。</summary>
    Task<bool> TrySetImageAsync(byte[] png);
}

/// <summary>
/// 剪贴板文本与图片监听（对齐 macOS ClipboardService：3 秒轮询序列号 + 写回抑制 + 去重门）。
/// 序列号抑制是回环防御的核心：接收内容写回剪贴板后记录新序列号，轮询命中该
/// 序列号即吞掉本次变化，A↔B 双向开同步不会互相放大。图片签名＝字节数+内容哈希，
/// 与文本签名同过 <see cref="RecentDeliveryGate"/>。
/// </summary>
sealed class ClipboardWatcher(
    IClipboardProbe probe,
    TimeSpan? pollInterval = null)
{
    private static readonly TimeSpan DefaultPollInterval = TimeSpan.FromSeconds(3);

    private readonly Lock _gate = new();
    private readonly Queue<uint> _suppressedSequences = new();
    private readonly RecentDeliveryGate _deliveryGate = new(TimeSpan.FromSeconds(2), capacity: 32);
    private uint _lastSequence;
    private bool _seeded;

    /// <summary>探测到用户复制的新文本时触发（抑制与去重之后才会到达这里）。</summary>
    public Func<string, Task>? OnNewText { get; set; }

    /// <summary>探测到用户复制的新图片（PNG 字节）时触发（抑制与去重之后才会到达这里）。</summary>
    public Func<byte[], Task>? OnNewImage { get; set; }

    /// <summary>轮询主循环；随 node session 生命周期启动与停止。</summary>
    public async Task RunAsync(CancellationToken cancellationToken)
    {
        var interval = pollInterval ?? DefaultPollInterval;
        // 启动 seeding 同护：剪贴板瞬时不可用不终止 watch（留痕，轮询内自然恢复）。
        try
        {
            SeedSequence();
        }
        catch (Exception exception) when (exception is not OperationCanceledException)
        {
            AppDiagnostics.Report("Clipboard seed failed; continuing", exception);
        }
        while (!cancellationToken.IsCancellationRequested)
        {
            try
            {
                await Task.Delay(interval, cancellationToken).ConfigureAwait(false);
            }
            catch (OperationCanceledException)
            {
                return;
            }

            // 单次探测故障（剪贴板被占用/会话切换等）只留痕并继续轮询，绝不终止
            // 主循环——否则一次异常即令自动同步 watch 永久死亡（同类 OCE-only 缺陷）。
            try
            {
                await CheckOnceAsync().ConfigureAwait(false);
            }
            catch (Exception exception) when (exception is not OperationCanceledException)
            {
                AppDiagnostics.Report("Clipboard poll failed; continuing", exception);
            }
        }
    }

    /// <summary>单次探测；返回是否触发了 OnNewText / OnNewImage（测试直接驱动）。</summary>
    public async Task<bool> CheckOnceAsync()
    {
        lock (_gate)
        {
            var sequence = probe.GetSequenceNumber();
            if (sequence == _lastSequence)
                return false;
            _lastSequence = sequence;

            if (_suppressedSequences.Contains(sequence))
            {
                // 写回引发的本次变化：吞掉并移除（对齐 macOS removeAll 语义，序列号只增不重置）。
                var remaining = _suppressedSequences.Where(suppressed => suppressed != sequence).ToArray();
                _suppressedSequences.Clear();
                foreach (var suppressed in remaining)
                    _suppressedSequences.Enqueue(suppressed);
                return false;
            }
        }

        // 先文本后图片：文本与图片不会同时存在（写板互斥），文本命中即短路。
        var text = await probe.TryGetTextAsync().ConfigureAwait(false);
        if (!string.IsNullOrWhiteSpace(text?.Trim()))
            return await TryDeliverAsync(
                $"text:{text.Length}:{text.GetHashCode(StringComparison.Ordinal)}",
                () => OnNewText is { } handler ? handler(text) : Task.CompletedTask).ConfigureAwait(false);

        var image = await probe.TryGetImageAsync().ConfigureAwait(false);
        if (image is { Length: > 0 })
            return await TryDeliverAsync(
                $"image:{image.Length}:{HashCodeImage(image)}",
                () => OnNewImage is { } handler ? handler(image) : Task.CompletedTask).ConfigureAwait(false);

        return false;

        static int HashCodeImage(byte[] image)
        {
            var hash = new HashCode();
            hash.AddBytes(image);
            return hash.ToHashCode();
        }
    }

    private async Task<bool> TryDeliverAsync(string signature, Func<Task> deliver)
    {
        lock (_gate)
        {
            if (!_deliveryGate.ShouldDeliver(signature))
                return false;
        }

        await deliver().ConfigureAwait(false);
        return true;
    }

    /// <summary>
    /// 接收侧文本写回（I1 回环抑制）：写入剪贴板并记录新序列号，使下一次轮询
    /// 把该变化视为抑制项而不是新内容。watcher 未运行时仍会写板（无监听即无回环）。
    /// </summary>
    public async Task<bool> WriteBackAsync(string text)
    {
        if (string.IsNullOrWhiteSpace(text))
            return false;

        if (!await probe.TrySetTextAsync(text).ConfigureAwait(false))
            return false;

        RecordSuppressedSequence();
        return true;
    }

    /// <summary>接收侧图片写回（PNG 负载）：写板 + 序列号抑制，与文本共用抑制队列。</summary>
    public async Task<bool> WriteBackImageAsync(byte[] png)
    {
        if (png.Length == 0)
            return false;

        if (!await probe.TrySetImageAsync(png).ConfigureAwait(false))
            return false;

        RecordSuppressedSequence();
        return true;
    }

    private void RecordSuppressedSequence()
    {
        lock (_gate)
        {
            var sequence = probe.GetSequenceNumber();
            _suppressedSequences.Enqueue(sequence);
            if (_suppressedSequences.Count > 8)
                _suppressedSequences.Dequeue();
            _lastSequence = sequence;
        }
    }

    private void SeedSequence()
    {
        lock (_gate)
        {
            if (_seeded)
                return;
            _lastSequence = probe.GetSequenceNumber();
            _seeded = true;
        }
    }
}
