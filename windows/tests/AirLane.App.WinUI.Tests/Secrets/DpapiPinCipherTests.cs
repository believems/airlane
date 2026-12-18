using AirLane.Services.Secrets;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// DPAPI PIN 密封契约：真 DPAPI（同用户测试进程）round-trip、前缀自描述
/// 判据、垃圾 base64/解密失败返回 null 不抛、保护失败以 null 上浮（「明文
/// 永不落盘」由调用方不写盘承接）。失败形态经 Protect/Unprotect 替身注入。
/// </summary>
[TestClass]
[TestCategory("Unit")]
public sealed class DpapiPinCipherTests
{
    [TestMethod]
    public void RoundTripSealsAndUnsealsThroughRealDpapi()
    {
        var sealedPin = DpapiPinCipher.Encrypt("device-secret-1234");

        Assert.IsNotNull(sealedPin, "同用户进程内 CryptProtectData 必须成功。");
        Assert.IsTrue(sealedPin.StartsWith("dpapi:v1:", StringComparison.Ordinal), "落盘形态带自描述前缀。");
        Assert.IsTrue(DpapiPinCipher.IsEncrypted(sealedPin));
        Assert.AreEqual("device-secret-1234", DpapiPinCipher.Decrypt(sealedPin), "CryptUnprotectData 还原明文。");
    }

    [TestMethod]
    public void PlaintextAndNullValuesAreNotSealedForm()
    {
        Assert.IsFalse(DpapiPinCipher.IsEncrypted(null));
        Assert.IsFalse(DpapiPinCipher.IsEncrypted(string.Empty));
        Assert.IsFalse(DpapiPinCipher.IsEncrypted("1234"), "明文 PIN 不是密封形态（迁移层判据）。");
        Assert.IsNull(DpapiPinCipher.Decrypt("1234"), "前缀不符返回 null（明文判别交迁移层）。");
        Assert.IsNull(DpapiPinCipher.Decrypt(null));
    }

    /// <summary>垃圾 base64 与合法 base64 的垃圾密文都返回 null 不抛（fail-open 判别交迁移层）；Win32 错误码仅真 DPAPI 失败携带。</summary>
    [TestMethod]
    public void GarbageSealedValuesReturnNullWithoutThrowing()
    {
        Assert.IsNull(DpapiPinCipher.Decrypt("dpapi:v1:!!!not-base64!!!", out var base64Error));
        Assert.IsNull(base64Error, "垃圾 base64 无本机调用即无错误码。");
        Assert.IsNull(DpapiPinCipher.Decrypt("dpapi:v1:" + Convert.ToBase64String([1, 2, 3, 4]), out var dpapiError),
            "合法 base64 的非 DPAPI 密文在 CryptUnprotectData 失败后归 null。");
        Assert.IsNotNull(dpapiError, "真 DPAPI 失败携带 GetLastError 码。");
    }

    /// <summary>DPAPI 调用替身：保护失败 Encrypt 归 null、解保护失败 Decrypt 归 null（不抛、无错误码）。</summary>
    [TestMethod]
    public void DpapiFailuresSurfaceAsNullThroughTheOverrides()
    {
        try
        {
            DpapiPinCipher.ProtectOverride = static _ => null;
            Assert.IsNull(DpapiPinCipher.Encrypt("secret"));

            DpapiPinCipher.ProtectOverride = null;
            DpapiPinCipher.UnprotectOverride = static _ => null;
            var sealedPin = DpapiPinCipher.Encrypt("secret");
            Assert.IsNotNull(sealedPin);
            Assert.IsNull(DpapiPinCipher.Decrypt(sealedPin, out var overrideError));
            Assert.IsNull(overrideError, "替身失败无本机调用即无错误码。");
        }
        finally
        {
            DpapiPinCipher.ProtectOverride = null;
            DpapiPinCipher.UnprotectOverride = null;
        }
    }
}
