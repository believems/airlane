using AirLane.Services.Platform;

namespace AirLane.Services.Transfers;

/// <summary>
/// 入向 watch 的容错重挂壳：订阅循环因非取消异常退出时留痕并重新订阅，避免一次
/// 瞬态故障即令节点永久失聪（Running 却收不到来传）。清洁完成（hub 完结/取消）即返回；
/// 重挂前短暂退避防紧循环。入向接收是关键路径，故独立于兄弟 watch 自愈——兄弟 watch
/// 故障不拖垮入向（Task.WhenAll 各任务独立）。
/// </summary>
internal static class IncomingWatchResilience
{
    private static readonly TimeSpan DefaultRetryDelay = TimeSpan.FromSeconds(1);

    public static async Task RunAsync(
        Func<CancellationToken, Task> watch,
        CancellationToken cancellationToken,
        TimeSpan? retryDelay = null)
    {
        var delay = retryDelay ?? DefaultRetryDelay;
        while (!cancellationToken.IsCancellationRequested)
        {
            try
            {
                await watch(cancellationToken).ConfigureAwait(false);
                return;
            }
            catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
            {
                return;
            }
            catch (Exception exception)
            {
                AppDiagnostics.Report("Incoming transfer watch failed; re-subscribing", exception);
                try
                {
                    await Task.Delay(delay, cancellationToken).ConfigureAwait(false);
                }
                catch (OperationCanceledException)
                {
                    return;
                }
            }
        }
    }
}