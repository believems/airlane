using System.Collections.Concurrent;
using System.Text.Json;
using Microsoft.Extensions.Logging;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Reactor;
using Microsoft.Windows.AppLifecycle;
using Windows.ApplicationModel.Activation;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;

namespace AirLane.Services.Activation;

static class ShareTargetActivationBroker
{
    private const string InstanceKey = AppIntegrationIds.PrimaryInstanceKey;
    private const string PrimaryGateName = AppIntegrationIds.PrimaryInstanceMutex;
    private const string ActivationSignalName = AppIntegrationIds.ActivationCommandEvent;
    private const string WindowRestoreSignalName = AppIntegrationIds.WindowRestoreEvent;
    private const string ActivationCommandFilePattern = "activation-command-*.txt";
    private const string LegacyActivationCommandFileName = "activation-command.txt";
    private const string IngestedEventName = AppIntegrationIds.ShareIngestedEvent;
    private const string ShareEventName = AppIntegrationIds.ExplorerShareEvent;
    private static readonly ConcurrentQueue<ShareTargetPayload> PendingPayloads = new();

    private static readonly EventWaitHandle Ingested = new(
        initialState: true,
        mode: EventResetMode.ManualReset,
        name: IngestedEventName);

    private static readonly Lock ExplorerShareGate = new();
    private static FileSystemWatcher? _explorerShareWatcher;
    private static EventWaitHandle? _explorerShareEvent;
    private static RegisteredWaitHandle? _explorerShareWait;

    private static readonly Lock ActivationGate = new();
    private static Mutex? _primaryGate;
    private static EventWaitHandle? _activationSignal;
    private static RegisteredWaitHandle? _activationWait;
    private static EventWaitHandle? _windowRestoreSignal;
    private static RegisteredWaitHandle? _windowRestoreWait;
    private static int _pendingWindowRestore;

    public static event EventHandler? ActivationReceived;

    public static bool HasPendingActivations => !PendingPayloads.IsEmpty;

    /// <summary>
    /// 记录一次「激活本应用」请求：由不带 URI/命令可重放的启动激活发起
    /// （对已运行实例的裸二次启动）。由壳层激活排水（UseShellActivations）
    /// 恰好消费一次，还原并前置主窗。
    /// </summary>
    public static void RequestWindowRestore() => Volatile.Write(ref _pendingWindowRestore, 1);

    internal static bool TryConsumeWindowRestore() => Interlocked.Exchange(ref _pendingWindowRestore, 0) == 1;

    public static async Task<bool> RedirectToPrimaryInstanceAsync(Action? beforePrimaryActivationRead = null)
    {
        if (!AppPlatform.HasPackageIdentity())
        {
            // Unpackaged builds cannot rely on AppInstance redirection, so a
            // named mutex elects the primary instance: every later launch
            // forwards its arguments to the primary and exits instead of
            // starting a second instance.
            if (!TryBecomePrimaryInstance())
            {
                ForwardActivationToPrimary();
                return true;
            }

            StartActivationForwardWatch();
            beforePrimaryActivationRead?.Invoke();
            // Unpackaged builds do not register the protocol with Windows, but
            // can still accept a URI explicitly supplied as a launch argument.
            var arguments = Environment.GetCommandLineArgs();
            if (arguments.Length == 2) AppDeepLinks.TryHandle(arguments[1]);
            DrainExplorerShare();
            StartExplorerShareWatch();
            return false;
        }

        var current = AppInstance.GetCurrent();
        var primary = AppInstance.FindOrRegisterForKey(InstanceKey);
        if (!primary.IsCurrent)
        {
            Ingested.Reset();
            await primary.RedirectActivationToAsync(current.GetActivatedEventArgs());
            Ingested.WaitOne(TimeSpan.FromSeconds(15));
            return true;
        }

        primary.Activated += OnActivated;
        beforePrimaryActivationRead?.Invoke();
        await IngestAsync(current.GetActivatedEventArgs()).ConfigureAwait(true);
        StartExplorerShareWatch();
        return false;
    }

