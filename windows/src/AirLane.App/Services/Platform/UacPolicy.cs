using Microsoft.Win32;

namespace AirLane.Services.Platform;

/// <summary>
/// UAC（EnableLUA）状态判据层（单测锚点）：UAC 关闭环境 WinUI XAML
/// drag-drop 管线失效（上游 microsoft-ui-xaml #10119），拖拽面按判据二选一
/// 挂接（通道限制总览见 docs/drag-drop-uac-limitation.md）——XAML 面与
/// WM_DROPFILES 原生兜底面（WmDropFilesTarget）互斥，判据同时驱动发送
/// 页/设置页的应用内引导提示。
/// </summary>
internal static class UacPolicy
{
    /// <summary>引导判据：仅 EnableLUA==0（UAC 关闭）显示引导；值缺失＝默认开启不显示。</summary>
    internal static bool IsDisabled(int? enableLua) => enableLua == 0;

    private const string UacPolicyKey = @"SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System";
    private const string EnableLuaValueName = "EnableLUA";

    private static bool? _uacDisabled;

    /// <summary>
    /// 读 HKLM 的 EnableLUA 原始值（缺失返回 null）。走 RegistryKey.OpenBaseKey
    /// 完整子路径且钉 64 位视图只读——x86 进程经 WOW64 重定向会落到 32 位视图，
    /// Policies\System 子键在 32 位视图下缺值（x86 属 Platforms 发货面），
    /// RegistryView.Registry64 保证两架构读到同一真实位置；Registry.GetValue
    /// 对无 hive 根的 keyName 恒抛 ArgumentException，裸子路径不可直用。
    /// </summary>
    internal static int? ReadEnableLua()
    {
        // 嵌套 using：OpenBaseKey 返回的 hive 根 key 同样占句柄，须与子 key
        // 一并释放，不能只释放 OpenSubKey 的产物。
        using var root = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry64);
        using var key = root.OpenSubKey(UacPolicyKey, writable: false);
        return (int?)key?.GetValue(EnableLuaValueName);
    }

    /// <summary>
    /// UAC 关闭态（进程内首读缓存）：EnableLUA 为系统级策略，改值须重启
    /// 生效，运行期不翻转；读注册表失败按 UAC 开启处理（不显示引导）。
    /// </summary>
    internal static bool Disabled => _uacDisabled ??= ReadDisabled();

    /// <summary>拖拽面互斥判据（单测锚点）：UAC 开启走 XAML 拖拽面（主路）。</summary>
    internal static bool XamlDropSurfacesActive => !Disabled;

    /// <summary>拖拽面互斥判据（单测锚点）：UAC 关闭挂 WM_DROPFILES 原生兜底面。</summary>
    internal static bool NativeDropFallbackActive => Disabled;

    /// <summary>
    /// 清进程内缓存（测试缝）：生产代码不调——EnableLUA 运行期不翻转。
    /// </summary>
    internal static void ResetCacheForTests() => _uacDisabled = null;

    private static bool ReadDisabled()
    {
        try
        {
            return IsDisabled(ReadEnableLua());
        }
        catch (Exception exception)
        {
            AppDiagnostics.Report("Could not read the EnableLUA policy value", exception);
            return false;
        }
    }
}
