import Foundation

/// The geometry around the Ask panel: how wide the window is when the panel
/// opens, how it comes back, and where the window may sit on screen.
///
/// Every rule is a number over numbers — no window, no zoom environment, no
/// screen — so the arithmetic is assertable on its own. Widths are in points
/// and already include the zoom step; the caller passes `scale` because a
/// toolbar does not carry `environment(\.uiScale)`.
public enum AskPanelLayout {
  /// The panel itself and the window it sits beside.
  private static let panelBase = 320.0
  private static let windowBase = 880.0
  /// The tab bar never gets narrower than this, so a close cannot shrink the
  /// window below it.
  private static let tabBase = 760.0
  /// Only ever applies when the panel is open.
  private static let tabOpenBase = 380.0
  /// Air between the window and the screen edge.
  private static let edgeMargin = 16.0
  /// How close to the visible screen edge a window may come.
  private static let inset = 8.0

  public static func panelWidth(scale: Double) -> Double {
    panelBase * scale
  }

  /// The width a fresh Ask window asks for: the dashboard plus the panel,
  /// never wider than the screen minus the edge margin.
  public static func windowWidth(open: Bool, scale: Double, visibleWidth: Double) -> Double {
    min((windowBase + (open ? panelBase : 0)) * scale, visibleWidth - edgeMargin)
  }

  /// Widening an existing window for the panel, clamped to the screen. A
  /// window already at the limit gets nothing; it is never made narrower.
  public static func openedWidth(current: Double, scale: Double, visibleWidth: Double) -> Double {
    max(current, min(current + panelWidth(scale: scale), visibleWidth - edgeMargin))
  }

  /// Undoing an open: subtract what opening actually added, which on a small
  /// screen is less than the panel width. Never below the tab bar's minimum.
  public static func closedWidth(current: Double, added: Double) -> Double {
    max(current - added, tabBase)
  }

  /// Keep the left edge, then push the window back if its right edge would
  /// cross the visible screen; never past the left edge either.
  public static func originX(
    x: Double, width: Double, visibleMinX: Double, visibleMaxX: Double
  ) -> Double {
    max(min(x, visibleMaxX - inset - width), visibleMinX + inset)
  }

  /// The narrowest the tab bar may be, so it and the panel fit side by side.
  public static func tabMinWidth(open: Bool, scale: Double, visibleWidth: Double) -> Double {
    if !open { return tabBase }
    return max(tabOpenBase, min(tabBase, visibleWidth - edgeMargin - panelWidth(scale: scale)))
  }
}
