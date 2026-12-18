using System.Runtime.InteropServices;
using System.Text;

namespace AirLane.Services.Secrets;

/// <summary>
/// PIN 秘密的 DPAPI 密封（P/Invoke 直调 crypt32 的 CryptProtectData/
/// CryptUnprotectData，CRYPTPROTECT_UI_FORBIDDEN 必选；不引
/// System.Security.Cryptography.ProtectedData 包——零新增 NuGet 依赖，
/// 设计稿 §3.1 选型）。落盘形态 "dpapi:v1:&lt;base64&gt;"：前缀自描述，
/// 明文/密文判据＝值是否以 "dpapi:" 开头。entropy 取固定应用级字节串
/// （§3.2：防同用户进程不带 entropy 的随手解密；针对性反编译提取硬编码
/// entropy 不设防——DPAPI 对同用户进程本无系统级拦截，属设计边界，如实
/// 声明；随机 entropy 无处安全存放，不取）。解密失败返回 null 不抛
/// （fail-open 判别交迁移/调用层；Win32 错误码经双参重载随失败上浮，
/// 供诊断留痕）。仅 AirLane.App 使用，不进协议库
/// （保持跨平台纯净）。
/// </summary>
internal static class DpapiPinCipher
{
    private const string Prefix = "dpapi:v1:";
    private const int CryptProtectUiForbidden = 0x1;

    /// <summary>固定应用级 entropy（§3.2 取舍：值即设计立场，勿改为随机——无处安全存放）。</summary>
    private static readonly byte[] Entropy = "AirLane.pin.v1"u8.ToArray();

    /// <summary>测试缝：DPAPI 保护/解保护替身（byte[] 进出，返回 null 模拟失败形态）；生产恒为 null 直调 crypt32。</summary>
    internal static Func<byte[], byte[]?>? ProtectOverride;
    internal static Func<byte[], byte[]?>? UnprotectOverride;

    /// <summary>值是否已是密封形态（迁移与加载层共用的明文/密文判据）。</summary>
    internal static bool IsEncrypted(string? value) =>
        value is not null && value.StartsWith(Prefix, StringComparison.Ordinal);

    /// <summary>明文密封为带前缀的落盘形态；DPAPI 失败返回 null（「明文永不落盘」硬边界由调用方不写盘承接）。</summary>
    internal static string? Encrypt(string plain)
    {
        var protectedBytes = Protect(Encoding.UTF8.GetBytes(plain));
        return protectedBytes is null ? null : Prefix + Convert.ToBase64String(protectedBytes);
    }

    /// <summary>解密封形态：前缀不符返回 null（明文判别交迁移层）；垃圾 base64/DPAPI 失败返回 null 不抛。失败诊断面（迁移层留痕）用双参重载。</summary>
    internal static string? Decrypt(string? encryptedValue) => Decrypt(encryptedValue, out _);

    /// <summary>
    /// 解密封形态＋失败错误码：CryptUnprotectData 失败时 win32Error 携带
    /// GetLastError 码（前缀不符/垃圾 base64/替身注入失败为 null，无本机
    /// 调用即无码），供调用方诊断留痕（不含 PIN 值）。
    /// </summary>
    internal static string? Decrypt(string? encryptedValue, out int? win32Error)
    {
        win32Error = null;
        if (!IsEncrypted(encryptedValue))
            return null;

        byte[] cipher;
        try
        {
            cipher = Convert.FromBase64String(encryptedValue![Prefix.Length..]);
        }
        catch (FormatException)
        {
            return null;
        }

        var plain = Unprotect(cipher, out win32Error);
        return plain is null ? null : Encoding.UTF8.GetString(plain);
    }

    private static byte[]? Protect(byte[] data) => ProtectOverride is not null ? ProtectOverride(data) : DpapiProtect(data);

    private static byte[]? Unprotect(byte[] data, out int? win32Error)
    {
        win32Error = null;
        if (UnprotectOverride is not null)
            return UnprotectOverride(data);
        return DpapiUnprotect(data, out win32Error);
    }

    private static byte[]? DpapiUnprotect(byte[] cipher, out int? win32Error)
    {
        win32Error = null;
        var input = Pin(cipher, out var inputHandle);
        var entropyBlob = Pin(Entropy, out var entropyHandle);
        try
        {
            var output = default(Crypt32DataBlob);
            if (!CryptUnprotectData(ref input, IntPtr.Zero, ref entropyBlob, IntPtr.Zero, IntPtr.Zero, CryptProtectUiForbidden, ref output))
            {
                // 失败即取码：后续本机调用会覆盖 GetLastError，须在失败分支当场读取。
                win32Error = Marshal.GetLastWin32Error();
                return null;
            }
            return TakeOwnership(output);
        }
        finally
        {
            inputHandle.Free();
            entropyHandle.Free();
        }
    }

    private static byte[]? DpapiProtect(byte[] plain)
    {
        var input = Pin(plain, out var inputHandle);
        var entropyBlob = Pin(Entropy, out var entropyHandle);
        try
        {
            var output = default(Crypt32DataBlob);
            if (!CryptProtectData(ref input, null, ref entropyBlob, IntPtr.Zero, IntPtr.Zero, CryptProtectUiForbidden, ref output))
                return null;
            return TakeOwnership(output);
        }
        finally
        {
            inputHandle.Free();
            entropyHandle.Free();
        }
    }

    private static Crypt32DataBlob Pin(byte[] data, out GCHandle handle)
    {
        handle = GCHandle.Alloc(data, GCHandleType.Pinned);
        return new() { Size = data.Length, Data = handle.AddrOfPinnedObject() };
    }

    /// <summary>拷出 DPAPI 输出并释放其本机内存（LocalFree），失败形态输出指针为零。</summary>
    private static byte[]? TakeOwnership(Crypt32DataBlob blob)
    {
        if (blob.Data == IntPtr.Zero)
            return null;
        try
        {
            var owned = new byte[blob.Size];
            Marshal.Copy(blob.Data, owned, 0, blob.Size);
            return owned;
        }
        finally
        {
            LocalFree(blob.Data);
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Crypt32DataBlob
    {
        public int Size;
        public IntPtr Data;
    }

    [DllImport("crypt32.dll", SetLastError = true)]
    private static extern bool CryptProtectData(
        ref Crypt32DataBlob dataIn,
        string? description,
        ref Crypt32DataBlob entropy,
        IntPtr reserved,
        IntPtr prompt,
        int flags,
        ref Crypt32DataBlob dataOut);

    [DllImport("crypt32.dll", SetLastError = true)]
    private static extern bool CryptUnprotectData(
        ref Crypt32DataBlob dataIn,
        IntPtr description,
        ref Crypt32DataBlob entropy,
        IntPtr reserved,
        IntPtr prompt,
        int flags,
        ref Crypt32DataBlob dataOut);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr LocalFree(IntPtr memory);
}
