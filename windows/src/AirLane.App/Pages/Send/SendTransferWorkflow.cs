namespace AirLane.Pages.Send;

union OutgoingOverlayUpdate(
    OutgoingOverlayUpdate.Pending,
    OutgoingOverlayUpdate.AwaitingPin)
{
    public sealed record Pending;

    public sealed record AwaitingPin(OutgoingPinPrompt Prompt);
}
