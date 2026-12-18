namespace AirLane.Services.Platform;

static class AtomicFile
{
    // MoveFileEx 原子替换的冲突退避：外部读端以不含 FILE_SHARE_DELETE 的共享
    // 持有目标（Win32 错误 32 共享冲突/5 拒绝访问）或目标带 ReadOnly 属性时
    // 替换被拒。短退避重试兜底读端短暂持有的场景；耗尽后以原异常上抛，调用
    // 方按 IO/访问失败口径收敛。50/75/100ms 递增，共 3 次重试。
    private const int MaxMoveAttempts = 4;
    private static readonly int[] MoveRetryDelaysMs = [50, 75, 100];

    public static void WriteAllText(string path, string contents)
    {
        var fullPath = Path.GetFullPath(path);
        Directory.CreateDirectory(Path.GetDirectoryName(fullPath)!);
        // Use the same directory for replacement, and a unique file for each writer.
        var temporaryPath = fullPath + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            File.WriteAllText(temporaryPath, contents);
            MoveWithRetry(temporaryPath, fullPath);
        }
        finally
        {
            try { File.Delete(temporaryPath); }
            catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
            {
                AppDiagnostics.Report("Could not clean up a temporary persistence file", exception);
            }
        }
    }

    private static void MoveWithRetry(string temporaryPath, string fullPath)
    {
        for (var attempt = 1; ; attempt++)
        {
            try
            {
                ClearReadOnly(fullPath);
                File.Move(temporaryPath, fullPath, overwrite: true);
                return;
            }
            catch (Exception exception)
                when (exception is IOException or UnauthorizedAccessException && attempt < MaxMoveAttempts)
            {
                // 诊断契约：携带 Win32 错误码与重试序号（区分 5/32），不含文件内容。
                var win32Error = exception.HResult & 0xFFFF;
                AppDiagnostics.Report(
                    $"Could not replace a file atomically (Win32 error {win32Error}); retrying attempt {attempt} of {MaxMoveAttempts - 1}",
                    exception);
                Thread.Sleep(MoveRetryDelaysMs[attempt - 1]);
            }
        }
    }

    /// <summary>清只读（internal 测试缝：位级掩码语义直测——Move 替换后属性继承自临时文件，端到端无法观测位级差异）。</summary>
    internal static void ClearReadOnly(string fullPath)
    {
        try
        {
            if (File.Exists(fullPath) && (File.GetAttributes(fullPath) & FileAttributes.ReadOnly) != 0)
                // 属性掩码只摘 ReadOnly 位：其余属性位（Hidden/System/Archive 等）
                // 归文件所有者，替换后保持原样（不整卡置 Normal 清光）。
                File.SetAttributes(fullPath, File.GetAttributes(fullPath) & ~FileAttributes.ReadOnly);
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
        {
            // 清只读失败不预判替换失败：照常尝试 Move，失败走共享冲突重试口径。
        }
    }
}
