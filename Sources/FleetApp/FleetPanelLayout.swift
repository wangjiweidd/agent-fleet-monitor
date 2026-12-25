import AppKit

/// Shared dimensions for the popover, floating window and task cards.
enum FleetPanelLayout {
    static var width: CGFloat { min(960, (NSScreen.main?.visibleFrame.width ?? 1368) - 48) }
    static var primaryDialSize: CGFloat { min(82, max(64, (width - 160) / 8)) }
    static var groupDialSize: CGFloat { min(68, primaryDialSize * 0.8) }
    static let primaryDialStrokeWidth: CGFloat = 5
    static let groupDialStrokeWidth: CGFloat = 4
    static let taskColumns = 4
    static let tasksPerPage = 12
    static let taskTileHeight: CGFloat = 70
    static let cardPadding: CGFloat = 10
    static let primaryCardMinHeight: CGFloat = 178
    static let secondaryCardMinHeight: CGFloat = 116
}
