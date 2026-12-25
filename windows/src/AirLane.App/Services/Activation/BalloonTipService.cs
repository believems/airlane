using System.Runtime.InteropServices;

namespace AirLane.Services.Activation;

/// <summary>
/// 托盘气泡（balloon tip）回退通知：AppNotificationManager 不可用（如未打包
/// Win10）时，用 Shell_NotifyIconW 的 NIF_INFO 气球提示替代应用通知。图标随
/// 气球临时加入通知区，气球结束（超时/点击/隐藏）后移除，不与 Reactor 的
/// 常驻托盘图标争用。结束回调可能被 shell 吞掉（安静时段、专注助手等），
/// 气球未发出时更是永不到来——看门狗定时器兜底移除，图标残留有界。
/// 窗口与图标都必须留在有消息泵的 UI 线程上。
/// </summary>
static class BalloonTipService
{
    private const uint WM_APP = 0x8000;
    private const uint WM_TIMER = 0x0113;
    private const uint NIM_ADD = 0;
    private const uint NIM_MODIFY = 1;
    private const uint NIM_DELETE = 2;
    private const uint NIF_MESSAGE = 0x01;
    private const uint NIF_ICON = 0x02;
    private const uint NIF_TIP = 0x04;
    private const uint NIF_INFO = 0x10;
    private const uint NIIF_INFO = 0x01;
    private const uint NIIF_RESPECT_QUIET_TIME = 0x80;
    private const uint NIN_BALLOONHIDE = 0x0403;
    private const uint NIN_BALLOONTIMEOUT = 0x0404;
    private const uint NIN_BALLOONUSERCLICK = 0x0405;
    internal const uint TrayIconId = 1;
    // 看门狗定时器：气球展示约 5s，15s 上限保证结束回调被吞时图标残留有界。
    // 单一 ID 复用——每次 show 经 SetTimer 同 ID 重置到期。
    internal const nuint WatchdogTimerId = 1;
    private const uint WatchdogTimeoutMs = 15_000;

    private static readonly object Gate = new();
    private static nint _window;
    private static nint _icon;
    private static bool _iconAdded;
    private static bool _classRegistered;
    // show 代际：每次 ShowCore 递增；看门狗武装时捕获当前代际，到期仅当
    // 代际一致才移除——旧武装的到期不得误删新一次 show 的图标。
    private static int _showGeneration;
    private static int _watchdogGeneration;
    // NIM_ADD 连续失败计数：达阈值即销毁重载图标，兜底缓存句柄失效（图标文件被替换等）。
    private static int _iconAddFailures;
    // RegisterClass 引用的函数指针必须保活，否则 wndproc 会被 GC 回收。
    private static readonly WndProcDelegate WndProc = OnWndProc;

    static BalloonTipService() =>
        // 单例图标句柄由进程退出统一销毁，其余路径一律复用。
        AppDomain.CurrentDomain.ProcessExit += (_, _) => DestroyIcon(_icon);

    /// <summary>排定一条气泡通知（即发即忘）；UI dispatcher 不可用时返回 false。</summary>
    public static bool TryShow(string title, string message)
    {
        var dispatcher = Microsoft.UI.Reactor.ReactorApp.UIDispatcher;
        if (dispatcher is null || !dispatcher.TryEnqueue(() =>
            {
                try
                {
                    ShowCore(title, message);
                }
                catch (Exception exception)
                {
                    AppDiagnostics.Report("Could not show a tray balloon tip", exception);
                }
            }))
        {
            return false;
        }

        return true;
    }

    /// <summary>
    /// 测试观察缝：跳过 NIM_MODIFY（气球不发出），复现「图标在、气球无、
    /// 结束回调永不到来」的残留现场；生产恒不置位。
    /// </summary>
    internal static bool SuppressBalloonForTests;

    /// <summary>测试观察缝：临时图标是否仍在通知区（生产不调用）。</summary>
    internal static bool IconAddedForTests => _iconAdded;

    /// <summary>测试观察缝：气泡窗口句柄（未创建时为零；生产不调用）。</summary>
    internal static nint WindowForTests => _window;

