import CoreGraphics

/// Where a click landed on a device row in the status menu. Offline rows keep
/// the favorite and forget targets live — forgetting an unreachable device is
/// exactly the action that state calls for — while the row body only connects
/// an online device.
public enum DeviceRowHitTarget: Equatable, Sendable {
    case favoriteButton
    case forgetButton
    case rowBody
    case none
}

public enum DeviceRowHitTesting {
    /// The 16pt star control, right-most in the single-line row with a 12pt
    /// trailing margin.
    public static let favoriteButtonRect = CGRect(
        x: MenuMetrics.menuWidth - 28,
        y: (MenuMetrics.deviceRowHeight - 16) / 2,
        width: 16,
        height: 16
    )
    /// The 16pt close control, fixed 5pt to the left of the star so its
    /// placeholder never moves when the glyph hides.
    public static let forgetButtonRect = CGRect(
        x: favoriteButtonRect.minX - 21,
        y: (MenuMetrics.deviceRowHeight - 16) / 2,
        width: 16,
        height: 16
    )
    public static let hitTolerance: CGFloat = 8
    static let rowBounds = CGRect(x: 0, y: 0, width: MenuMetrics.menuWidth, height: MenuMetrics.deviceRowHeight)

    /// The star zone is checked first, so the star — the right-most control,
    /// rendered in every row state with the strongest click expectation —
    /// wins wherever the two tolerated zones overlap.
    public static func target(
        at point: CGPoint,
        canForget: Bool,
        hasFavorite: Bool
    ) -> DeviceRowHitTarget {
        guard rowBounds.contains(point) else { return .none }
        if hasFavorite {
            let zone = favoriteButtonRect.insetBy(dx: -hitTolerance, dy: -hitTolerance)
            if zone.contains(point) { return .favoriteButton }
        }
        if canForget {
            let zone = forgetButtonRect.insetBy(dx: -hitTolerance, dy: -hitTolerance)
            if zone.contains(point) { return .forgetButton }
        }
        return .rowBody
    }

    /// The enablement matrix per row state: an offline row blocks only the
    /// connect action, never the favorite or forget buttons.
    public static func isActionEnabled(_ target: DeviceRowHitTarget, stateOffline: Bool) -> Bool {
        switch target {
        case .favoriteButton, .forgetButton:
            return true
        case .rowBody:
            return !stateOffline
        case .none:
            return false
        }
    }
}
