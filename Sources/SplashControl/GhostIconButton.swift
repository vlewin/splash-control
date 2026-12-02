import SwiftUI

/// Shared icon-only action control. Idle ink is secondary; hover uses
/// DESIGN.md's `primary-hover` token (#0071E3). No animation: motion carries
/// work, not affordance (DESIGN.md §1).
struct GhostIconButton: View {
  let symbol: String
  let font: ScaledFont
  let help: String
  var disabled: Bool = false
  let action: () -> Void

  @State private var hovering = false

  var body: some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(font(.caption2))
        .foregroundStyle(hovering && !disabled ? Self.hover : Color.secondary)
    }
    .buttonStyle(.plain)
    .frame(width: 16, height: 16)
    .contentShape(Rectangle())
    .disabled(disabled)
    .onHover { hovering = $0 && !disabled }
    .help(help)
  }

  private static let hover = Color(red: 0, green: 113 / 255, blue: 227 / 255)
}
