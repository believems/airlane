using System.Diagnostics;
using System.Numerics;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.UI.Composition;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Reactor;
using Microsoft.UI.Reactor.Core;
using Microsoft.UI.Xaml.Hosting;
using Windows.UI.ViewManagement;

namespace AirLane.Windowing;

static partial class TrayFlyoutHost
{
    public static readonly WindowKey Key = WindowKey.Of("tray-flyout");

    private const uint SwpNoSize = 0x0001;
    private const uint SwpNoZOrder = 0x0004;
    private const uint SwpNoActivate = 0x0010;
    private const uint SwpNoOwnerZOrder = 0x0200;
    private const double AnimationOffsetDip = 20;
    private static readonly TimeSpan ShowAnimationDuration = TimeSpan.FromMilliseconds(300);
    private static readonly TimeSpan HideAnimationDuration = TimeSpan.FromMilliseconds(300);

    private static DateTime _hiddenUtc;
    private static DateTime _shownUtc;
    private static DispatcherQueueTimer? _pendingShowAnimation;
    // HWND 滑行动画的代际号：新动画（再开/收起）即刻取代在飞旧动画，
    // 旧循环下一帧自退，杜绝两条循环并发抢挪同一窗口。
    private static long _windowAnimationEpoch;

    // 发送保持开状态机（发送激活期抑制失焦收起；显式收起置 latch；终态释放
    // 尊重 IsPinned）：出站激活沿由 TrayFlyoutStore 重发布驱动（AppShell 进度
    // 流连续重发布，沿判在状态机内）。
    private static readonly Services.Tray.TrayFlyoutSendHoldState SendHold = new();

    static TrayFlyoutHost() => Services.Tray.TrayFlyoutStore.Changed += OnStoreChanged;

    private static void OnStoreChanged()
    {
        var outgoing = Services.Tray.TrayFlyoutStore.Snapshot.Outgoing;
        // 出站激活=非终态在途（Pending/AwaitingPin；null=无会话、Finished=终态）。
        SendHold.OnOutgoingChanged(outgoing is not null && outgoing is not OutgoingTransferViewState.Finished);
    }

    public static bool IsOpen => TryFind() is { IsVisible: true };

    public static bool IsPinned { get; private set; }

    public static void SetPinned(bool pinned) => IsPinned = pinned;

    public static void Toggle()
    {
        if (TryFind() is { } existing)
        {
            if (existing.IsVisible)
            {
                Dismiss(existing);
                return;
            }

            if (DateTime.UtcNow - _hiddenUtc < TimeSpan.FromMilliseconds(400))
                return;

            Show(existing);
            return;
        }

        if (DateTime.UtcNow - _hiddenUtc < TimeSpan.FromMilliseconds(400))
            return;

        Open();
    }

    public static void Dismiss()
    {
        if (TryFind() is { IsVisible: true } window)
            Dismiss(window);
    }

    public static void Close()
    {
        StopPendingShowAnimation();
        IsPinned = false;
        TryFind()?.Close();
    }

    public static void Open()
    {
        if (TryFind() is { } existing)
        {
            Show(existing);
            return;
        }

        var (x, y) = InitialPosition();
        var animate = AnimationsEnabled();
        var window = ReactorApp.OpenWindow(
            new WindowSpec
            {
                Title = AppPlatform.DisplayName,
                Width = AppLayout.TrayFlyoutWidth,
                Height = AppLayout.TrayFlyoutHeight,
                MinWidth = AppLayout.TrayFlyoutWidth,
                MinHeight = 320,
                MaxWidth = AppLayout.TrayFlyoutWidth,
                Style = WindowStyle.None,
                Level = WindowLevel.AlwaysOnTop,
                CornerStyle = WindowCornerStyle.Rounded,
                ResizeMode = WindowResizeMode.NoResize,
                ShowInTaskbar = false,
                ShowInSwitcher = false,
                IsMaximizable = false,
                IsMinimizable = false,
                IsMovableByBackground = false,
                ActivateOnOpen = false,
                StartPosition = WindowStartPosition.Manual,
                ManualPosition = (x, y),
                Key = Key,
                Backdrop = BackdropChoice.Of(BackdropKind.Mica),
                ExtendsContentIntoTitleBar = true,
            },
            static () => new TrayFlyoutRoot());
        window.Deactivated += OnDeactivated;

        window.Closed += (_, _) =>
        {
            StopPendingShowAnimation();
            IsPinned = false;
            _hiddenUtc = DateTime.UtcNow;
            // UAC-off 时窗口级 WM_DROPFILES 兜底随窗口销毁摘除（Dismiss
            // 只是 Hide，subclass 保留供下次 Show 继续用）。
            WmDropFilesTarget.TryDetach(window.NativeWindow);
            TrayFlyoutActivationWatcher.TryDetach(window.NativeWindow);
        };
        // UAC-off（XAML 拖拽面失效）时挂窗口级 WM_DROPFILES 兜底：drop
        // 路由到主壳 sink 入发送列表（主窗隐藏则拉起）。TryAttach 自带
        // 窗口线程调度，托盘线程开 flyout 亦安全。
        if (UacPolicy.NativeDropFallbackActive)
            WmDropFilesTarget.TryAttach(window.NativeWindow);
        // 前台哨：Deactivated 事件对激活转移失明（active 态冻结于 flyout），
        // EVENT_SYSTEM_FOREGROUND 直看补「点外部收起」链；回调复用
        // OnDeactivated 守卫链。
        TrayFlyoutActivationWatcher.TryAttach(
            window.NativeWindow, () => OnDeactivated(window, EventArgs.Empty));
        Show(window, animate);
    }

