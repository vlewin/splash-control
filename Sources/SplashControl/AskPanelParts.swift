import SwiftUI

/// Building blocks shared by `AskFieldView` and `AskPanelView`. Every font goes
/// through `ScaledFont`, so the panel follows the dashboard zoom; geometry stays
/// fixed, as in the other cards (§ 2.2).
func questionBubble(_ text: String, f: ScaledFont) -> some View {
  HStack {
    Spacer(minLength: 40)
    Text(text)
      .font(f(.callout))
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .background(Color.accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
  }
}

func note(
  _ icon: String, _ color: Color, _ title: String, _ text: String, f: ScaledFont
) -> some View {
  HStack(alignment: .top, spacing: 8) {
    Image(systemName: icon).font(f(.body)).foregroundStyle(color)
    VStack(alignment: .leading, spacing: 2) {
      Text(title).font(f(.callout, .semibold))
      Text(text)
        .font(f(.callout))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

func bodyText(_ text: String, f: ScaledFont, weight: Font.Weight = .regular) -> some View {
  Text(text)
    .font(f(.callout, weight))
    .fixedSize(horizontal: false, vertical: true)
}

func modelNote(f: ScaledFont) -> some View {
  HStack(alignment: .firstTextBaseline, spacing: 6) {
    Image(systemName: "sparkles")
    Text("Written by your local model. It can be wrong.")
      .fixedSize(horizontal: false, vertical: true)
  }
  .font(f(.caption))
  .foregroundStyle(.secondary)
}

func sectionHeader(_ text: String, f: ScaledFont) -> some View {
  Text(text.uppercased())
    .font(f(.caption2, .bold))
    .foregroundStyle(.secondary)
}

func factRow(_ label: String, _ value: String, f: ScaledFont) -> some View {
  HStack {
    Text(label).foregroundStyle(.secondary)
    Spacer()
    Text(value).monospacedDigit()
  }
  .font(f(.callout))
}

func actionButton(
  _ title: String, f: ScaledFont, action: @escaping () -> Void
) -> some View {
  Button(action: action) {
    Text(title)
      .font(f(.callout, .medium))
      .foregroundStyle(Color.primary)
      .padding(.horizontal, 12)
      .padding(.vertical, 6)
      .background(Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
      .contentShape(RoundedRectangle(cornerRadius: 8))
  }
  .buttonStyle(.plain)
  .accessibilityLabel(title)
}

func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
  VStack(alignment: .leading, spacing: 8, content: content)
    .fixedSize(horizontal: false, vertical: true)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(16)
    .background(.surfaceCard, in: RoundedRectangle(cornerRadius: 12))
    .overlay(
      RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.06), lineWidth: 0.5))
}
