import SwiftUI

/// The shape-11 "changed — restart to apply" dot after a row label. FormRow
/// draws it from `changed`; the hand-rolled Allowed Hosts row (shape 5, label
/// top-aligned) uses it through SettingsView's flag lookup.
struct ChangedDot: View {
  var body: some View {
    Circle()
      .fill(Color.orange)
      .frame(width: 6, height: 6)
      .help("Changed — restart to apply")
  }
}

/// The two-column form row (DESIGN.md §2.6, drawn in docs/mockups/form-layout.html):
/// a fixed 200 pt label column that wraps, the control leading-aligned after the
/// 12 pt gap, and one caption line (status · subtitle) with any warning/error
/// under it, stacked 2 pt below the row, indented to the control column. A row
/// without any of those is label + control only — no empty caption slot (§2.6).
struct FormRow<Control: View>: View {
  @Environment(\.uiScale) private var uiScale
  @Environment(\.openURL) private var openURL

  let title: String
  let subtitle: String
  let status: String?
  let warning: String?
  let error: String?
  /// True while the saved value differs from the running server's (restart
  /// bar, docs/mockups/restart-bar.html): a small orange dot after the title.
  let changed: Bool

  private let control: () -> Control

  init(
    title: String, subtitle: String = "", status: String? = nil, warning: String? = nil,
    error: String? = nil, changed: Bool = false,
    @ViewBuilder control: @escaping () -> Control
  ) {
    self.title = title
    self.subtitle = subtitle
    self.status = status
    self.warning = warning
    self.error = error
    self.changed = changed
    self.control = control
  }

  private var f: ScaledFont { ScaledFont(s: uiScale) }

  var body: some View {
    let s = uiScale
    // One caption line: status first, joined with the subtitle by " · " (§2.6).
    let captionText = [status, subtitle].compactMap { $0 }.filter { !$0.isEmpty }
      .joined(separator: " · ")
    VStack(alignment: .leading, spacing: 2 * s) {
      HStack(alignment: .center, spacing: 12 * s) {
        // Dot hugs the title text (mockup .lb inline flow); the outer frame
        // keeps the 200 pt label column, so the control still starts at 212.
        HStack(spacing: 6 * s) {
          Text(title)
            .font(f(size: 13, weight: .semibold))
            .fixedSize(horizontal: false, vertical: true)
          if changed {
            ChangedDot()
          }
        }
        .frame(maxWidth: 200 * s, alignment: .leading)
        .frame(width: 200 * s, alignment: .leading)
        control()
        Spacer(minLength: 0)
      }
      .frame(minHeight: 24 * s, alignment: .center)
      VStack(alignment: .leading, spacing: 2 * s) {
        if !captionText.isEmpty {
          caption(captionText)
        }
        if let warning, !warning.isEmpty {
          Label(warning, systemImage: "exclamationmark.triangle.fill")
            .font(f(size: 11))
            .foregroundStyle(.orange)
        }
        if let error, !error.isEmpty {
          Label(error, systemImage: "xmark.circle.fill")
            .font(f(size: 11))
            .foregroundStyle(.red)
        }
      }
      .padding(.leading, 212 * s)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func caption(_ text: String) -> some View {
    // Markdown parsing lets a caption carry a link ([Memory →](splash://…));
    // links render in the accent color and open through the ambient openURL
    // action. Text that fails to parse falls back to plain text.
    let attributed = (try? AttributedString(markdown: text)) ?? AttributedString(text)
    let base = AnyView(
      Text(attributed)
        .font(f(size: 11))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true))
    // One named action per link, so a reader without a pointer can open it
    // through the ambient openURL.
    //
    // shortcut: the markdown link's own AXLink element still carries no action
    // and SwiftUI gives no way to add one, so a synthetic click on that element
    // stays inert — upgrade to real link views (a look change) when something
    // needs to drive these through System Events.
    return AnyView(
      Self.captionLinks(in: attributed).reduce(base) { view, link in
        AnyView(view.accessibilityAction(named: link.title) { openURL(link.url) })
      })
  }

  /// One entry per link run in a parsed caption, title and URL.
  private struct CaptionLink {
    let title: String
    let url: URL
  }

  private static func captionLinks(in text: AttributedString) -> [CaptionLink] {
    let characters = text.characters
    var links: [CaptionLink] = []
    for run in text.runs {
      if let url = run.link {
        links.append(CaptionLink(title: String(characters[run.range]), url: url))
      }
    }
    return links
  }
}