    // 展示序列的有界重试次数（首次＋一次重试）：原生/合成器瞬态失败（如睡眠
    // 恢复后窗口可见化抛 COMException）不得让浮层无声滞留隐藏态。
    internal const int ShowAttempts = 2;

    private static void Show(ReactorWindow window, bool? animate = null) =>
        RunShowGuarded(
            () => ShowCore(window, animate),
            (exception, attempt) => AppDiagnostics.Report(
                $"Could not show the tray flyout (attempt {attempt} of {ShowAttempts})", exception),
            ShowAttempts,
            BeforeShowRetry);

    private static void ShowCore(ReactorWindow window, bool? animate)
    {
        // 起播戳先行：展示序列中途可能泵入失焦回调（前台哨经调度器派发），
        // 旧戳会让 250ms 守卫失效、面板刚 Show 即被收起——戳必须在任何
        // 窗口可见化之前落位，守卫才覆盖整个展示序列。
        _shownUtc = DateTime.UtcNow;
        StopPendingShowAnimation();
        var shouldAnimate = animate ?? AnimationsEnabled();
        window.Hide();
        PositionAtAnchor(window);
        if (!shouldAnimate || !TryStartShowAnimation(window))
        {
            SetPanelOpacity(window, 1);
            window.Show();
        }

        FocusFlyout(window);
    }

    // 重试前的短暂让步：给原生窗口/合成器一帧恢复窗口。仅失败重试路径走，
    // 正常展示零开销；测试注入空动作免延时。
    private static void BeforeShowRetry() => Thread.Sleep(40);

    /// <summary>
    /// 展示序列的有界重试守卫：每次失败经 <paramref name="onFailure"/> 留痕
    /// （携带异常与尝试序号），序列整体重跑，至多 <paramref name="attempts"/>
    /// 次；末次仍败留痕后上抛（沿用既有传播语义，不再无声）。纯委托入参，
    /// 无头可测。
    /// </summary>
    internal static void RunShowGuarded(
        Action sequence, Action<Exception, int> onFailure, int attempts, Action? beforeRetry = null)
    {
        for (var attempt = 1; ; attempt++)
        {
            try
            {
                sequence();
                return;
            }
            catch (Exception exception)
            {
                onFailure(exception, attempt);
                if (attempt >= attempts)
                    throw;
                beforeRetry?.Invoke();
            }
        }
    }

    // 锚托盘图标矩形上方：物理像素直接落位（免 SetPosition 按窗口当前 DPI
    // 换算的漂移）；图标矩形不可得（收进溢出区等）退化为工作区右下角。
    private static void PositionAtAnchor(ReactorWindow window)
    {
        if (TrayIconLocator.TryGetIconAnchor(out var icon, out var work, out var dpi))
        {
            var (x, y) = TrayFlyoutPlacement.AnchorAboveIcon(
                icon, work, dpi,
                AppLayout.TrayFlyoutWidth, AppLayout.TrayFlyoutHeight, AppLayout.TrayFlyoutGap);
            var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(window.NativeWindow);
            if (hwnd != 0 && MoveWindow(hwnd, x, y))
                return;

            var (dipX, dipY) = TrayFlyoutPlacement.PhysicalToDip(x, y, dpi);
            window.SetPosition(dipX, dipY);
            return;
        }

        var (fallbackX, fallbackY) = BottomRight();
        window.SetPosition(fallbackX, fallbackY);
    }

    private static (double X, double Y) InitialPosition()
    {
        if (TrayIconLocator.TryGetIconAnchor(out var icon, out var work, out var dpi))
        {
            var (x, y) = TrayFlyoutPlacement.AnchorAboveIcon(
                icon, work, dpi,
                AppLayout.TrayFlyoutWidth, AppLayout.TrayFlyoutHeight, AppLayout.TrayFlyoutGap);
            return TrayFlyoutPlacement.PhysicalToDip(x, y, dpi);
        }

        return BottomRight();
    }

