using System.Text.Json;
using Microsoft.VisualStudio.TestTools.UnitTesting;
using AirLane.Cli;
using AirLane.Services.Settings;
using AirLane.Services.Transfers;

namespace AirLane.App.WinUI.Tests;

[TestClass]
public sealed class ReceiveAccessTests
{
    [TestMethod]
    public void EmptySettingsFallBackToFullAccessAndInvalidValuesKeepTheDefault()
    {
        var legacy = JsonSerializer.Deserialize("{}", AppSettingsJsonContext.Default.AppSettingsFile)!.ToSettings();
        Assert.AreEqual(ReceiveAccessMode.FullAccess, legacy.ReceiveAccess, "New installs follow the shared macOS full-access default.");

        var invalid = JsonSerializer.Deserialize(
            """{"ReceiveAccess":"surprise"}""",
            AppSettingsJsonContext.Default.AppSettingsFile)!.ToSettings();
        Assert.AreEqual(ReceiveAccessMode.FullAccess, invalid.ReceiveAccess);

        var caseInsensitive = JsonSerializer.Deserialize(
            """{"ReceiveAccess":"TRUSTED_ONLY"}""",
            AppSettingsJsonContext.Default.AppSettingsFile)!.ToSettings();
        // PropertyNameCaseInsensitive 只作用于属性名；值仍按 snake_case 小写解析。
        Assert.AreEqual(ReceiveAccessMode.TrustedOnly, caseInsensitive.ReceiveAccess);
    }

    [TestMethod]
    [DataRow("full_access", 3)]
    [DataRow("ask", 2)]
    [DataRow("trusted_only", 1)]
    [DataRow("off", 0)]
    public void AllFourModesRoundTripThroughJsonAndCli(string stored, int modeValue)
    {
        var mode = (ReceiveAccessMode)modeValue;
        var saved = CliSettings.Set(AppSettings.Default, "receive-access", stored, Environment.CurrentDirectory);
        Assert.AreEqual(mode, saved.ReceiveAccess);
        var json = JsonSerializer.Serialize(AppSettingsFile.FromSettings(saved), AppSettingsJsonContext.Default.AppSettingsFile);
        StringAssert.Contains(json, $@"""ReceiveAccess"": ""{stored}""", "Persisted values follow the shared snake_case protocol vocabulary.");
        var restored = JsonSerializer.Deserialize(json, AppSettingsJsonContext.Default.AppSettingsFile)!.ToSettings();
        Assert.AreEqual(mode, restored.ReceiveAccess);
    }

    [TestMethod]
    public void AccessAndAutoSaveSurviveTheSameSettingsSnapshotIndependently()
    {
        var settings = AppSettings.Default with
        {
            AutoSave = AutoSaveMode.On,
            ReceiveAccess = ReceiveAccessMode.Off,
        };
        var restored = JsonSerializer.Deserialize(
            JsonSerializer.Serialize(AppSettingsFile.FromSettings(settings), AppSettingsJsonContext.Default.AppSettingsFile),
            AppSettingsJsonContext.Default.AppSettingsFile)!.ToSettings();
        Assert.AreEqual(AutoSaveMode.On, restored.AutoSave);
        Assert.AreEqual(ReceiveAccessMode.Off, restored.ReceiveAccess);
    }

    [TestMethod]
    [DataRow(0, false, 2)]
    [DataRow(0, true, 2)]
    [DataRow(1, false, 2)]
    [DataRow(1, true, 0)]
    [DataRow(2, false, 1)]
    [DataRow(2, true, 0)]
    [DataRow(3, false, 0)]
    [DataRow(3, true, 0)]
    public void PolicyDecidesEveryModeAndTrustCombination(int accessValue, bool senderTrusted, int expectedValue)
    {
        Assert.AreEqual(
            (ReceiveAccessDecision)expectedValue,
            ReceiveAccessPolicy.Decide((ReceiveAccessMode)accessValue, senderTrusted));
    }

    [TestMethod]
    public void CliRejectsUnknownAccessValues()
    {
        try
        {
            CliSettings.Set(AppSettings.Default, "receive-access", "everyone", Environment.CurrentDirectory);
            Assert.Fail("An unknown access value must be rejected.");
        }
        catch (Exception exception)
        {
            StringAssert.Contains(exception.Message, "full_access", "The error must list the accepted values.");
        }
    }
}
