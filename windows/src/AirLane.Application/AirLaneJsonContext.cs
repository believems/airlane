using System.Text.Json.Serialization;

namespace AirLane.Application;

[JsonSerializable(typeof(AirLaneSettings))]
[JsonSerializable(typeof(IosSharePayload))]
public sealed partial class AirLaneJsonContext : JsonSerializerContext;