    /// <summary>
    /// 发出气泡并武装看门狗。须在有消息泵的 UI 线程上调用（TryShow 经
    /// UIDispatcher 排定；测试在 UI 线程直驱）。
    /// </summary>
    internal static void ShowCore(string title, string message)
    {
        _showGeneration++;
        if (!EnsureWindowAndIcon())
            return;

        if (!SuppressBalloonForTests)
        {
            var data = NotifyIconDataFor(_window, TrayIconId);
            data.uFlags = NIF_INFO;
            data.szInfo = Truncate(message, 255);
            data.szInfoTitle = Truncate(title, 63);
            data.dwInfoFlags = NIIF_INFO | NIIF_RESPECT_QUIET_TIME;
            if (!Shell_NotifyIconW(NIM_MODIFY, ref data))
            {
                // 图标可能被 explorer 重启清掉：重新加入再试一次。
                _iconAdded = false;
                if (EnsureWindowAndIcon())
                    Shell_NotifyIconW(NIM_MODIFY, ref data);
            }
        }

        // 无论 NIM_MODIFY 成败都武装：气球未发出时结束回调永不到来，
        // 发出时回调也可能被 shell 吞掉——看门狗是唯一的有界兜底。
        ArmWatchdog();
    }

    /// <summary>
    /// 武装/重置看门狗：捕获当前 show 代际，在气泡窗口上起定时器
    /// （WM_TIMER 进 OnWndProc，与图标操作同线程）。
    /// </summary>
    private static void ArmWatchdog()
    {
        _watchdogGeneration = _showGeneration;
        if (SetTimer(_window, WatchdogTimerId, WatchdogTimeoutMs, nint.Zero) == 0)
            AppDiagnostics.Write(
                Microsoft.Extensions.Logging.LogLevel.Warning,
                "notification",
                "Could not arm the balloon tip watchdog; the temporary tray icon may linger if the balloon-end callback is swallowed.");
    }

    /// <summary>
    /// 看门狗到期的移除判定（纯函数）：仅当武装代际与当前 show 代际一致
    /// 才移除——不一致说明新一次 show 已重置定时器，本条到期属于旧
    /// 武装，不得误删新气球的图标。
    /// </summary>
    internal static bool WatchdogShouldRemove(int armedGeneration, int currentGeneration) =>
        armedGeneration == currentGeneration;

    private static bool EnsureWindowAndIcon()
    {
        if (_window == nint.Zero && !CreateTrayWindow())
            return false;

        if (_iconAdded)
            return true;

        // 图标句柄加载一次全程复用；销毁只发生在进程退出。
        if (_icon == nint.Zero)
        {
            _icon = LoadImageW(
                nint.Zero,
                Path.Combine(AppContext.BaseDirectory, "Assets", "AppIcon.ico"),
                1 /* IMAGE_ICON */,
                0,
                0,
                0x10 /* LR_LOADFROMFILE */ | 0x40 /* LR_DEFAULTSIZE */);
        }
        if (_icon == nint.Zero)
        {
            AppDiagnostics.Write(
                Microsoft.Extensions.Logging.LogLevel.Warning,
                "notification",
                "Could not load the tray balloon icon; balloon tips are unavailable.");
            return false;
        }

        var data = NotifyIconDataFor(_window, TrayIconId);
        data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
        data.uCallbackMessage = WM_APP;
        data.hIcon = _icon;
        data.szTip = Truncate(AppPlatform.DisplayName, 127);
        if (!Shell_NotifyIconW(NIM_ADD, ref data))
        {
            // 连续失败达阈值：缓存句柄可能已失效，销毁清零让下次重新 LoadImageW。
            if (++_iconAddFailures >= 3)
            {
                _iconAddFailures = 0;
                DestroyIcon(_icon);
                _icon = nint.Zero;
            }
            return false;
        }

        _iconAddFailures = 0;
        _iconAdded = true;
        return true;
    }

    private static bool CreateTrayWindow()
    {
        lock (Gate)
        {
            if (_window != nint.Zero)
                return true;

            var module = GetModuleHandleW(null);
            if (!_classRegistered)
            {
                var windowClass = new WNDCLASSW
                {
                    lpfnWndProc = Marshal.GetFunctionPointerForDelegate(WndProc),
                    hInstance = module,
                    lpszClassName = "AirLaneBalloonTip",
                };
                if (RegisterClassW(ref windowClass) == 0)
                    return false;

                _classRegistered = true;
            }

            _window = CreateWindowExW(
                0,
                "AirLaneBalloonTip",
                "AirLane balloon tip",
                0x80000000 /* WS_POPUP */,
                0, 0, 0, 0,
                nint.Zero, nint.Zero, module, nint.Zero);
            return _window != nint.Zero;
        }
    }