    private static void Dismiss(ReactorWindow window)
    {
        StopPendingShowAnimation();
        // 显式收起（托盘 Toggle/面板动作）：发送激活期内置 latch，失焦保持开
        // 取消（用户已表态不再围观，不随进度流弹回）。
        SendHold.OnExplicitDismiss();
        _hiddenUtc = DateTime.UtcNow;
        if (window.IsVisible && (!AnimationsEnabled() || !TryStartHideAnimation(window)))
            window.Hide();
    }

    private static bool TryStartShowAnimation(ReactorWindow window)
    {
        var native = window.NativeWindow;
        var queue = native.DispatcherQueue;
        if (queue is null)
            return false;

        var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(native);
        if (hwnd == 0 || !GetWindowRect(hwnd, out var finalBounds))
            return false;

        var offset = AnimationOffset(hwnd);
        if (!MoveWindow(hwnd, finalBounds.Left, finalBounds.Top + offset))
            return false;

        SetPanelOpacity(window, 0);
        window.Show();
        // Give XAML one frame to create its surface before the compositor fades the content in.
        var timer = queue.CreateTimer();
        timer.Interval = TimeSpan.FromMilliseconds(32);
        timer.Tick += (_, _) =>
        {
            timer.Stop();
            if (ReferenceEquals(_pendingShowAnimation, timer))
                _pendingShowAnimation = null;
            if (!window.IsVisible || !IsWindow(hwnd))
                return;

            StartPanelOpacityAnimation(window, 0, 1, ShowAnimationDuration, entering: true);
            StartWindowAnimation(
                hwnd,
                finalBounds.Left,
                finalBounds.Top + offset,
                finalBounds.Top,
                ShowAnimationDuration,
                entering: true);
        };
        _pendingShowAnimation = timer;
        timer.Start();
        return true;
    }

    private static bool TryStartHideAnimation(ReactorWindow window)
    {
        var native = window.NativeWindow;

        var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(native);
        if (hwnd == 0 || !GetWindowRect(hwnd, out var bounds))
            return false;

        var offset = AnimationOffset(hwnd);
        StartPanelOpacityAnimation(window, 1, 0, HideAnimationDuration, entering: false);
        StartWindowAnimation(
            hwnd,
            bounds.Left,
            bounds.Top,
            bounds.Top + offset,
            HideAnimationDuration,
            entering: false);
        window.Hide();
        SetPanelOpacity(window, 1);
        return true;
    }

    private static int AnimationOffset(nint hwnd)
    {
        var dpi = GetDpiForWindow(hwnd);
        var scale = dpi == 0 ? 1 : dpi / 96d;
        return (int)Math.Round(AnimationOffsetDip * scale);
    }

    private static void StartPanelOpacityAnimation(
        ReactorWindow window,
        float from,
        float to,
        TimeSpan duration,
        bool entering)
    {
        if (TryGetPanelVisual(window) is not { } visual)
            return;

        visual.StopAnimation(nameof(visual.Opacity));
        visual.Opacity = from;

        var animation = visual.Compositor.CreateScalarKeyFrameAnimation();
        animation.Duration = duration;
        animation.InsertKeyFrame(
            1,
            to,
            visual.Compositor.CreateCubicBezierEasingFunction(entering
                    ? new Vector2(0.25f, 0.46f)
                    : new Vector2(0.55f, 0.085f),
                entering
                    ? new Vector2(0.45f, 0.94f)
                    : new Vector2(0.68f, 0.53f)));
        visual.StartAnimation(nameof(visual.Opacity), animation);
    }

    private static void SetPanelOpacity(ReactorWindow window, float opacity)
    {
        if (TryGetPanelVisual(window) is not { } visual)
            return;

        visual.StopAnimation(nameof(visual.Opacity));
        visual.Opacity = opacity;
    }

    private static Visual? TryGetPanelVisual(ReactorWindow window) =>
        window.NativeWindow.Content is { } content
            ? ElementCompositionPreview.GetElementVisual(content)
            : null;

    /// <summary>
    /// 在后台线程逐帧推进 HWND 滑行（DwmFlush 与合成器同步）。滑动循环
    /// 绝不能占住 UI 线程：忙等期间消息泵停转，激活/失焦消息全部排队到
    /// 动画结束才处理——失焦守卫（250ms）拦不住这些迟到消息，面板落地
    /// 即被排队失焦引爆自收；XAML 首帧提交同样被堵，用户全程看白窗。
    /// 跨线程 SetWindowPos 的窗口消息由持续泵动的 UI 线程消化，无死锁面。
    /// </summary>
    private static void StartWindowAnimation(
        nint hwnd,
        int x,
        int startY,
        int finalY,
        TimeSpan duration,
        bool entering)
    {
        var epoch = Interlocked.Increment(ref _windowAnimationEpoch);
        Task.Run(() => AnimateWindowPosition(hwnd, x, startY, finalY, duration, entering, epoch));
    }

