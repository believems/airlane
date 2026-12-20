namespace AirLane.Application;

/// <summary>
/// Stable registrations and cross-process contracts, not display names.
/// Keep these compatible with existing installations and Package.appxmanifest.
/// </summary>
public static class AppIntegrationIds
{
    public const string ProtocolScheme = "airlane";
    public const string StartupTaskId = "AirLaneStartup";
    public const string StartupRegistryValue = "AirLane";
    public const string DesktopExecutableName = "AirLane.exe";
    public const string DesktopPackageName = "AirLane.App";
    public const string PackageApplicationId = "App";
    public const string PrimaryInstanceKey = "AirLane.Primary";
    public const string PrimaryInstanceMutex = @"Local\AirLane.App.Primary";
    public const string ActivationCommandEvent = @"Local\AirLane.ActivationCommand";
    public const string WindowRestoreEvent = @"Local\AirLane.WindowRestore";
    public const string ShareIngestedEvent = @"Local\AirLane.ShareIngested";
    public const string ExplorerShareEvent = @"Local\AirLane.ExplorerShare";
    public const string RunningMutex = @"Local\AirLane.App.Running";
    public const string WidgetCommandEvent = @"Local\AirLane.WidgetCommand";
    public const string WidgetDefinitionId = "AirLane_Receive";
    public const string ExplorerFavoriteIdPrefix = "AirLane.ExplorerFavorite:";
    public const string CliPipePrefix = "AirLane.Cli.";
    public const string SendToOwnershipMarker = "AirLane Send To integration";
    public const string SendToShortcutName = "AirLane.lnk";
    public const string PeopleContactListName = "AirLane favorites";
}
