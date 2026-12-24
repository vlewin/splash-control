import AppKit
import SwiftUI

/// The two window-level surfaces (DESIGN.md `surface` / `surface-card`).
///
/// macOS 26 tints the system window background with the desktop image in dark
/// mode, which read brown behind this UI. Dark pins both to fixed navy; light
/// keeps the system colours, so light mode is untouched.
enum Surfaces {
  /// Window background. `AppDelegate` also assigns it to the dashboard
  /// `NSWindow`, so the titlebar and toolbar stop tinting with it.
  static let window = NSColor(name: nil) {
    isDark($0) ? navy(0x17_21_2B) : .windowBackgroundColor
  }

  /// Toolbar tab-pill fill (DESIGN.md `surface-card`). Dark pins the navy
  /// card colour the pill draws itself; light is `.clear`, so the pill keeps
  /// the system glass look untouched there.
  static let pillBackground = NSColor(name: nil) {
    isDark($0) ? navy(0x1E_2D_3B) : .clear
  }

  /// Hairline stroke around the toolbar pill: white at 6 % in dark only.
  static let pillHairline = NSColor(name: nil) {
    isDark($0) ? NSColor.white.withAlphaComponent(0.06) : .clear
  }

  /// Selected toolbar segment bevel: white at 10 % in dark only
  /// (DESIGN.md `surface-control`), `.clear` in light so the system look
  /// stays. Applied through `NSSegmentedControl.selectedSegmentBezelColor`.
  static let pillSelection = NSColor(name: nil) {
    isDark($0) ? NSColor.white.withAlphaComponent(0.10) : .clear
  }

  /// `darkAqua` and its variants (high contrast, increase contrast).
  private static func isDark(_ appearance: NSAppearance) -> Bool {
    appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
  }

  private static func navy(_ rgb: UInt32) -> NSColor {
    NSColor(
      srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
      blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
  }
}

/// Container card fill (DESIGN.md `surface-card`). Resolved from the SwiftUI
/// colour scheme, not from the system appearance: light is exactly the
/// `.background.secondary` it replaces, dark is the fixed navy. An `NSColor`
/// provider resolved against the process appearance instead, so offscreen
/// renders (SnapView) drew the light fill grey whenever the system was light.
struct SurfaceCardStyle: ShapeStyle {
  func resolve(in environment: EnvironmentValues) -> AnyShapeStyle {
    environment.colorScheme == .dark
      ? AnyShapeStyle(Color(red: 0x1E / 255, green: 0x2D / 255, blue: 0x3B / 255))
      : AnyShapeStyle(BackgroundStyle().secondary)
  }
}

extension ShapeStyle where Self == SurfaceCardStyle {
  static var surfaceCard: SurfaceCardStyle { SurfaceCardStyle() }
}

/// The one yellow in the app (DESIGN.md § 2.10): heat "Moderate", `#ffd60a`
/// in dark and `#a87900` in light. Resolved from a view's colour scheme like
/// `SurfaceCardStyle`, so an offscreen render matches the appearance it is
/// given instead of the process one.
enum HeatPalette {
  static func moderate(_ scheme: ColorScheme) -> Color {
    scheme == .dark
      ? Color(red: 0xFF / 255, green: 0xD6 / 255, blue: 0x0A / 255)
      : Color(red: 0xA8 / 255, green: 0x79 / 255, blue: 0x00 / 255)
  }
}
