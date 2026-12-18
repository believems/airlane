namespace AirLane.Services.Settings;

// Coordinates settings changes with OS integration; the store only persists data.
static class AppSettingsService
{
    private static readonly Lock Gate = new();

    public static void Save(AppSettings settings)
    {
        lock (Gate)
        {
            var previous = AppSettingsStore.Load();
            var updateSendTo = previous.ShowInSendToMenu != settings.ShowInSendToMenu;
            if (updateSendTo)
                WindowsSendTo.SetEnabled(settings.ShowInSendToMenu);

            try
            {
                AppSettingsStore.Save(settings);
            }
            catch
            {
                if (!updateSendTo) throw;
                try { WindowsSendTo.SetEnabled(previous.ShowInSendToMenu); }
                catch (Exception exception)
                {
                    AppDiagnostics.Report("Could not restore the Send To shortcut after settings save failed",
                        exception);
                }

                throw;
            }

            // 开关即时生效（含本次保存的关闭动作本身不再落操作日志）；
            // 变更留痕只记键名不记值（值面含设备名等用户内容）。
            AppDiagnostics.SetOperationLogEnabled(settings.OperationLogEnabled);
            LogSettingsChanged(previous, settings);
        }
    }

    private static void LogSettingsChanged(AppSettings previous, AppSettings next)
    {
        if (previous.Equals(next))
            return;

        var changed = new List<string>();
        foreach (var property in typeof(AppSettings).GetProperties())
        {
            if (!Equals(property.GetValue(previous), property.GetValue(next)))
                changed.Add(property.Name);
        }
        if (changed.Count > 0)
            AppDiagnostics.LogOperation($"Settings changed: {string.Join(", ", changed)}");
    }

    // Executable paths can change between launches, even when the preference did not.
    public static void SynchronizeSendTo()
    {
        lock (Gate)
        {
            if (!AppPlatform.HasPackageIdentity())
                WindowsSendTo.SetEnabled(AppSettingsStore.Load().ShowInSendToMenu);
        }
    }
}
