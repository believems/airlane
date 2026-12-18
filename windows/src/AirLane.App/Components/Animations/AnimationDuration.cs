namespace AirLane.Components.Animations;

/// <summary>
/// 合成动画时长下限语义（全部动画挂点的统一口径）：合成
/// KeyFrameAnimation.Duration 须 >= 1ms——TimeSpan.Zero 是非法值，挂载期
/// 抛 ArgumentException（"An invalid Duration is specified. It must be
/// >= 1ms and <= 24 days"）→ Reactor 错误恢复整树重挂清态（drop 反馈条
/// 实测根因）。XAML 隐式 transition（Scalar/Vector3Transition）接受
/// Zero，但「瞬时」档统一以 <see cref="Instant"/> 表达（视觉等价），
/// 同口径消同型隐患。所有动画时长一律经 <see cref="ClampMinimum"/> 归一。
/// </summary>
internal static class AnimationDuration
{
    /// <summary>合法下限（合成 KeyFrameAnimation.Duration 的最小值）。</summary>
    internal static readonly TimeSpan Minimum = TimeSpan.FromMilliseconds(1);

    /// <summary>「瞬时」档：1ms（视觉等价零时长且对两层 API 均合法）。</summary>
    internal static readonly TimeSpan Instant = Minimum;

    /// <summary>钳到合法下限（负值/零/亚毫秒 → 1ms；合法值原样通过）。</summary>
    internal static TimeSpan ClampMinimum(TimeSpan duration) =>
        duration < Minimum ? Minimum : duration;
}
