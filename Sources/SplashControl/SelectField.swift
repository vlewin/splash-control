import SwiftUI

/// A Settings select that is exactly its `ControlWidth` token wide.
///
/// A macOS 26 menu `Picker` sizes itself to its own label and ignores the
/// surrounding frame, so it hugs the row title instead of filling the token
/// (`ControlWidth.swift`). A `Menu` with a plain button style draws its own
/// label, and that label does honour the frame: the picker becomes the menu
/// content rather than the control. Same vector chrome as a zoomed text field,
/// so a select and a field in one row read as the same control.
struct SelectField<Value: Hashable>: View {
  @Binding var selection: Value
  let options: [(label: String, value: Value)]
  var width: ControlWidth = .l
  @Environment(\.uiScale) private var uiScale

  var body: some View {
    Menu {
      Picker("", selection: $selection) {
        ForEach(options, id: \.value) { option in
          Text(option.label).tag(option.value)
        }
      }
      .pickerStyle(.inline)
      .labelsHidden()
    } label: {
      HStack(spacing: 4) {
        Text(options.first { $0.value == selection }?.label ?? "")
          .lineLimit(1)
          .truncationMode(.tail)
        Spacer(minLength: 4)
        Image(systemName: "chevron.up.chevron.down")
          .imageScale(.small)
          .foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity)
      .contentShape(Rectangle())
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .zoomField()
    .controlWidth(width, scale: uiScale)
  }
}