    public static bool TryDequeue(out ShareTargetPayload? payload) =>
        PendingPayloads.TryDequeue(out payload);

    public static void StopExplorerShareWatch()
    {
        _explorerShareWait?.Unregister(null);
        _explorerShareWait = null;
        _explorerShareWatcher?.Dispose();
        _explorerShareWatcher = null;
        _explorerShareEvent?.Dispose();
        _explorerShareEvent = null;
    }

    public static void StopActivationForwardWatch()
    {
        _activationWait?.Unregister(null);
        _activationWait = null;
        _activationSignal?.Dispose();
        _activationSignal = null;
        _windowRestoreWait?.Unregister(null);
        _windowRestoreWait = null;
        _windowRestoreSignal?.Dispose();
        _windowRestoreSignal = null;
        _primaryGate?.Dispose();
        _primaryGate = null;
    }

    private static bool TryBecomePrimaryInstance()
    {
        _primaryGate = new Mutex(initiallyOwned: false, PrimaryGateName, out var createdNew);
        try
        {
            if (createdNew)
            {
                // A freshly created mutex is unowned; take it before any other
                // launch can observe the gate as free.
                _primaryGate.WaitOne();
                return true;
            }

            return _primaryGate.WaitOne(TimeSpan.Zero);
        }
        catch (AbandonedMutexException)
        {
            // The previous primary is gone; this launch inherits the gate.
            return true;
        }
    }

