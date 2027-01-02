using System.Text.Json;
using System.Text.Json.Serialization;
using AirLane.Models;
using LocalSendDotNet;

namespace AirLane.Services.History;

interface IOutgoingHistoryStore
{
    IReadOnlyList<OutgoingHistoryEntry> Entries { get; }

    event Action? Changed;

    void Remove(Guid id);

    void Clear();
}

/// <summary>
/// 发送历史存储（会话级 JSON，形态对齐 <see cref="ReceiveHistoryStore"/>：
/// 原子写+惰性装载+上限 500 固定）。记录点在 UseSendTransfer 终态统一处理
/// （批次与单发主路径同点收账，单发不走 OutgoingBatchRunner 也入史）。
/// </summary>
static class OutgoingHistoryStore
{
    private const int MaxEntries = 500;
    private static readonly string DefaultFilePath = Path.Combine(AppPlatform.DataDirectory, "outgoing-history.json");
    private static string? _filePathOverride;
    private static readonly Lock Gate = new();
    private static IReadOnlyList<OutgoingHistoryEntry>? _entries;

    /// <summary>测试用历史文件重定向（ReceiveHistoryStore.FilePathOverride 同式）：写入即失效条目缓存。</summary>
    internal static string? FilePathOverride
    {
        get => _filePathOverride;
        set
        {
            _filePathOverride = value;
            lock (Gate)
                _entries = null;
        }
    }

    private static string FilePath => _filePathOverride ?? DefaultFilePath;

    public static IOutgoingHistoryStore Source { get; } = new PersistentSource();

    public static event Action? Changed;

    public static IReadOnlyList<OutgoingHistoryEntry> Entries
    {
        get
        {
            lock (Gate)
                return _entries ??= LoadUnlocked();
        }
    }

    /// <summary>
    /// 终态收账：取消不入史；IOException 家族吞掉回 false（历史是收账附账，
    /// 不扰动发送主链）。<paramref name="sourcePaths"/> 是选择层源路径按位表
    /// （与 <paramref name="items"/> 同序，null 位=该项无源路径）：流式项
    /// （文件对话框选入）的补位输入，SendFileItem 的路径权威不受影响。
    /// </summary>
    public static bool TryRecord(
        LocalSendDevice device,
        IReadOnlyList<SendItem> items,
        long totalBytes,
        OutgoingTransferResult result,
        IReadOnlyList<string?>? sourcePaths = null)
    {
        try
        {
            var entry = BuildEntry(device, items, totalBytes, result, sourcePaths);
            if (entry is null)
                return true;
            Mutate(current => (OutgoingHistoryEntry[])[entry, .. current]);
            return true;
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
        {
            AppDiagnostics.Report("Outgoing transfer finished, but send history could not be saved", exception);
            return false;
        }
    }

    /// <summary>
    /// 终态→条目映射（纯函数，单测锚点）：取消终态返回 null（不入史）；
    /// 失败短码与批次全清单同族（pin / pin-rejected / rate-limited /
    /// peer-busy / declined 族（-untrusted / -receiving-off，经
    /// TransferPresentation.DeclineShortCode 单源）/ failed+消息正文）；
    /// 文件集带源路径（重发输入，
    /// <paramref name="sourcePaths"/> 按位补流式项），纯文本会话文件集空、
    /// 正文入 PreviewText。
    /// </summary>
    internal static OutgoingHistoryEntry? BuildEntry(
        LocalSendDevice device,
        IReadOnlyList<SendItem> items,
        long totalBytes,
        OutgoingTransferResult result,
        IReadOnlyList<string?>? sourcePaths = null)
    {
        if (result is OutgoingTransferResult.Cancelled)
            return null;

        var peer = string.IsNullOrWhiteSpace(device.Alias) ? "?" : device.Alias.Trim();
        // 文件集=非文本项：SendFileItem 的源路径权威；流式项（文件对话框选入）
        // 由选择层按位表补位（与 items 同序，短表越界位=null）；无源路径的流
        // 内容项维持 null——可辨认不可重发。文本项走 PreviewText 形态（纯文
        // 本会话文件集空）。
        var files = (OutgoingHistoryFile[])[
            .. items.Select((item, index) => (Item: item, Index: index))
                .Where(static pair => pair.Item is not SendTextItem)
                .Select(pair => new OutgoingHistoryFile(
                    pair.Item.FileName,
                    pair.Item is SendFileItem file
                        ? file.Path
                        : sourcePaths?.ElementAtOrDefault(pair.Index)))];

        // 纯文本会话（单文本项）：正文入 PreviewText（对齐接收侧文本条目形态）；
        // 文件会话无预览。
        var preview = items is [SendTextItem text] ? text.Text : null;

        var (failureCode, failureMessage) = result switch
        {
            OutgoingTransferResult.Completed => ((string?)null, (string?)null),
            OutgoingTransferResult.PinRequired { InvalidPin: true } => ("pin-rejected", (string?)null),
            OutgoingTransferResult.PinRequired => ("pin", (string?)null),
            OutgoingTransferResult.RateLimited => ("rate-limited", (string?)null),
            OutgoingTransferResult.PeerBusy => ("peer-busy", (string?)null),
            OutgoingTransferResult.Declined declined => (AirLane.Services.Transfers.TransferPresentation.DeclineShortCode(declined.Reason), (string?)null),
            OutgoingTransferResult.Failed failed => ("failed", failed.Failure.Message),
            _ => throw new InvalidOperationException($"Unknown outgoing terminal result: {result}."),
        };

        return new OutgoingHistoryEntry(
            Guid.NewGuid(),
            peer,
            device.Fingerprint,
            files,
            totalBytes,
            DateTimeOffset.UtcNow)
        {
            FailureCode = failureCode,
            FailureMessage = failureMessage,
            PreviewText = preview,
        };
    }

    public static void Remove(Guid id) =>
        Mutate(current => (OutgoingHistoryEntry[])[.. current.Where(entry => entry.Id != id)]);

    public static void Clear() => Mutate(_ => []);

    private static void Mutate(Func<IReadOnlyList<OutgoingHistoryEntry>, IReadOnlyList<OutgoingHistoryEntry>> update)
    {
        lock (Gate)
        {
            var next = update(_entries ??= LoadUnlocked());
            if (ReferenceEquals(next, _entries))
                return;
            if (next.Count > MaxEntries)
                next = (OutgoingHistoryEntry[])[.. next.Take(MaxEntries)];
            SaveUnlocked(next);
            _entries = next;
        }

        Changed?.Invoke();
    }

    private static IReadOnlyList<OutgoingHistoryEntry> LoadUnlocked()
    {
        try
        {
            if (!File.Exists(FilePath))
                return [];

            var file = JsonSerializer.Deserialize(
                File.ReadAllText(FilePath),
                OutgoingHistoryJsonContext.Default.OutgoingHistoryJsonFile);
            return file?.ToEntries() ?? [];
        }
        catch (Exception exception) when (exception is JsonException or IOException or UnauthorizedAccessException)
        {
            AppDiagnostics.Report("Could not load send history", exception);
            return [];
        }
    }

    private static void SaveUnlocked(IReadOnlyList<OutgoingHistoryEntry> entries)
    {
        var json = JsonSerializer.Serialize(
            OutgoingHistoryJsonFile.FromEntries(entries),
            OutgoingHistoryJsonContext.Default.OutgoingHistoryJsonFile);
        AtomicFile.WriteAllText(FilePath, json);
    }

    private sealed class PersistentSource : IOutgoingHistoryStore
    {
        IReadOnlyList<OutgoingHistoryEntry> IOutgoingHistoryStore.Entries => OutgoingHistoryStore.Entries;

        event Action? IOutgoingHistoryStore.Changed
        {
            add => OutgoingHistoryStore.Changed += value;
            remove => OutgoingHistoryStore.Changed -= value;
        }

        void IOutgoingHistoryStore.Remove(Guid id) => OutgoingHistoryStore.Remove(id);

        void IOutgoingHistoryStore.Clear() => OutgoingHistoryStore.Clear();
    }
}

sealed class OutgoingHistoryJsonFile
{
    public List<OutgoingHistoryJsonItem>? Items { get; set; }

