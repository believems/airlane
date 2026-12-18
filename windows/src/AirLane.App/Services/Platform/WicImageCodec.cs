using System.Runtime.InteropServices;
using System.Runtime.InteropServices.Marshalling;

namespace AirLane.Services.Platform;

/// <summary>
/// WIC（Windows Imaging Component）P/Invoke 转码层：PNG 编码、任意格式
/// 解码为 BGRA、非 PNG 图片负载归一为 PNG。选型报备见设计稿「决策记录」
/// 章（WIC vs WinRT BitmapDecoder，选定 WIC：剪贴板轮询链路跑在线程池
/// MTA 线程，WinRT Clipboard 在该语境有 RPC_E_WRONG_THREAD 实证先例，
/// WIC COM 全 API 家族无线程模型约束；与 probe 的 Win32 API 同属原生层
/// 单文件闭环）。GUID 与 vtable 序取自 Windows SDK wincodec.h，未消费的
/// 接口方法以占位声明保槽位序。
/// COM 形态为 [GeneratedComInterface] 源生成编组（Native AOT 不支持
/// ComImport RCW 运行时编组）：接口指针一律以 nint 直传（vtable 参数
/// 本质即指针值，语义等价），IStream 经 CreateStreamOnHGlobal 的 nint
/// 形态贯穿，激活走显式 CoCreateInstance + StrategyBasedComWrappers 桥
/// 取接口实例。
/// </summary>
static class WicImageCodec
{
    private static readonly Guid ContainerFormatPng = new("1B7CFAF4-713F-473C-BBCD-6137425FAEAF");
    private static readonly Guid PixelFormat32bppBgra = new("6FDDC324-4E03-4BFE-B185-3D77768DC90F");
    private static readonly Guid ClsidImagingFactory = new("CACAF262-9370-4615-A13B-9F5539DA4C0A");

    private const uint GMEM_MOVEABLE = 0x0002;
    private const uint CLSCTX_INPROC_SERVER = 0x1;
    private const int WicDecodeMetadataCacheOnDemand = 0;
    private const int WicBitmapEncoderNoCache = 2;
    private const int WicBitmapDitherTypeNone = 0;
    private const int WicBitmapPaletteTypeCustom = 0;

    /// <summary>
    /// 即时创建工厂实例（不做进程级缓存）：静态 COM 包装会在进程退出时由
    /// 终结器线程释放 COM 引用，此时套间可能已死导致访问冲突；转码非热路径，
    /// 每次创建的开销可忽略。显式 CoCreateInstance 激活，StrategyBasedComWrappers
    /// 为包装 AddRef 后归还调用方初始引用。
    /// </summary>
    private static IWICImagingFactory CreateFactory()
    {
        var clsid = ClsidImagingFactory;
        var iid = typeof(IWICImagingFactory).GUID;
        var hr = CoCreateInstance(ref clsid, 0, CLSCTX_INPROC_SERVER, ref iid, out var factoryPtr);
        if (hr != 0)
            throw new InvalidOperationException($"CoCreateInstance for WIC factory failed: 0x{hr:X8}");
        var wrappers = new StrategyBasedComWrappers();
        var factory = (IWICImagingFactory)wrappers.GetOrCreateObjectForComInstance(factoryPtr, CreateObjectFlags.None)!;
        Marshal.Release(factoryPtr);
        return factory;
    }

    /// <summary>
    /// 同步收口 COM 包装（FinalRelease 释放包装持有引用并阻断终器二次释放）：
    /// 在转码存续期释放，规避终器线程释放已死套间 COM 引用的竞态
    /// （testhost 退出期访问冲突先例）。
    /// </summary>
    private static void ReleaseComObject(object? comObject)
    {
        if (comObject is ComObject comObjectValue)
            comObjectValue.FinalRelease();
    }

    /// <summary>PNG 文件签名（读剪贴板注册 PNG 格式时校验负载形态）。</summary>
    public static bool HasPngSignature(ReadOnlySpan<byte> payload) =>
        payload.Length >= 8
        && payload[0] == 0x89 && payload[1] == 0x50 && payload[2] == 0x4E && payload[3] == 0x47
        && payload[4] == 0x0D && payload[5] == 0x0A && payload[6] == 0x1A && payload[7] == 0x0A;

