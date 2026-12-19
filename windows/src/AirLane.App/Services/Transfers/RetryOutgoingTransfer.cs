using AirLane.Models;
using LocalSendDotNet;
using Microsoft.UI.Reactor.Localization;

namespace AirLane.Services.Transfers;

/// <summary>共享重发的解析结果：就绪（对端+重建条目）或失败回执（文案已本地化）。</summary>
union OutgoingRetryResolution(OutgoingRetryResolution.Ready, OutgoingRetryResolution.Failed)
{
    public sealed record Ready(LocalSendDevice Device, IReadOnlyList<SelectedSendItem> Items);

    public sealed record Failed(string Reason);
}

/// <summary>
/// 共享重发服务（批次失败明细行与发送历史行两消费共链，输入=持久化源路径
/// 列表+对端指纹）：在线表按指纹解析对端＋源路径重读（size/mime 按文件名
/// 重建 SendItem）。文件缺失守卫对齐 Mac FileSender.swift:285-287 形态——
/// 缺失即失败回执不崩；解析后经调用方的标准发送链提交（PIN 门走页内
/// overlay 契约不变）。
/// </summary>
static class RetryOutgoingTransfer
{
    /// <summary>toast 截断的明细呈现上限（完整清单在发送页汇总区）。</summary>
    public const int ToastDetailLimit = 3;

    public static OutgoingRetryResolution Resolve(
        IReadOnlyList<LocalSendDevice> devices,
        string fingerprint,
        IReadOnlyList<string> sourcePaths,
        IntlAccessor t)
    {
        var device = devices.FirstOrDefault(candidate =>
            string.Equals(candidate.Fingerprint, fingerprint, StringComparison.OrdinalIgnoreCase));
        if (device is null)
            return new OutgoingRetryResolution.Failed(
                t.Message(new("App", "RetryDeviceOffline"), ("device", fingerprint)));

        var paths = sourcePaths.Where(static path => !string.IsNullOrWhiteSpace(path)).ToArray();
        if (paths.Length == 0)
            return new OutgoingRetryResolution.Failed(t.Message(new("App", "RetryNoFiles")));

        // 文件缺失守卫（Mac 形态：缺失即失败回执不崩）：重读前逐路核存在，
        // 首个缺失路径即回执（不部分重放——半批重发比显式失败更易误导）。
        foreach (var path in paths)
        {
            if (!File.Exists(path))
                return new OutgoingRetryResolution.Failed(
                    t.Message(new("App", "RetryFileMissing"), ("path", path)));
        }

        var items = (SelectedSendItem[])
        [
            .. paths.Select(static path => new SelectedSendItem(
                Guid.NewGuid(),
                new SendFileItem(path),
                Path.GetFileName(path),
                new FileInfo(path).Length,
                SelectedSendItemKind.File,
                LocalPath: path))
        ];
        return new OutgoingRetryResolution.Ready(device, items);
    }
}