    public static OutgoingHistoryJsonFile FromEntries(IReadOnlyList<OutgoingHistoryEntry> entries) => new()
    {
        Items =
        [
            .. entries.Select(static entry => new OutgoingHistoryJsonItem
            {
                Id = entry.Id,
                PeerAlias = entry.PeerAlias,
                PeerFingerprint = entry.PeerFingerprint,
                Files =
                [
                    .. entry.Files.Select(static file => new OutgoingHistoryJsonFileItem
                    {
                        FileName = file.FileName,
                        SourcePath = file.SourcePath,
                    })
                ],
                TotalBytes = entry.TotalBytes,
                SentAt = entry.SentAt,
                FailureCode = entry.FailureCode,
                FailureMessage = entry.FailureMessage,
                PreviewText = entry.PreviewText,
            })
        ],
    };

    public IReadOnlyList<OutgoingHistoryEntry> ToEntries()
    {
        if (Items is not { Count: > 0 })
            return [];

        return (OutgoingHistoryEntry[])
        [
            .. Items
                .Where(static item => item.Id != Guid.Empty
                    && (item.Files is { Count: > 0 } || !string.IsNullOrEmpty(item.PreviewText)))
                .Select(static item => new OutgoingHistoryEntry(
                    item.Id,
                    string.IsNullOrWhiteSpace(item.PeerAlias) ? "?" : item.PeerAlias,
                    item.PeerFingerprint ?? string.Empty,
                    item.Files?.Select(static file => new OutgoingHistoryFile(
                        string.IsNullOrWhiteSpace(file.FileName) ? string.Empty : file.FileName,
                        string.IsNullOrWhiteSpace(file.SourcePath) ? null : file.SourcePath)).ToArray() ?? [],
                    item.TotalBytes,
                    item.SentAt == default ? DateTimeOffset.UtcNow : item.SentAt)
                {
                    FailureCode = item.FailureCode,
                    FailureMessage = item.FailureMessage,
                    PreviewText = item.PreviewText,
                })
        ];
    }
}

sealed class OutgoingHistoryJsonItem
{
    public Guid Id { get; set; }
    public string? PeerAlias { get; set; }
    public string? PeerFingerprint { get; set; }
    public List<OutgoingHistoryJsonFileItem>? Files { get; set; }
    public long TotalBytes { get; set; }
    public DateTimeOffset SentAt { get; set; }
    public string? FailureCode { get; set; }
    public string? FailureMessage { get; set; }
    public string? PreviewText { get; set; }
}

sealed class OutgoingHistoryJsonFileItem
{
    public string? FileName { get; set; }
    public string? SourcePath { get; set; }
}

[JsonSourceGenerationOptions(WriteIndented = true, PropertyNameCaseInsensitive = true)]
[JsonSerializable(typeof(OutgoingHistoryJsonFile))]
internal sealed partial class OutgoingHistoryJsonContext : JsonSerializerContext;