    /// <summary>
    /// 非 PNG 图片负载归一为 PNG（接收写回统一口径：gif/bmp 等负载解码后
    /// 重编码 PNG，勿把原字节写进 PNG 槽位）；PNG 直通，解码失败返回 null。
    /// </summary>
    public static byte[]? TryNormalizeToPng(byte[] payload) =>
        HasPngSignature(payload) ? payload : TryReencodeAsPng(payload);

    private static byte[]? TryReencodeAsPng(byte[] payload)
    {
        var decoded = TryDecodeToBgra(payload);
        if (decoded is null)
            return null;
        return TryEncodePng(decoded.Value.Width, decoded.Value.Height, decoded.Value.Pixels);
    }

    /// <summary>把任意 WIC 可解码图片负载解码为 top-down 32bpp BGRA。</summary>
    public static (int Width, int Height, byte[] Pixels)? TryDecodeToBgra(byte[] payload)
    {
        if (payload.Length == 0)
            return null;

        var handle = GlobalAlloc(GMEM_MOVEABLE, (nuint)payload.Length);
        if (handle == IntPtr.Zero)
            return null;
        nint streamPtr = 0;
        IWICImagingFactory? factory = null;
        IWICBitmapDecoder? decoder = null;
        IWICBitmapFrameDecode? frame = null;
        IWICBitmapFormatConverter? converter = null;
        try
        {
            factory = CreateFactory();
            var pointer = GlobalLock(handle);
            if (pointer == IntPtr.Zero)
                return null;
            try
            {
                Marshal.Copy(payload, 0, pointer, payload.Length);
            }
            finally
            {
                GlobalUnlock(handle);
            }

            if (CreateStreamOnHGlobal(handle, fDeleteOnRelease: true, out streamPtr) != 0)
            {
                GlobalFree(handle);
                return null;
            }

            factory.CreateDecoderFromStream(streamPtr, 0, WicDecodeMetadataCacheOnDemand, out decoder);
            decoder.GetFrame(0, out frame);
            frame.GetSize(out var width, out var height);
            if (width == 0 || height == 0)
                return null;

            var stride = checked((int)width * 4);
            var pixels = new byte[stride * (int)height];

            // 源已是无 alpha 语义差异的 32bppBGRA（PNG 主路径直出）时直接拷贝，
            // 免一次格式转换；其他像素格式走 IWICBitmapFormatConverter 归一。
            frame.GetPixelFormat(out var sourceFormat);
            if (sourceFormat == PixelFormat32bppBgra)
            {
                frame.CopyPixels(0, (uint)stride, (uint)pixels.Length, pixels);
                return ((int)width, (int)height, pixels);
            }

            factory.CreateFormatConverter(out converter);
            var destinationFormat = PixelFormat32bppBgra;
            converter.Initialize(
                frame, ref destinationFormat, WicBitmapDitherTypeNone, 0, 0, WicBitmapPaletteTypeCustom);
            converter.CopyPixels(0, (uint)stride, (uint)pixels.Length, pixels);
            return ((int)width, (int)height, pixels);
        }
        catch (Exception exception)
        {
            AppDiagnostics.Report("Could not decode an image payload with WIC", exception);
            return null;
        }
        finally
        {
            // 深到浅收口：converter → frame → decoder → factory，流的初始引用
            // 最后收（fDeleteOnRelease 在最后一次 Release 释放 HGLOBAL）。
            ReleaseComObject(converter);
            ReleaseComObject(frame);
            ReleaseComObject(decoder);
            ReleaseComObject(factory);
            if (streamPtr != 0)
                Marshal.Release(streamPtr);
        }
    }