    private static nint OnWndProc(nint window, uint message, nint wparam, nint lparam)
    {
        if (message == WM_APP && (uint)wparam == TrayIconId)
        {
            var notification = unchecked((uint)lparam.ToInt64()) & 0xFFFF;
            if (notification is NIN_BALLOONHIDE or NIN_BALLOONTIMEOUT or NIN_BALLOONUSERCLICK)
            {
                // 气球结束即移除临时图标，通知区不残留第二枚 AirLane。
                var data = NotifyIconDataFor(_window, TrayIconId);
                Shell_NotifyIconW(NIM_DELETE, ref data);
                _iconAdded = false;
                // 气球已结束：停表，看门狗不再为本次 show 到期。
                KillTimer(_window, WatchdogTimerId);
            }
        }
        else if (message == WM_TIMER && (nuint)wparam == WatchdogTimerId)
        {
            if (WatchdogShouldRemove(_watchdogGeneration, _showGeneration))
            {
                // KillTimer 不移除已入队列的 WM_TIMER：结束回调与到期同泵程
                // 到达时本条是游离到期——回调已先删图标，移除链为无害 no-op，
                // 不落看门狗锚。
                var iconPresent = _iconAdded;
                // 移除链无条件执行：_iconAdded=false 不代表图标必然不在注册
                // （NIM_MODIFY 失败重试路径 NIM_ADD 再败的边缘），兜底覆盖不缩。
                var data = NotifyIconDataFor(_window, TrayIconId);
                Shell_NotifyIconW(NIM_DELETE, ref data);
                _iconAdded = false;
                KillTimer(_window, WatchdogTimerId);
                // 锚仅在到期时图标确仍在才落：此日志是装机复验判据，
                // 游离到期不得假阳性。
                if (iconPresent)
                    AppDiagnostics.Write(
                        Microsoft.Extensions.Logging.LogLevel.Information,
                        "notification",
                        "Balloon-end callback missing; watchdog removed the temporary tray icon.");
            }
            // 代际不符：新一次 show 已重置定时器，本条到期属于旧武装
            // ——不动新气球的图标。
        }

        return DefWindowProcW(window, message, wparam, lparam);
    }

    private static NotifyIconData NotifyIconDataFor(nint window, uint id) => new()
    {
        // Shell_NotifyIconW 按结构体前 4 字节校验 cbSize，缺失即拒绝 NIM_ADD/NIM_MODIFY。
        cbSize = (uint)Marshal.SizeOf<NotifyIconData>(),
        hWnd = window,
        uID = id,
        szTip = string.Empty,
        szInfo = string.Empty,
        szInfoTitle = string.Empty,
    };

    private static string Truncate(string value, int maxLength)
    {
        if (value.Length <= maxLength)
            return value;
        // 不在高代理项处截断，避免 63/255 边界切断代理对（emoji 乱码）。
        var cut = char.IsHighSurrogate(value[maxLength - 1]) ? maxLength - 1 : maxLength;
        return value[..cut];
    }

    private delegate nint WndProcDelegate(nint window, uint message, nint wparam, nint lparam);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct NotifyIconData
    {
        public uint cbSize;
        public nint hWnd;
        public uint uID;
        public uint uFlags;
        // 字段序对齐原生 NOTIFYICONDATAW：uCallbackMessage 在前、hIcon 在后；
        // 错位会让 szTip 起始偏移差 4 字节，气泡文本字段全部读到错位数据。
        public uint uCallbackMessage;
        public nint hIcon;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
        public string szTip;
        public uint dwState;
        public uint dwStateMask;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)]
        public string szInfo;
        public uint uTimeoutOrVersion;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)]
        public string szInfoTitle;
        public uint dwInfoFlags;
        public Guid guidItem;
        public nint hBalloonIcon;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct WNDCLASSW
    {
        public uint style;
        public nint lpfnWndProc;
        public int cbClsExtra;
        public int cbWndExtra;
        public nint hInstance;
        public nint hIcon;
        public nint hCursor;
        public nint hbrBackground;
        [MarshalAs(UnmanagedType.LPWStr)]
        public string? lpszMenuName;
        [MarshalAs(UnmanagedType.LPWStr)]
        public string lpszClassName;
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool Shell_NotifyIconW(uint dwMessage, ref NotifyIconData lpData);

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern ushort RegisterClassW(ref WNDCLASSW lpWndClass);

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern nint CreateWindowExW(
        uint dwExStyle,
        string lpClassName,
        string lpWindowName,
        uint dwStyle,
        int x,
        int y,
        int nWidth,
        int nHeight,
        nint hWndParent,
        nint hMenu,
        nint hInstance,
        nint lpParam);

    [DllImport("user32.dll")]
    private static extern nint DefWindowProcW(nint hWnd, uint uMsg, nint wParam, nint lParam);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern nuint SetTimer(nint hWnd, nuint nIDEvent, uint uElapse, nint lpTimerFunc);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool KillTimer(nint hWnd, nuint nIDEvent);

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern nint LoadImageW(
        nint hInstance,
        string lpImageName,
        uint uType,
        int desiredWidth,
        int desiredHeight,
        uint load);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool DestroyIcon(nint hIcon);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    private static extern nint GetModuleHandleW(string? lpModuleName);
}