    private static void AnimateWindowPosition(
        nint hwnd,
        int x,
        int startY,
        int finalY,
        TimeSpan duration,
        bool entering,
        long epoch)
    {
        var started = Stopwatch.GetTimestamp();
        while (IsWindow(hwnd) && epoch == Volatile.Read(ref _windowAnimationEpoch))
        {
            var progress = Math.Clamp(
                Stopwatch.GetElapsedTime(started).TotalMilliseconds / duration.TotalMilliseconds,
                0,
                1);
            var eased = Ease(progress, entering);
            var y = startY + (int)Math.Round((finalY - startY) * eased);
            MoveWindow(hwnd, x, y);

            if (progress >= 1)
                return;

            // Synchronize HWND movement with the desktop compositor instead of a UI-thread timer.
            if (DwmFlush() < 0)
                Thread.Sleep(1);
        }
    }

    private static double Ease(double progress, bool entering) => entering
        ? 1 - (1 - progress) * (1 - progress)
        : progress * progress;

    private static void StopPendingShowAnimation()
    {
        _pendingShowAnimation?.Stop();
        _pendingShowAnimation = null;
    }

    private static bool MoveWindow(nint hwnd, int x, int y) =>
        SetWindowPos(
            hwnd,
            0,
            x,
            y,
            0,
            0,
            SwpNoSize | SwpNoZOrder | SwpNoActivate | SwpNoOwnerZOrder);

    private static bool AnimationsEnabled()
    {
        try
        {
            return new UISettings().AnimationsEnabled;
        }
        catch (Exception exception)
        {
            AppDiagnostics.Report("Could not read the Windows animation preference", exception);
            return false;
        }
    }

    private static void OnDeactivated(object? sender, EventArgs e)
    {
        if (sender is not ReactorWindow window || !window.IsVisible)
            return;
        if (IsPinned)
            return;
        // 发送激活期保持开（sticky）：行内真进度不因点别处收起；用户显式收起
        // 置 latch 后恢复常规（终态释放尊重 IsPinned）。
        if (SendHold.HoldsOpen)
            return;
        if (DateTime.UtcNow - _shownUtc < TimeSpan.FromMilliseconds(250))
            return;

        Dismiss(window);
    }

    private static void FocusFlyout(ReactorWindow window)
    {
        var native = window.NativeWindow;

        var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(native);
        window.Activate();
        native.Activate();
        ForceSetForeground(hwnd);
    }

    private static void ForceSetForeground(nint hwnd)
    {
        var foreground = GetForegroundWindow();
        if (foreground == hwnd)
            return;

        var currentThread = GetCurrentThreadId();
        var foregroundThread = GetWindowThreadProcessId(foreground, out _);
        var attached = foregroundThread != 0
                       && foregroundThread != currentThread
                       && AttachThreadInput(foregroundThread, currentThread, true);
        try
        {
            BringWindowToTop(hwnd);
            SetForegroundWindow(hwnd);
        }
        finally
        {
            if (attached)
                AttachThreadInput(foregroundThread, currentThread, false);
        }
    }

    private static ReactorWindow? TryFind()
    {
        foreach (var window in ReactorApp.Windows)
        {
            if (window.Key is { } key && key.Equals(Key))
                return window;
        }

        return null;
    }

    private static (double X, double Y) BottomRight()
    {
        var work = ReactorDisplay.Primary.WorkAreaDip;
        return TrayFlyoutPlacement.BottomRightOfWorkArea(
            work.X, work.Y, work.Width, work.Height,
            AppLayout.TrayFlyoutWidth, AppLayout.TrayFlyoutHeight, AppLayout.TrayFlyoutGap);
    }

    [LibraryImport("user32.dll")]
    private static partial nint GetForegroundWindow();

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool SetForegroundWindow(nint hWnd);

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool BringWindowToTop(nint hWnd);

    [LibraryImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool SetWindowPos(
        nint hWnd,
        nint hWndInsertAfter,
        int x,
        int y,
        int cx,
        int cy,
        uint uFlags);

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool GetWindowRect(nint hWnd, out NativeRect lpRect);

    [LibraryImport("user32.dll")]
    private static partial uint GetDpiForWindow(nint hWnd);

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool IsWindow(nint hWnd);

    [LibraryImport("dwmapi.dll")]
    private static partial int DwmFlush();

    [LibraryImport("user32.dll")]
    private static partial uint GetWindowThreadProcessId(nint hWnd, out uint processId);

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool AttachThreadInput(uint idAttach, uint idAttachTo,
        [MarshalAs(UnmanagedType.Bool)] bool fAttach);

    [LibraryImport("kernel32.dll")]
    private static partial uint GetCurrentThreadId();

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeRect
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }
}