    /// <summary>把 top-down 32bpp BGRA 像素编码为 PNG。</summary>
    public static byte[]? TryEncodePng(int width, int height, byte[] bgra)
    {
        if (width <= 0 || height <= 0)
            return null;

        var stride = checked(width * 4);
        if (bgra.Length < stride * height)
            return null;

        nint streamPtr = 0;
        IWICImagingFactory? factory = null;
        IWICBitmapEncoder? encoder = null;
        IWICBitmapFrameEncode? frame = null;
        try
        {
            factory = CreateFactory();
            if (CreateStreamOnHGlobal(IntPtr.Zero, fDeleteOnRelease: true, out streamPtr) != 0)
                return null;

            var containerFormat = ContainerFormatPng;
            factory.CreateEncoder(containerFormat, 0, out encoder);
            encoder.Initialize(streamPtr, WicBitmapEncoderNoCache);
            encoder.CreateNewFrame(out frame, out _);
            frame.Initialize(0);
            frame.SetSize((uint)width, (uint)height);
            var pixelFormat = PixelFormat32bppBgra;
            frame.SetPixelFormat(ref pixelFormat);
            var pinned = Marshal.AllocHGlobal(bgra.Length);
            try
            {
                Marshal.Copy(bgra, 0, pinned, bgra.Length);
                frame.WritePixels((uint)height, (uint)stride, (uint)(stride * height), pinned);
            }
            finally
            {
                Marshal.FreeHGlobal(pinned);
            }
            frame.Commit();
            encoder.Commit();

            if (GetHGlobalFromStream(streamPtr, out var streamHandle) != 0)
                return null;
            var length = (int)GlobalSize(streamHandle);
            if (length <= 0)
                return null;
            var streamPointer = GlobalLock(streamHandle);
            if (streamPointer == IntPtr.Zero)
                return null;
            try
            {
                var png = new byte[length];
                Marshal.Copy(streamPointer, png, 0, length);
                return png;
            }
            finally
            {
                GlobalUnlock(streamHandle);
            }
        }
        catch (Exception exception)
        {
            AppDiagnostics.Report("Could not encode a PNG image with WIC", exception);
            return null;
        }
        finally
        {
            ReleaseComObject(frame);
            ReleaseComObject(encoder);
            ReleaseComObject(factory);
            if (streamPtr != 0)
                Marshal.Release(streamPtr);
        }
    }

    [DllImport("ole32.dll")]
    private static extern int CoCreateInstance(ref Guid rclsid, nint pUnkOuter, uint dwClsContext, ref Guid riid, out nint ppv);

    [DllImport("ole32.dll")]
    private static extern int CreateStreamOnHGlobal(nint hGlobal, bool fDeleteOnRelease, out nint stream);

    [DllImport("ole32.dll")]
    private static extern int GetHGlobalFromStream(nint stream, out nint hGlobal);

    [DllImport("kernel32.dll", EntryPoint = "GlobalAlloc", SetLastError = true)]
    private static extern nint GlobalAlloc(uint uFlags, nuint dwBytes);

    [DllImport("kernel32.dll", EntryPoint = "GlobalSize")]
    private static extern nuint GlobalSize(nint hMem);

    [DllImport("kernel32.dll", EntryPoint = "GlobalLock", SetLastError = true)]
    private static extern nint GlobalLock(nint hMem);

    [DllImport("kernel32.dll", EntryPoint = "GlobalUnlock")]
    private static extern bool GlobalUnlock(nint hMem);

    [DllImport("kernel32.dll", EntryPoint = "GlobalFree")]
    private static extern nint GlobalFree(nint hMem);
}

// ---------- WIC COM 接口：[GeneratedComInterface] 源生成编组（vtable 序照 wincodec.h） ----------

