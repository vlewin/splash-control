import SplashControlKit
import SwiftUI

/// RUN LOG card of the Coding sub-tab's running view (mockup State 3/3b):
/// tails `<jobDir>/job.log` on the engine's ~2 s poll tick — every `live`
/// update re-renders the card, which re-reads the tail, so no separate
/// timer. The log body is a fixed 180 pt in both expand states (collapsed:
/// the last 6 lines top-aligned, padded when fewer; expanded: a scroll
/// region pinned to the bottom), so expand/collapse never changes the
/// card's height or the window's size (DESIGN.md § 2.9).
struct CodingBenchLogCard: View {
  @Environment(\.uiScale) private var uiScale

  /// `<jobsDir>/<jobName>` while a run is in flight; nil otherwise.
  let jobDir: String?
  /// Latest live record: its trials feed the last-error summary, and its
  /// ~2 s refresh re-renders the card (and with it, re-reads the tail).
  let record: CodingBenchRecord?

  @State private var expanded = false
  /// Cleared when the reader scrolls up in the expanded region; new lines
  /// pin to the bottom again only while it is set.
  @State private var pinnedToBottom = true

  /// The body is this tall in BOTH expand states, and nothing inside it may
  /// scale the body's height with the line count.
  private static let bodyHeight: CGFloat = 180
  private static let collapsedLineCount = 6
  private static let expandedLineCount = 200

  private var f: ScaledFont { ScaledFont(s: uiScale) }

  var body: some View {
    let lines = tailLines
    return card {
      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .center, spacing: 12) {
          VStack(alignment: .leading, spacing: 2) {
            Text("RUN LOG")
              .font(f(.caption2, .bold))
              .foregroundStyle(.secondary)
            Text(cardSub)
              .font(f(.caption))
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
          Spacer(minLength: 12)
          Button(expanded ? "collapse" : "expand") {
            expanded.toggle()
          }
          .buttonStyle(.link)
        }
        if expanded {
          scrollRegion(lines)
        } else {
          collapsedBody(lines)
        }
      }
    }
  }

  private var cardSub: String {
    guard let summary = record.flatMap({ CodingBenchParser.lastErrorSummary($0.trials) }) else {
      return "job.log"
    }
    return "job.log · last error: \(summary)"
  }

  private var tailLines: [String] {
    guard let jobDir else { return [] }
    return CodingBenchEngine.tail(
      jobDir, lines: expanded ? Self.expandedLineCount : Self.collapsedLineCount)
  }

  /// Collapsed: the last 6 lines, top-aligned inside the fixed body and
  /// padded when fewer exist.
  private func collapsedBody(_ lines: [String]) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
        logLine(line, tinted: false)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .frame(height: Self.bodyHeight, alignment: .top)
  }

  /// Expanded: the longer tail in a fixed-height scroll region, pinned to
  /// the bottom as lines append unless the reader scrolled up.
  private func scrollRegion(_ lines: [String]) -> some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 2) {
          ForEach(lines.indices, id: \.self) { index in
            logLine(lines[index], tinted: Self.isTinted(lines[index])).id(index)
          }
        }
      }
      .frame(height: Self.bodyHeight)
      .onAppear {
        pinnedToBottom = true
        scrollToBottom(lines, proxy)
      }
      .onChange(of: lines) {
        guard pinnedToBottom else { return }
        scrollToBottom(lines, proxy)
      }
      .onScrollGeometryChange(for: ScrollSignal.self) { geo in
        let maxOffset = geo.contentSize.height - geo.containerSize.height
        return ScrollSignal(
          offset: geo.contentOffset.y, atBottom: geo.contentOffset.y >= maxOffset - 24)
      } action: { oldValue, newValue in
        // Re-pin at the bottom; only a real upward scroll unpins — appended
        // lines grow the content below without moving the reader.
        if newValue.atBottom {
          pinnedToBottom = true
        } else if newValue.offset < oldValue.offset - 2 {
          pinnedToBottom = false
        }
      }
    }
  }

  private func scrollToBottom(_ lines: [String], _ proxy: ScrollViewProxy) {
    guard let last = lines.indices.last else { return }
    proxy.scrollTo(last, anchor: .bottom)
  }

  /// State 3b tint rule: harbor's one-line failure classification —
  /// "Command failed" then "Classified failed command as …". Everything
  /// else stays secondary.
  private static func isTinted(_ line: String) -> Bool {
    line.hasPrefix("Classified failed command as") || line == "Command failed"
  }

  private func logLine(_ text: String, tinted: Bool) -> some View {
    Text(text)
      .font(f(size: 11, design: .monospaced))
      .foregroundStyle(tinted ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
      .lineLimit(1)
      .truncationMode(.tail)
      .frame(maxWidth: .infinity, alignment: .leading)
  }

  // Same chrome as CodingBenchView's cards; each card file keeps its own
  // copy (one concern per file — see ModelPresetsCard).
  private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    content()
      .padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(.surfaceCard, in: RoundedRectangle(cornerRadius: 12))
      .overlay(
        RoundedRectangle(cornerRadius: 12)
          .stroke(Color.primary.opacity(0.06), lineWidth: 0.5))
  }
}

/// Scroll geometry distilled to what the pin logic needs: the reader's
/// vertical offset, and whether the content is scrolled to its bottom.
private struct ScrollSignal: Equatable {
  let offset: CGFloat
  let atBottom: Bool
}
