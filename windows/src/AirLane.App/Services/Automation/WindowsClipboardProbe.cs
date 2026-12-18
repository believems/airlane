using System.Buffers.Binary;
using System.ComponentModel;
using System.Numerics;
using System.Runtime.InteropServices;
using AirLane.Services.Platform;

namespace AirLane.Services.Automation;

/// <summary>
/// Win32 剪贴板生产实现：GetClipboardSequenceNumber + OpenClipboard /
/// GetClipboardData / SetClipboardData 全套同一 API 家族，线程无关。
/// WinRT Clipboard 只允许界面线程访问（轮询循环经 ConfigureAwait(false)
/// 跑在线程池线程会抛 RPC_E_WRONG_THREAD），故读写不走 WinRT。图片读写
/// 走注册 PNG 格式优先 + CF_DIBV5 兜底（WIC 转码）。
/// </summary>
sealed class WindowsClipboardProbe : IClipboardProbe
{
    private const uint CF_UNICODETEXT = 13;
    private const uint CF_DIB = 8;
    private const uint CF_DIBV5 = 17;
    private const uint GMEM_MOVEABLE = 0x0002;
    private const int MaximumAttempts = 3;
    private static readonly TimeSpan RetryDelay = TimeSpan.FromMilliseconds(50);

    // RegisterClipboardFormat 是进程级注册（值跨线程稳定），静态共享。
    private static readonly uint PngFormat = RegisterClipboardFormat("PNG");

    public uint GetSequenceNumber() => GetClipboardSequenceNumber();

    public async Task<string?> TryGetTextAsync()
    {
        for (var attempt = 1; attempt <= MaximumAttempts; attempt++)
        {
            try
            {
                var text = TryReadText();
                return string.IsNullOrWhiteSpace(text) ? null : text;
            }
            catch (Exception exception) when (attempt < MaximumAttempts)
            {
                AppDiagnostics.Report($"Clipboard read attempt {attempt} failed", exception);
                await Task.Delay(RetryDelay).ConfigureAwait(false);
            }
            catch (Exception exception)
            {
                AppDiagnostics.Report("Could not read the clipboard for automatic sync", exception);
                return null;
            }
        }

        return null;
    }

    public async Task<bool> TrySetTextAsync(string text)
    {
        for (var attempt = 1; attempt <= MaximumAttempts; attempt++)
        {
            try
            {
                return TryWriteText(text);
            }
            catch (Exception exception) when (attempt < MaximumAttempts)
            {
                AppDiagnostics.Report($"Clipboard write attempt {attempt} failed for received text", exception);
                await Task.Delay(RetryDelay).ConfigureAwait(false);
            }
            catch (Exception exception)
            {
                AppDiagnostics.Report("Could not copy received text to the clipboard", exception);
                return false;
            }
        }

        return false;
    }

    public async Task<byte[]?> TryGetImageAsync()
    {
        for (var attempt = 1; attempt <= MaximumAttempts; attempt++)
        {
            try
            {
                return TryReadImage();
            }
            catch (Exception exception) when (attempt < MaximumAttempts)
            {
                AppDiagnostics.Report($"Clipboard image read attempt {attempt} failed", exception);
                await Task.Delay(RetryDelay).ConfigureAwait(false);
            }
            catch (Exception exception)
            {
                AppDiagnostics.Report("Could not read the clipboard image for automatic sync", exception);
                return null;
            }
        }

        return null;
    }

    public async Task<bool> TrySetImageAsync(byte[] png)
    {
        for (var attempt = 1; attempt <= MaximumAttempts; attempt++)
        {
            try
            {
                return TryWriteImage(png);
            }
            catch (Exception exception) when (attempt < MaximumAttempts)
            {
                AppDiagnostics.Report($"Clipboard image write attempt {attempt} failed", exception);
                await Task.Delay(RetryDelay).ConfigureAwait(false);
            }
            catch (Exception exception)
            {
                AppDiagnostics.Report("Could not copy the received image to the clipboard", exception);
                return false;
            }
        }

        return false;
    }