/// <summary>源图像接口（解码/转换/帧解码共基）。</summary>
[GeneratedComInterface, Guid("00000120-A8F2-4877-BA0A-FD2B6645FB94"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal partial interface IWICBitmapSource
{
    void GetSize(out uint width, out uint height);
    void GetPixelFormat(out Guid pixelFormat);
    void GetResolution(out double dpiX, out double dpiY);
    void CopyPalette(nint palette);
    // byte[] 必须显式 LPArray：默认编组是 SAFEARRAY，native 侧按 BYTE*
    // 直写会把 marshaler 的 SAFEARRAY 结构写坏（退出期堆破坏）。
    void CopyPixels(nint rectangle, uint stride, uint bufferSize,
        [MarshalAs(UnmanagedType.LPArray, SizeParamIndex = 2)] byte[] buffer);
}

/// <summary>帧解码接口（GetMetadataQueryReader/GetColorContexts/GetThumbnail 未消费，槽位经基接口已保）。</summary>
[GeneratedComInterface, Guid("3B16811B-6A43-4EC9-A813-3D930C13B940"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal partial interface IWICBitmapFrameDecode : IWICBitmapSource
{
}

/// <summary>像素格式转换接口。</summary>
[GeneratedComInterface, Guid("00000301-A8F2-4877-BA0A-FD2B6645FB94"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal partial interface IWICBitmapFormatConverter : IWICBitmapSource
{
    void Initialize(
        IWICBitmapSource source,
        ref Guid destinationFormat,
        int ditherType,
        nint palette,
        double alphaThreshold,
        int paletteType);
    void CanConvert(ref Guid sourceFormat, ref Guid destinationFormat, out int canConvert);
}

/// <summary>解码器接口（QueryCapability 等未消费方法占位保槽位序）。</summary>
[GeneratedComInterface, Guid("9EDDE9E7-8DEE-47EA-99DF-E6FAF2ED44BF"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal partial interface IWICBitmapDecoder
{
    void QueryCapability(nint stream, out uint capability);
    void Initialize(nint stream, int cacheOption);
    void GetContainerFormat(out Guid containerFormat);
    void GetDecoderInfo(out nint decoderInfo);
    void CopyPalette(nint palette);
    void GetMetadataQueryReader(out nint queryReader);
    void GetPreview(out nint preview);
    void GetColorContexts(uint count, nint colorContexts, out uint actualCount);
    void GetThumbnail(out nint thumbnail);
    void GetFrameCount(out uint count);
    void GetFrame(uint index, out IWICBitmapFrameDecode frame);
}

/// <summary>编码器接口（未消费方法占位保槽位序）。</summary>
[GeneratedComInterface, Guid("00000103-A8F2-4877-BA0A-FD2B6645FB94"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal partial interface IWICBitmapEncoder
{
    void Initialize(nint stream, int cacheOption);
    void GetContainerFormat(out Guid containerFormat);
    void GetEncoderInfo(out nint encoderInfo);
    void SetColorContexts(uint count, nint colorContexts);
    void SetPalette(nint palette);
    void SetThumbnail(nint thumbnail);
    void SetPreview(nint preview);
    void CreateNewFrame(out IWICBitmapFrameEncode frame, out nint encoderOptions);
    void Commit();
}

/// <summary>帧编码接口（未消费方法占位保槽位序）。</summary>
[GeneratedComInterface, Guid("00000105-A8F2-4877-BA0A-FD2B6645FB94"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal partial interface IWICBitmapFrameEncode
{
    void Initialize(nint encoderOptions);
    void SetSize(uint width, uint height);
    void SetResolution(double dpiX, double dpiY);
    void SetPixelFormat(ref Guid pixelFormat);
    void SetColorContexts(uint count, nint colorContexts);
    void SetPalette(nint palette);
    void SetThumbnail(nint thumbnail);
    void WritePixels(uint lineCount, uint stride, uint bufferSize, nint pixels);
    void WriteSource(IWICBitmapSource source, nint rectangle);
    void Commit();
}

/// <summary>WIC 工厂接口（CreateDecoderFromFilename 等未消费方法占位保槽位序）。</summary>
[GeneratedComInterface, Guid("EC5EC8A9-C395-4314-9C77-54D7A935FF70"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal partial interface IWICImagingFactory
{
    void CreateDecoderFromFilename([MarshalAs(UnmanagedType.LPWStr)] string filename, nint vendor, int desiredAccess, int metadataOptions, out IWICBitmapDecoder decoder);
    void CreateDecoderFromStream(nint stream, nint vendor, int metadataOptions, out IWICBitmapDecoder decoder);
    void CreateDecoderFromFileHandle(nint fileHandle, nint vendor, int metadataOptions, out IWICBitmapDecoder decoder);
    void CreateComponentInfo(ref Guid componentType, out nint componentInfo);
    void CreateDecoder(Guid containerFormat, nint vendor, out IWICBitmapDecoder decoder);
    void CreateEncoder(Guid containerFormat, nint vendor, out IWICBitmapEncoder encoder);
    void CreatePalette(out nint palette);
    void CreateFormatConverter(out IWICBitmapFormatConverter converter);
}
