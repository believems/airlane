using LocalSendDotNet;

namespace AirLane.Pages.Devices;

sealed record DeviceDetailsPageProps(
    AppRuntimeState Runtime,
    LocalSendDevice Device,
    LocalSendNode? Node = null);
