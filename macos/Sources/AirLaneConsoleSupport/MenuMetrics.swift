import CoreGraphics

/// Shared geometry of the status menu. Every row and card view takes its
/// dimensions from this single source so the whole menu reads as one visual
/// system: one width, one height per row kind, one highlight shape.
public enum MenuMetrics {
    /// The single menu width; every row view spans the full width.
    public static let menuWidth: CGFloat = 296
    /// Height of a single-line device row inside the device card.
    public static let deviceRowHeight: CGFloat = 30
    /// Height of an action row or a bottom action row.
    public static let actionRowHeight: CGFloat = 28
    /// Height of the brand header block at the top of the menu.
    public static let brandHeaderHeight: CGFloat = 58
    /// Height of one row inside the in-progress transfer card.
    public static let transferRowHeight: CGFloat = 40
    /// Inner padding of the device card.
    public static let cardPadding: CGFloat = 3
    /// Corner radius of the device card.
    public static let cardCornerRadius: CGFloat = 10
    /// Horizontal inset of the in-row highlight.
    public static let highlightInsetX: CGFloat = 6
    /// Vertical inset of the in-row highlight.
    public static let highlightInsetY: CGFloat = 1
    /// Corner radius of the in-row highlight, shared by every row kind.
    public static let highlightCornerRadius: CGFloat = 6
}
