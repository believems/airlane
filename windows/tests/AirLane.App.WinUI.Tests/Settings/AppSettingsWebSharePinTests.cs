using AirLane.Services.Settings;
using Microsoft.VisualStudio.TestTools.UnitTesting;

namespace AirLane.App.WinUI.Tests;

/// <summary>
/// Web 分享口令持久化（AppSettingsStore.WebSharePin）：明文字段往返（无
/// DPAPI 语义——对端浏览器需可输入）、空白归 null、旧档缺字段回落未配置。
/// </summary>
[TestClass]
[TestCategory("Unit")]
[DoNotParallelize]
public sealed class AppSettingsWebSharePinTests
{
    private string? _directory;

    [TestInitialize]
    public void SetUp()
    {
        _directory = Path.Combine(Path.GetTempPath(), $"airlane-websharepin-{Guid.NewGuid():N}");
        Directory.CreateDirectory(_directory);
        AppSettingsStore.FilePathOverride = Path.Combine(_directory, "settings.json");
    }

    [TestCleanup]
    public void TearDown()
    {
        AppSettingsStore.FilePathOverride = null;
        if (_directory is not null)
            Directory.Delete(_directory, recursive: true);
    }

    [TestMethod]
    public void WebSharePinRoundTripsInPlaintext()
    {
        AppSettingsStore.Save(AppSettings.Default with { WebSharePin = "BtNqca" });

        // 冷读重载（FilePathOverride 写即失效缓存→重读盘档）。
        AppSettingsStore.FilePathOverride = Path.Combine(_directory!, "settings.json");
        var loaded = AppSettingsStore.Load();

        Assert.AreEqual("BtNqca", loaded.WebSharePin, "明文字段往返（浏览器可输入语义，不密封）。");
        var file = File.ReadAllText(AppSettingsStore.FilePathOverride!);
        Assert.Contains("\"WebSharePin\": \"BtNqca\"", file, StringComparison.Ordinal);
    }

    [TestMethod]
    public void BlankWebSharePinNormalizesToUnset()
    {
        File.WriteAllText(
            AppSettingsStore.FilePathOverride!,
            "{\"webSharePin\": \"   \"}");
        var loaded = AppSettingsStore.Load();
        Assert.IsNull(loaded.WebSharePin, "空白串归未配置。");
    }

    [TestMethod]
    public void LegacySettingsWithoutTheFieldStayUnset()
    {
        File.WriteAllText(AppSettingsStore.FilePathOverride!, "{}");
        Assert.IsNull(AppSettingsStore.Load().WebSharePin);
    }

    [TestMethod]
    public void GeneratorProducesUnambiguousUrlSafePins()
    {
        var pin = Services.WebShare.WebSharePinGenerator.Generate(6);
        Assert.AreEqual(6, pin.Length);
        for (var round = 0; round < 50; round++)
        {
            var candidate = Services.WebShare.WebSharePinGenerator.Generate(12);
            Assert.AreEqual(12, candidate.Length);
            foreach (var character in candidate)
            {
                Assert.IsTrue(char.IsAsciiLetterOrDigit(character), "无歧义字母表（无符号/URL 保留字符）。");
                // 剔除 0/O/I/l/1（0/1 不在字母表内，小写 o 无同形冲突对象故保留）。
                Assert.IsFalse(character is 'O' or 'I' or 'l' or '0' or '1', "剔除易混淆字符。");
            }
        }

        // 长度钳制（4-16）。
        Assert.AreEqual(4, Services.WebShare.WebSharePinGenerator.Generate(1).Length);
        Assert.AreEqual(16, Services.WebShare.WebSharePinGenerator.Generate(99).Length);
    }
}
