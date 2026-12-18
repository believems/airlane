using AirLane.Models;
using LocalSendDotNet;
using Microsoft.UI.Reactor.Localization;

namespace AirLane.Services.Transfers;

/// <summary>
/// 多文件会话内逐文件剪贴板文本判据交付（对齐 macOS HTTPTransferServer.finalize
/// ReceiverSession 逐文件短路：isClipboardPayload 纯三元组命中即 triggerText
/// Received 写回剪贴板＋删暂存不落盘；Mac 无图片短路——图片判据项与纯普通
/// 文件同路，按普通文件落盘入史不写回）：判据命中的完成项按 ItemId 排序逐一
/// 写回（后写覆盖前写，末次命中承载剪贴板同步单发恰一条，经
/// <see cref="ClipboardTextReceiveFlow"/> 同源编排）；命中项写回后删源文件
/// （不落盘，与写回成败解耦），落盘视图剔除命中项（接收历史与通用完成面
/// 共用，全判据会话不出现零项完成面）。改名项（overlay TargetFileNames）
/// 按最终文件名复核不入判据——用户改名即按文件落盘保留。纯普通文件会话
/// 零命中零动作。
/// </summary>
static class MultiFileClipboardReceiveFlow
{
    /// <summary>判据命中的完成项：ItemId 关联请求项，SavedPath 为接收侧落点。</summary>
    internal sealed record ClipboardFormMatch(string ItemId, string? SavedPath);

    /// <summary>
    /// 逐文件判据匹配：完成项按 ItemId 关联请求项，以协议声明三元组（文件名
    /// +MIME+大小）命中剪贴板文本负载判据（<see cref="ClipboardPayloadRules"/>，
    /// 与单文件会话判据同源）；改名项（targetFileNames 命中）以最终文件名复核
    /// 不入判据（改名=按文件落盘保留，与单文件改名行为一致）；图片判据项不
    /// 命中（Mac 无图片短路，按普通文件落盘入史）。入列按 ItemId 排序（对齐
    /// Mac finalizeReceiverSession 的 session.files.keys.sorted() 遍历序：末次
    /// 命中承载单发与最终剪贴板内容，排序保证确定性）。
    /// </summary>
    internal static IReadOnlyList<ClipboardFormMatch> MatchForms(
        IReadOnlyList<IncomingItem> offered,
        IReadOnlyList<TransferredContentItem> completed,
        IReadOnlyDictionary<string, string>? targetFileNames = null)
    {
        List<ClipboardFormMatch>? matches = null;
        foreach (var item in completed)
        {
            var payload = offered.FirstOrDefault(offeredItem =>
                StringComparer.Ordinal.Equals(offeredItem.Id, item.ItemId));
            if (payload is null)
                continue;
            if (targetFileNames is not null && targetFileNames.ContainsKey(payload.Id))
                continue;
            if (ClipboardPayloadRules.IsClipboardTextPayload(payload.FileName, payload.ContentType, payload.Size))
                (matches ??= []).Add(new ClipboardFormMatch(item.ItemId, item.SavedPath));
        }

        return matches is null
            ? []
            : (ClipboardFormMatch[])[.. matches.OrderBy(static match => match.ItemId, StringComparer.Ordinal)];
    }

    /// <summary>
    /// 落盘视图：剔除判据命中项（写回后不落盘，Mac 短路删暂存同口径）；图片
    /// 判据项与改名项不在命中集（按普通文件落盘）。零命中返回原列表（恒等）。
    /// </summary>
    internal static IReadOnlyList<TransferredContentItem> PersistedView(
        IReadOnlyList<TransferredContentItem> completed,
        IReadOnlyList<ClipboardFormMatch> matches)
    {
        if (matches.Count == 0)
            return completed;
        var matchedIds = matches
            .Select(static match => match.ItemId)
            .ToHashSet(StringComparer.Ordinal);
        return (TransferredContentItem[])[.. completed.Where(item => !matchedIds.Contains(item.ItemId))];
    }

    /// <summary>
    /// 会话级交付：逐命中项写回剪贴板（后写覆盖前写）＋末次命中承载剪贴板
    /// 同步单发（恰一条，先前命中经无操作通知出口吸收，写回照常）；命中项
    /// 写回后删源文件。写回与通知以委托注入（测试 fake）：通知出口必传（无
    /// 兜底默认，漏注入=编译失败），写回出口可选（写回本身不受门控影响）。
    /// </summary>
    internal static async Task DeliverAsync(
        IReadOnlyList<ClipboardFormMatch> matches,
        string senderAlias,
        Func<IntlAccessor> getIntl,
        Action<string, string, string> notify,
        Func<string, Task>? writeText = null)
    {
        for (var i = 0; i < matches.Count; i++)
        {
            var match = matches[i];
            var show = i == matches.Count - 1 ? notify : NoNotification;
            var text = await TryReadTextAsync(match.SavedPath).ConfigureAwait(false);
            if (text is not null)
                await ClipboardTextReceiveFlow.DeliverAsync(
                    text,
                    senderAlias,
                    getIntl,
                    show,
                    writeText).ConfigureAwait(false);
            // 判据项不落盘：删源文件与写回成败解耦（Mac 短路删暂存同口径）。
            TryDeleteSource(match.SavedPath);
        }
    }

    /// <summary>删源文件（单文件剪贴板文本路径共用）：失败留痕不抛出，与写回成败解耦。</summary>
    internal static void TryDeleteSource(string? path)
    {
        try
        {
            if (path is not null)
                File.Delete(path);
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
        {
            AppDiagnostics.Report("Could not remove a received clipboard text payload from disk", exception);
        }
    }

    private static readonly Action<string, string, string> NoNotification = static (_, _, _) => { };

    private static async Task<string?> TryReadTextAsync(string? path)
    {
        try
        {
            return path is null ? null : await File.ReadAllTextAsync(path).ConfigureAwait(false);
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
        {
            AppDiagnostics.Report("Could not read a received clipboard text payload", exception);
            return null;
        }
    }
}