    /// <summary>OpenClipboard 失败抛异常触发外层重试（其他进程短暂占用是常态）；无文本格式返回 null。</summary>
    private static string? TryReadText()
    {
        if (!OpenClipboard(IntPtr.Zero))
            throw new Win32Exception(Marshal.GetLastWin32Error(), "OpenClipboard");
        try
        {
            if (!IsClipboardFormatAvailable(CF_UNICODETEXT))
                return null;

            var handle = GetClipboardData(CF_UNICODETEXT);
            if (handle == IntPtr.Zero)
                return null;

            var pointer = GlobalLock(handle);
            if (pointer == IntPtr.Zero)
                return null;

            try
            {
                // GlobalSize 按 4 字节对齐，可能长于实际字符串；截到首个 null 终止符为止。
                var byteLength = (ulong)GlobalSize(handle);
                var charCount = (int)Math.Min(int.MaxValue, byteLength / 2);
                if (charCount <= 0)
                    return null;

                var text = Marshal.PtrToStringUni(pointer, charCount);
                if (text is null)
                    return null;

                var terminator = text.IndexOf('\0');
                return terminator >= 0 ? text[..terminator] : text;
            }
            finally
            {
                GlobalUnlock(handle);
            }
        }
        finally
        {
            CloseClipboard();
        }
    }

    /// <summary>
    /// 读图口径（与接口注释/设计稿报备一致）：注册 PNG 格式优先直取（签名校验
    /// 不过视为无 PNG 继续往下），CF_DIBV5/CF_DIB 回退转码；非标 DIB 解析失败
    /// 不得静默漏发——PNG 格式可用再兜底直取。
    /// </summary>
    private static byte[]? TryReadImage()
    {
        if (!OpenClipboard(IntPtr.Zero))
            throw new Win32Exception(Marshal.GetLastWin32Error(), "OpenClipboard");
        try
        {
            if (PngFormat != 0 && IsClipboardFormatAvailable(PngFormat)
                && TryReadPngFormatBytes() is { } direct)
                return direct;

            if (IsClipboardFormatAvailable(CF_DIBV5) || IsClipboardFormatAvailable(CF_DIB))
            {
                if (TryReadDibAsPng() is { } converted)
                    return converted;

                // 非标 DIB 解析失败兜底：PNG 格式可用则直取，避免漏发。
                if (PngFormat != 0 && IsClipboardFormatAvailable(PngFormat)
                    && TryReadPngFormatBytes() is { } fallback)
                    return fallback;
            }

            return null;
        }
        finally
        {
            CloseClipboard();
        }
    }

    /// <summary>注册 PNG 格式读字节（尾部 null 终止容忍；签名校验不过返回 null 视为无 PNG）。</summary>
    private static byte[]? TryReadPngFormatBytes()
    {
        var png = ReadClipboardBytes(PngFormat);
        // PNG 负载可能带尾部 null 终止（写入方 strlen+1 惯例）；WIC 只解析到
        // IEND，尾部字节对解码无碍，按原样返回但至少校验签名形态。
        return png is { Length: >= 8 } candidate && WicImageCodec.HasPngSignature(candidate)
            ? candidate
            : null;
    }

    /// <summary>DIB（CF_DIBV5 / CF_DIB）→ top-down BGRA → WIC 编码 PNG。</summary>
    private static byte[]? TryReadDibAsPng()
    {
        var dib = GetClipboardData(CF_DIBV5) != IntPtr.Zero
            ? ReadClipboardBytes(CF_DIBV5)
            : ReadClipboardBytes(CF_DIB);
        if (dib is not { Length: >= 40 })
            return null;

        var bgra = DibV5Converter.TryDibToTopDownBgra(dib);
        if (bgra is null)
            return null;

        return WicImageCodec.TryEncodePng(bgra.Value.Width, bgra.Value.Height, bgra.Value.Pixels);
    }

