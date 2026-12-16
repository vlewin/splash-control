import SwiftUI

/// Text field with a trailing action icon inside the same width token
/// (DESIGN.md §2.15): the icon sits at the trailing edge of the field, so the
/// whole control takes exactly the width a plain field of the same class
/// takes and right edges stay in one column.
struct IconField: View {
  let placeholder: String
  @Binding var text: String
  let icon: String
  let iconLabel: String
  let width: ControlWidth
  let scale: CGFloat
  let action: () -> Void

  var body: some View {
    HStack(spacing: 6) {
      TextField(placeholder, text: $text)
        .zoomField()
      Button(action: action) {
        Image(systemName: icon)
          .foregroundStyle(.secondary)
          .frame(width: 18 * scale, height: 18 * scale)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(iconLabel)
    }
    .controlWidth(width, scale: scale)
  }
}
