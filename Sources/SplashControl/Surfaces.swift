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

extension Color {
  static let surface = Color(nsColor: Surfaces.window)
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