    /// <summary>PNG 解码 BGRA → BITMAPV5HEADER+像素（bottom-up）→ CF_DIBV5 + 附加注册 PNG 格式。</summary>
    private static bool TryWriteImage(byte[] png)
    {
        var decoded = WicImageCodec.TryDecodeToBgra(png);
        if (decoded is null)
            return false;
        var (width, height, pixels) = decoded.Value;

        var payloadSize = checked(BITMAPV5HEADER.StructSize + pixels.Length);
        var handle = GlobalAlloc(GMEM_MOVEABLE, (nuint)payloadSize);
        if (handle == IntPtr.Zero)
            throw new Win32Exception(Marshal.GetLastWin32Error(), "GlobalAlloc");

        var pngHandle = GlobalAlloc(GMEM_MOVEABLE, (nuint)png.Length);
        if (pngHandle == IntPtr.Zero)
        {
            GlobalFree(handle);
            throw new Win32Exception(Marshal.GetLastWin32Error(), "GlobalAlloc");
        }

        if (!OpenClipboard(IntPtr.Zero))
        {
            GlobalFree(handle);
            GlobalFree(pngHandle);
            throw new Win32Exception(Marshal.GetLastWin32Error(), "OpenClipboard");
        }
        try
        {
            if (!EmptyClipboard())
                throw new Win32Exception(Marshal.GetLastWin32Error(), "EmptyClipboard");

            // DIB 行序是 bottom-up：写板前把 top-down 像素行倒序。
            var pointer = GlobalLock(handle);
            if (pointer == IntPtr.Zero)
                throw new Win32Exception(Marshal.GetLastWin32Error(), "GlobalLock");
            try
            {
                BITMAPV5HEADER.WriteDibHeader(pointer, width, height, pixels.Length);
                WriteBottomUpPixels(pointer + (int)BITMAPV5HEADER.StructSize, pixels, width * 4, height);
            }
            finally
            {
                GlobalUnlock(handle);
            }

            if (SetClipboardData(CF_DIBV5, handle) == IntPtr.Zero)
                throw new Win32Exception(Marshal.GetLastWin32Error(), "SetClipboardData(CF_DIBV5)");
            // 成功后内存所有权移交系统剪贴板，退出前不可 free。
            handle = IntPtr.Zero;

            if (PngFormat != 0)
            {
                var pngPointer = GlobalLock(pngHandle);
                if (pngPointer == IntPtr.Zero)
                    throw new Win32Exception(Marshal.GetLastWin32Error(), "GlobalLock");
                try
                {
                    Marshal.Copy(png, 0, pngPointer, png.Length);
                }
                finally
                {
                    GlobalUnlock(pngHandle);
                }

                if (SetClipboardData(PngFormat, pngHandle) == IntPtr.Zero)
                    throw new Win32Exception(Marshal.GetLastWin32Error(), "SetClipboardData(PNG)");
                pngHandle = IntPtr.Zero;
            }

            return true;
        }
        finally
        {
            if (handle != IntPtr.Zero)
                GlobalFree(handle);
            if (pngHandle != IntPtr.Zero)
                GlobalFree(pngHandle);
            CloseClipboard();
        }
    }

    private static void WriteBottomUpPixels(nint destination, byte[] topDown, int stride, int height)
    {
        for (var row = 0; row < height; row++)
        {
            var source = (height - 1 - row) * stride;
            Marshal.Copy(topDown, source, destination + row * stride, stride);
        }
    }

    private static byte[]? ReadClipboardBytes(uint format)
    {
        var handle = GetClipboardData(format);
        if (handle == IntPtr.Zero)
            return null;

        var length = (int)GlobalSize(handle);
        if (length <= 0)
            return null;

        var pointer = GlobalLock(handle);
        if (pointer == IntPtr.Zero)
            return null;

        try
        {
            var bytes = new byte[length];
            Marshal.Copy(pointer, bytes, 0, length);
            return bytes;
        }
        finally
        {
            GlobalUnlock(handle);
        }
    }

    private static bool TryWriteText(string text)
    {
        if (!OpenClipboard(IntPtr.Zero))
            throw new Win32Exception(Marshal.GetLastWin32Error(), "OpenClipboard");
        try
        {
            if (!EmptyClipboard())
                throw new Win32Exception(Marshal.GetLastWin32Error(), "EmptyClipboard");

            var handle = GlobalAlloc(GMEM_MOVEABLE, (nuint)checked((text.Length + 1) * 2));
            if (handle == IntPtr.Zero)
                throw new Win32Exception(Marshal.GetLastWin32Error(), "GlobalAlloc");

            var pointer = GlobalLock(handle);
            if (pointer == IntPtr.Zero)
            {
                GlobalFree(handle);
                throw new Win32Exception(Marshal.GetLastWin32Error(), "GlobalLock");
            }

            try
            {
                var chars = text.ToCharArray();
                Marshal.Copy(chars, 0, pointer, chars.Length);
                Marshal.WriteInt16(pointer, chars.Length * 2, 0);
            }
            finally
            {
                GlobalUnlock(handle);
            }

            if (SetClipboardData(CF_UNICODETEXT, handle) == IntPtr.Zero)
            {
                GlobalFree(handle);
                throw new Win32Exception(Marshal.GetLastWin32Error(), "SetClipboardData");
            }

            // 成功后内存所有权移交系统剪贴板，退出前不可 free。
            return true;
        }
        finally
        {
            CloseClipboard();
        }
    }