    private static void ForwardActivationToPrimary()
    {
        try
        {
            var arguments = Environment.GetCommandLineArgs().Skip(1).ToList();
            if (arguments.Count > 0)
            {
                Directory.CreateDirectory(AppPlatform.DataDirectory);
                // One argument per line keeps each entry verbatim for the
                // primary to replay through the deep-link parser. The name is
                // unique per forwarding instance (pid plus a random suffix),
                // so concurrent forwards cannot overwrite each other. The
                // payload first lands in a .tmp sibling that the primary's
                // pattern scan never matches, so a half-written file is never
                // observed; the rename makes the command visible atomically,
                // and overwrite absorbs the vanishingly unlikely name clash.
                var commandBase =
                    $"activation-command-{Environment.ProcessId}-{Guid.NewGuid().ToString("N")[..8]}";
                var stagingPath = Path.Combine(AppPlatform.DataDirectory, $"{commandBase}.tmp");
                var commandPath = Path.Combine(AppPlatform.DataDirectory, $"{commandBase}.txt");
                File.WriteAllLines(stagingPath, arguments);
                File.Move(stagingPath, commandPath, overwrite: true);

                using (var signal = new EventWaitHandle(false, EventResetMode.AutoReset, ActivationSignalName))
                    signal.Set();
            }
            else
            {
                // A bare relaunch has no arguments to replay: the activation
                // means "bring the running app to the front". A dedicated
                // named event carries that signal across the process
                // boundary; the primary's watcher turns it into a window
                // restore request.
                using (var restore = new EventWaitHandle(false, EventResetMode.AutoReset, WindowRestoreSignalName))
                    restore.Set();
            }
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
        {
            WriteDiagnostic("Could not forward the launch arguments to the primary instance.", exception);
        }
        finally
        {
            _primaryGate?.Dispose();
            _primaryGate = null;
        }
    }

    private static void StartActivationForwardWatch()
    {
        if (_activationSignal is not null)
            return;

        _activationSignal = new EventWaitHandle(false, EventResetMode.AutoReset, ActivationSignalName);
        _activationWait = ThreadPool.RegisterWaitForSingleObject(
            _activationSignal,
            static (_, _) => DrainActivationCommands(),
            null,
            -1,
            executeOnlyOnce: false);
        _windowRestoreSignal = new EventWaitHandle(false, EventResetMode.AutoReset, WindowRestoreSignalName);
        _windowRestoreWait = ThreadPool.RegisterWaitForSingleObject(
            _windowRestoreSignal,
            static (_, _) =>
            {
                // A bare relaunch of this already-running instance asked to
                // activate the app: record the restore request and route it
                // to the shell activation drain, which restores the window.
                RequestWindowRestore();
                ActivationReceived?.Invoke(null, EventArgs.Empty);
            },
            null,
            -1,
            executeOnlyOnce: false);
        // Draining only after the wait is armed closes the startup race: a
        // command file written from here on is either already on disk when
        // this drain enumerates the directory, or its signal finds the event
        // alive and the wait armed, so the callback's drain consumes it.
        DrainActivationCommands();
    }

    private static void DrainActivationCommands()
    {
        lock (ActivationGate)
        {
            try
            {
                if (!Directory.Exists(AppPlatform.DataDirectory))
                    return;

                // Every forwarding instance writes its own uniquely named
                // command file; draining all matches in file-system order
                // consumes each forwarded activation exactly once.
                foreach (var path in Directory.GetFiles(AppPlatform.DataDirectory, ActivationCommandFilePattern))
                    ConsumeActivationCommandFile(path);

                // The pre-migration forwarding design wrote a single
                // fixed-name command file; the per-instance pattern above
                // never matches it, and no deployment still relies on that
                // old format, so any leftover is removed rather than
                // replayed.
                try
                {
                    File.Delete(Path.Combine(AppPlatform.DataDirectory, LegacyActivationCommandFileName));
                }
                catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
                {
                    WriteDiagnostic("Could not remove the legacy activation command file.", exception);
                }
            }
            catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
            {
                WriteDiagnostic("Could not enumerate the forwarded launch argument files.", exception);
            }
        }
    }

    private static void ConsumeActivationCommandFile(string path)
    {
        var arguments = Array.Empty<string>();
        try
        {
            arguments = File.ReadAllLines(path);
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException
                                              or ArgumentException)
        {
            WriteDiagnostic($"Could not read the forwarded launch arguments in '{path}'.", exception);
        }
        finally
        {
            // Remove the file even when its content is unreadable so a
            // crashed forwarding instance cannot leave orphans behind.
            try
            {
                File.Delete(path);
            }
            catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
            {
                WriteDiagnostic($"Could not remove the consumed launch argument file '{path}'.", exception);
            }
        }

        foreach (var argument in arguments)
            if (argument.Length > 0)
                AppDeepLinks.TryHandle(argument);
    }

    private static void OnActivated(object? sender, AppActivationArguments activation) =>
        _ = IngestAsync(activation);

    private static async Task IngestAsync(AppActivationArguments? activation)
    {
        try
        {
            switch (activation?.Kind)
            {
                case ExtendedActivationKind.Launch
                    when activation.Data is ILaunchActivatedEventArgs launchArgs:
                    AppCommandActivation.EnqueueLaunch(launchArgs.Arguments);
                    break;

                case ExtendedActivationKind.Protocol
                    when activation.Data is IProtocolActivatedEventArgs protocolArgs:
                    AppDeepLinks.TryHandle(protocolArgs.Uri.AbsoluteUri);
                    break;

                // AppActivationArguments.Data exposes the activation *interface*, not
                // necessarily the projected runtime class. The class check happens to
                // work in JIT builds, but can fail after Native AOT trimming because the
                // inspectable is materialized directly as the WinRT interface.
                case ExtendedActivationKind.ShareTarget
                    when activation.Data is IShareTargetActivatedEventArgs shareArgs:
                {
                    var payload = await CaptureSharePayloadAsync(shareArgs).ConfigureAwait(false);
                    if (payload is not null)
                        PendingPayloads.Enqueue(payload);
                    break;
                }
                case ExtendedActivationKind.ShareTarget:
                    WriteDiagnostic(
                        $"Share activation data did not expose {nameof(IShareTargetActivatedEventArgs)} " +
                        $"(runtime type: {activation.Data?.GetType().FullName ?? "<null>"}).");
                    break;
            }
        }
        catch (Exception exception)
        {
            WriteDiagnostic("Failed to ingest a share activation.", exception);
        }
        finally
        {
            DrainExplorerShare();
            try
            {
                Ingested.Set();
            }
            catch (ObjectDisposedException exception)
            {
                WriteDiagnostic("Share activation completion signal was already disposed.", exception);
            }

            ActivationReceived?.Invoke(null, EventArgs.Empty);
        }
    }

    private static void StartExplorerShareWatch()
    {
        if (_explorerShareWatcher is not null)
            return;

        var directory = AppPlatform.ExplorerShareDirectory;
        DrainExplorerShare();
        var watcher = new FileSystemWatcher(directory)
        {
            Filters = { "*.txt", "*.json" },
            NotifyFilter = NotifyFilters.FileName | NotifyFilters.LastWrite | NotifyFilters.CreationTime,
            EnableRaisingEvents = true,
        };
        watcher.Created += (_, _) => DrainExplorerShare();
        watcher.Changed += (_, _) => DrainExplorerShare();
        watcher.Renamed += (_, _) => DrainExplorerShare();
        _explorerShareWatcher = watcher;

        _explorerShareEvent = new EventWaitHandle(false, EventResetMode.AutoReset, ShareEventName);
        _explorerShareWait = ThreadPool.RegisterWaitForSingleObject(
            _explorerShareEvent,
            static (_, _) => DrainExplorerShare(),
            null,
            -1,
            executeOnlyOnce: false);
    }

    private static void DrainExplorerShare()
    {
        var directory = AppPlatform.ExplorerShareDirectory;
        if (!Directory.Exists(directory))
            return;

        var ingested = false;
        lock (ExplorerShareGate)
        {
            foreach (var file in Directory.GetFiles(directory)
                         .Where(file => Path.GetExtension(file) is ".txt" or ".json")
                         .OrderBy(File.GetCreationTimeUtc))
            {
                try
                {
                    string[] paths;
                    string? fingerprint = null;
                    try
                    {
                        if (Path.GetExtension(file) == ".json")
                        {
                            using var document = JsonDocument.Parse(File.ReadAllText(file));
                            var root = document.RootElement;
                            if (root.TryGetProperty("Fingerprint", out var target)
                                && target.ValueKind == JsonValueKind.String)
                                fingerprint = target.GetString();
                            paths =
                            [
                                .. root.GetProperty("Paths").EnumerateArray()
                                    .Where(value => value.ValueKind == JsonValueKind.String)
                                    .Select(value => value.GetString()!)
                                    .Where(path => !string.IsNullOrWhiteSpace(path) && Path.Exists(path))
                                    .Distinct(StringComparer.OrdinalIgnoreCase)
                            ];
                        }
                        else
                        {
                            paths =
                            [
                                .. File.ReadAllLines(file).Select(path => path.Trim())
                                    .Where(path => path.Length > 0 && Path.Exists(path))
                            ];
                        }
                    }
                    catch (IOException)
                    {
                        continue;
                    }

                    File.Delete(file);
                    if (paths.Length == 0)
                        continue;

                    var items = paths
                        .Select(static path => (ShareTargetItem)new ShareTargetItem.FileSystem(
                            path,
                            Directory.Exists(path)))
                        .ToArray();
                    PendingPayloads.Enqueue(new ShareTargetPayload(Guid.NewGuid(), items, fingerprint));
                    ingested = true;
                }
                catch (Exception exception) when (exception is IOException or UnauthorizedAccessException
                                                      or JsonException or InvalidOperationException
                                                      or KeyNotFoundException)
                {
                    WriteDiagnostic($"Could not ingest explorer share file '{file}'.", exception);
                }
            }
        }

        if (ingested)
            ActivationReceived?.Invoke(null, EventArgs.Empty);
    }

    private static Task<ShareTargetPayload?> CaptureSharePayloadAsync(
        IShareTargetActivatedEventArgs shareArgs)
    {
        var dispatcher = ReactorApp.UIDispatcher;
        if (dispatcher is null || dispatcher.HasThreadAccess)
            return CaptureSharePayloadCoreAsync(shareArgs);

        var completion = new TaskCompletionSource<ShareTargetPayload?>(
            TaskCreationOptions.RunContinuationsAsynchronously);
        if (!dispatcher.TryEnqueue(DispatcherQueuePriority.High, () =>
                _ = CompleteOnDispatcherAsync(shareArgs, completion)))
        {
            return CaptureSharePayloadCoreAsync(shareArgs);
        }

        return completion.Task;
    }

    private static async Task CompleteOnDispatcherAsync(
        IShareTargetActivatedEventArgs shareArgs,
        TaskCompletionSource<ShareTargetPayload?> completion)
    {
        try
        {
            completion.TrySetResult(await CaptureSharePayloadCoreAsync(shareArgs).ConfigureAwait(true));
        }
        catch (Exception exception)
        {
            completion.TrySetException(exception);
        }
    }

    private static async Task<ShareTargetPayload?> CaptureSharePayloadCoreAsync(
        IShareTargetActivatedEventArgs shareArgs)
    {
        var operation = shareArgs.ShareOperation;
        operation.ReportStarted();
        try
        {
            var suggestedContactFingerprint = operation.Contacts
                .Select(static contact => contact.RemoteId)
                .FirstOrDefault(static remoteId => !string.IsNullOrWhiteSpace(remoteId));
            var payload = await ReadShareTargetPayloadAsync(
                    operation.Data,
                    suggestedContactFingerprint)
                .ConfigureAwait(true);
            operation.ReportDataRetrieved();
            operation.ReportCompleted();
            return payload;
        }
        catch (Exception exception)
        {
            try
            {
                operation.ReportError("The shared content could not be read.");
            }
            catch (Exception reportException)
            {
                WriteDiagnostic("Could not report a share-target error to Windows.", reportException);
            }

            WriteDiagnostic("Could not capture shared content.", exception);
            throw;
        }
    }

    private static async Task<ShareTargetPayload> ReadShareTargetPayloadAsync(
        DataPackageView data,
        string? suggestedContactFingerprint)
    {
        var items = new List<ShareTargetItem>();
        if (data.Contains(StandardDataFormats.StorageItems))
        {
            var storageItems = await data.GetStorageItemsAsync();
            foreach (var storageItem in storageItems)
            {
                if (string.IsNullOrWhiteSpace(storageItem.Path))
                    continue;

                items.Add(new ShareTargetItem.FileSystem(
                    storageItem.Path,
                    storageItem is StorageFolder));
            }
        }
        else if (data.Contains(StandardDataFormats.WebLink))
        {
            var link = await data.GetWebLinkAsync();
            items.Add(new ShareTargetItem.Text(link.ToString(), "shared-link.txt"));
        }
        else if (data.Contains(StandardDataFormats.Text))
        {
            var text = await data.GetTextAsync();
            if (!string.IsNullOrWhiteSpace(text))
                items.Add(new ShareTargetItem.Text(text, "shared-text.txt"));
        }

        if (items.Count == 0)
            throw new InvalidDataException("The share did not contain accessible files or text.");

        return new ShareTargetPayload(Guid.NewGuid(), items, suggestedContactFingerprint);
    }

    private static void WriteDiagnostic(string message, Exception? exception = null)
    {
        AppDiagnostics.Write(
            exception is null ? LogLevel.Information : LogLevel.Warning,
            "share-target",
            message,
            exception);
    }
}
