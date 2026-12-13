import SwiftUI

/// Settings control widths (DESIGN.md §2.15). Selects in one card share a
/// token; text fields are sized by their content.
enum ControlWidth: CGFloat {
  case s = 80
  case m = 140
  case l = 220
  case xl = 320
}

extension View {
  /// Pins a Settings control to a width token, trailing-aligned so right
  /// edges form one column. The exact-width frame is what makes a menu
  /// Picker fill it; a maxWidth frame lets the Picker hug its label.
  func controlWidth(_ width: ControlWidth, scale: CGFloat) -> some View {
    frame(width: width.rawValue * scale, alignment: .trailing)
  }
}