    [DllImport("user32.dll")]
    private static extern uint GetClipboardSequenceNumber();

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool OpenClipboard(IntPtr hWndNewOwner);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool CloseClipboard();

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool EmptyClipboard();

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool IsClipboardFormatAvailable(uint format);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern IntPtr GetClipboardData(uint format);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern IntPtr SetClipboardData(uint format, IntPtr hMem);

    [DllImport("user32.dll", EntryPoint = "RegisterClipboardFormatW", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern uint RegisterClipboardFormat(string lpszFormat);

    [DllImport("kernel32.dll")]
    private static extern IntPtr GlobalAlloc(uint uFlags, nuint dwBytes);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr GlobalLock(IntPtr hMem);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GlobalUnlock(IntPtr hMem);

    [DllImport("kernel32.dll")]
    private static extern IntPtr GlobalFree(IntPtr hMem);

    [DllImport("kernel32.dll")]
    private static extern nuint GlobalSize(IntPtr hMem);
}

/// <summary>BITMAPV5HEADER 布局与 DIB→BGRA 转换（CF_DIBV5 读写共用）。</summary>
[StructLayout(LayoutKind.Sequential)]
internal struct BITMAPV5HEADER
{
    public const uint StructSize = 124;
    private const uint BI_RGB = 0;
    private const uint BI_BITFIELDS = 3;
    private const uint LCS_sRGB = 0x73524742;
    private const uint LCS_GM_IMAGES = 4;

    private uint bV5Size;
    private uint bV5Width;
    private uint bV5Height;
    private ushort bV5Planes;
    private ushort bV5BitCount;
    private uint bV5Compression;
    private uint bV5SizeImage;
    private int bV5XPelsPerMeter;
    private int bV5YPelsPerMeter;
    private uint bV5ClrUsed;
    private uint bV5ClrImportant;
    private uint bV5RedMask;
    private uint bV5GreenMask;
    private uint bV5BlueMask;
    private uint bV5AlphaMask;
    private uint bV5CSType;
    private uint EndpointsX1;
    private uint EndpointsY1;
    private uint EndpointsZ1;
    private uint EndpointsX2;
    private uint EndpointsY2;
    private uint EndpointsZ2;
    private uint EndpointsX3;
    private uint EndpointsY3;
    private uint EndpointsZ3;
    private uint bV5GammaRed;
    private uint bV5GammaGreen;
    private uint bV5GammaBlue;
    private uint bV5Intent;
    private uint bV5ProfileData;
    private uint bV5ProfileSize;
    private uint bV5Reserved;

    /// <summary>写出 CF_DIBV5 写板所需的 124 字节头（32bpp BGRA、bottom-up 正高度、sRGB 意图）。</summary>
    public static void WriteDibHeader(nint destination, int width, int height, int imageSize)
    {
        var header = new BITMAPV5HEADER
        {
            bV5Size = StructSize,
            bV5Width = (uint)width,
            bV5Height = (uint)height,
            bV5Planes = 1,
            bV5BitCount = 32,
            bV5Compression = BI_BITFIELDS,
            bV5SizeImage = (uint)imageSize,
            bV5RedMask = 0x00FF0000,
            bV5GreenMask = 0x0000FF00,
            bV5BlueMask = 0x000000FF,
            bV5AlphaMask = 0xFF000000,
            bV5CSType = LCS_sRGB,
            bV5Intent = LCS_GM_IMAGES,
        };
        Marshal.StructureToPtr(header, destination, fDeleteOld: false);
    }
}

/// <summary>DIB（BITMAPINFOHEADER/BITMAPV4HEADER/BITMAPV5HEADER）读取解析：24/32bpp → top-down BGRA。</summary>
internal static class DibV5Converter
{
    /// <summary>
    /// DIB 负载 → top-down 32bpp BGRA。支持 32bpp（BI_RGB/BI_BITFIELDS，掩码默认
    /// B,G,R,X；alpha 通道全 0 时兜底为不透明——GetDIBits 常写全 0 alpha）与
    /// 24bpp BI_RGB；行序 bottom-up 自动翻正。其他形态返回 null（Try 语义）。
    /// </summary>
    public static (int Width, int Height, byte[] Pixels)? TryDibToTopDownBgra(ReadOnlySpan<byte> dib)
    {
        if (dib.Length < 40)
            return null;

        var headerSize = BinaryPrimitives.ReadInt32LittleEndian(dib[..4]);
        if (headerSize is < 40 or > 124 || dib.Length < headerSize)
            return null;

        var width = BinaryPrimitives.ReadInt32LittleEndian(dib.Slice(4, 4));
        var signedHeight = BinaryPrimitives.ReadInt32LittleEndian(dib.Slice(8, 4));
        var bitCount = BinaryPrimitives.ReadUInt16LittleEndian(dib.Slice(14, 2));
        var compression = BinaryPrimitives.ReadUInt32LittleEndian(dib.Slice(16, 4));
        var colorUsed = BinaryPrimitives.ReadUInt32LittleEndian(dib.Slice(32, 4));
        if (width <= 0 || signedHeight == 0)
            return null;

        var topDown = signedHeight < 0;
        var height = Math.Abs(signedHeight);
        if ((long)width * height > 100_000_000)
            return null;

        uint redMask = 0x00FF0000, greenMask = 0x0000FF00, blueMask = 0x000000FF, alphaMask = 0;
        var maskOffset = 0;
        if (compression == 3 && bitCount == 32)
        {
            if (headerSize >= 52)
            {
                redMask = BinaryPrimitives.ReadUInt32LittleEndian(dib.Slice(40, 4));
                greenMask = BinaryPrimitives.ReadUInt32LittleEndian(dib.Slice(44, 4));
                if (headerSize >= 56)
                    alphaMask = BinaryPrimitives.ReadUInt32LittleEndian(dib.Slice(48, 4));
            }
            else
            {
                maskOffset = 12;
                if (dib.Length < headerSize + 12)
                    return null;
                redMask = BinaryPrimitives.ReadUInt32LittleEndian(dib.Slice(headerSize, 4));
                greenMask = BinaryPrimitives.ReadUInt32LittleEndian(dib.Slice(headerSize + 4, 4));
            }
        }
        else if (compression != 0)
        {
            return null;
        }

        var pixelOffset = headerSize + maskOffset + (int)(colorUsed * 4);
        if (dib.Length < pixelOffset)
            return null;

        var stride = bitCount == 32 ? width * 4 : (width * 3 + 3) & ~3;
        var needed = (long)stride * height;
        if (dib.Length - pixelOffset < needed)
            return null;

        var output = new byte[width * height * 4];
        var sawAlpha = false;
        for (var row = 0; row < height; row++)
        {
            var sourceRow = topDown ? row : height - 1 - row;
            var source = pixelOffset + sourceRow * stride;
            var target = row * width * 4;
            if (bitCount == 32)
            {
                for (var x = 0; x < width; x++)
                {
                    var pixel = BinaryPrimitives.ReadUInt32LittleEndian(dib.Slice(source + x * 4, 4));
                    var red = ExtractChannel(pixel, redMask);
                    var green = ExtractChannel(pixel, greenMask);
                    var blue = ExtractChannel(pixel, blueMask);
                    var alpha = alphaMask != 0 ? ExtractChannel(pixel, alphaMask) : (byte)255;
                    if (alpha != 0)
                        sawAlpha = true;
                    output[target + x * 4] = blue;
                    output[target + x * 4 + 1] = green;
                    output[target + x * 4 + 2] = red;
                    output[target + x * 4 + 3] = alpha;
                }
            }
            else
            {
                for (var x = 0; x < width; x++)
                {
                    output[target + x * 4] = dib[source + x * 3];
                    output[target + x * 4 + 1] = dib[source + x * 3 + 1];
                    output[target + x * 4 + 2] = dib[source + x * 3 + 2];
                    output[target + x * 4 + 3] = 255;
                }
            }
        }

        // alpha 通道全 0：多数拷贝源未维护 alpha，兜底为不透明。
        if (bitCount == 32 && !sawAlpha)
            for (var i = 3; i < output.Length; i += 4)
                output[i] = 255;

        return (width, height, output);

        static byte ExtractChannel(uint pixel, uint mask)
        {
            if (mask == 0)
                return 0;
            // 掩码右对齐后取值；非连续掩码按最高位对齐（PNG 只承载连续通道）。
            var shift = BitOperations.TrailingZeroCount(mask);
            return (byte)((pixel & mask) >>> shift);
        }
    }
}
