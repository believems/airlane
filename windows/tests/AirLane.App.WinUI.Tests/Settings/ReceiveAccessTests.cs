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
    [DataRow("On", "full_access", "full_access")]
    [DataRow("On", "ask", "ask")]
    [DataRow("On", "trusted_only", "trusted_only")]
    [DataRow("On", "off", "off")]
    [DataRow("Off", "full_access", "ask")]
    [DataRow("Off", "ask", "ask")]
    [DataRow("Off", "trusted_only", "trusted_only")]
    [DataRow("Off", "off", "off")]
    [DataRow("Favorites", "full_access", "ask")]
    [DataRow("Favorites", "ask", "ask")]
    [DataRow("Favorites", "trusted_only", "ask")]
    [DataRow("Favorites", "off", "ask")]
    // 旧 CLI set auto-save 1 允许数字串，按底层值解析为 Favorites。
    [DataRow("1", "full_access", "ask")]
    [DataRow("Banana", "full_access", "full_access")]
    public void LegacyAutoSaveMigratesOntoTheSingleAccessDimension(string legacyAutoSave, string storedAccess, string expectedAccess)
    {
        var legacy = JsonSerializer.Deserialize(
            $$"""{"AutoSave":"{{legacyAutoSave}}","ReceiveAccess":"{{storedAccess}}"}""",
            AppSettingsJsonContext.Default.AppSettingsFile)!.ToSettings();
        Assert.AreEqual(
            expectedAccess,
            ReceiveAccessStorage.ToValue(legacy.ReceiveAccess),
            $"legacy AutoSave={legacyAutoSave}; stored access={storedAccess}");
    }

    [TestMethod]
    [DataRow("Off", "ask")]
    [DataRow("Favorites", "ask")]
    public void LegacyAutoSaveWithoutTheAccessKeyMigratesFromTheFullAccessDefault(string legacyAutoSave, string expectedAccess)
    {
        var legacy = JsonSerializer.Deserialize(
            $$"""{"AutoSave":"{{legacyAutoSave}}"}""",
            AppSettingsJsonContext.Default.AppSettingsFile)!.ToSettings();
        Assert.AreEqual(
            expectedAccess,
            ReceiveAccessStorage.ToValue(legacy.ReceiveAccess),
            $"legacy AutoSave={legacyAutoSave}; stored access=<missing>");
    }

    [TestMethod]
    public void LegacyFavoritesOnlyCorrectsTheOnFormBeforeMapping()
    {
        var corrected = JsonSerializer.Deserialize(
            """{"AutoSave":"On","FavoritesOnly":true,"ReceiveAccess":"full_access"}""",
            AppSettingsJsonContext.Default.AppSettingsFile)!.ToSettings();
        Assert.AreEqual(ReceiveAccessMode.Ask, corrected.ReceiveAccess,
            "On+FavoritesOnly=true is the legacy Favorites form and maps to Ask.");
    }

    [TestMethod]
    public void RewrittenSnapshotsDropTheLegacyKeysAndKeepTheMigratedAccessStable()
    {
        var migrated = JsonSerializer.Deserialize(
            """{"AutoSave":"Off","ReceiveAccess":"full_access"}""",
            AppSettingsJsonContext.Default.AppSettingsFile)!.ToSettings();
        Assert.AreEqual(ReceiveAccessMode.Ask, migrated.ReceiveAccess, "Off+FullAccess conservatively migrates to Ask.");

        var json = JsonSerializer.Serialize(AppSettingsFile.FromSettings(migrated), AppSettingsJsonContext.Default.AppSettingsFile);
        Assert.IsFalse(json.Contains("\"AutoSave\"") || json.Contains("\"FavoritesOnly\""),
            "Rewritten snapshots must drop the removed keys.");
        var restored = JsonSerializer.Deserialize(json, AppSettingsJsonContext.Default.AppSettingsFile)!.ToSettings();
        Assert.AreEqual(ReceiveAccessMode.Ask, restored.ReceiveAccess,
            "Dropping the legacy keys must leave the migrated value stable on the next load.");
    }

    [TestMethod]
    public void SettingsWithoutTheLegacyKeysKeepTheFullAccessDefault()
    {
        var fresh = JsonSerializer.Deserialize("{}", AppSettingsJsonContext.Default.AppSettingsFile)!.ToSettings();
        Assert.AreEqual(ReceiveAccessMode.FullAccess, fresh.ReceiveAccess,
            "New installs follow the shared macOS full-access default.");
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

    [TestMethod]
    public void CliRejectsTheRemovedAutoSaveKey()
    {
        try
        {
            CliSettings.Set(AppSettings.Default, "auto-save", "on", Environment.CurrentDirectory);
            Assert.Fail("The removed auto-save key must be rejected as unknown.");
        }
        catch (Exception exception)
        {
            StringAssert.Contains(exception.Message, "auto-save", "The removed key must fall through to the unknown-key error.");
        }
    }
}
