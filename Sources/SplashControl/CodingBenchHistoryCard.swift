import SplashControlKit
import SwiftUI

/// Saved-runs list of the Coding sub-tab (mockup State 7): newest first,
/// every record in a vertical scroll view sized to five rows (the header
/// stays fixed above it). A row click — or its View link — selects
/// that record and re-renders the header and table above; selection never
/// reorders the list. Shown only when no run is in flight and the history is
/// non-empty (the caller decides that).
struct CodingBenchHistoryCard: View {
  @Environment(\.uiScale) private var uiScale

  /// Measured from the first row so the viewport tracks uiScale and the
  /// font's real line height; 0 until the first layout pass.
  @State private var rowHeight: CGFloat = 0

  /// Oldest first, exactly as the engine stores it; the card reverses.
  let records: [CodingBenchRecord]
  let selected: CodingBenchRecord?
  let onSelect: (CodingBenchRecord) -> Void
  let onRequestDelete: (CodingBenchRecord) -> Void

  private var f: ScaledFont { ScaledFont(s: uiScale) }

  private var whenColWidth: CGFloat { 104 * uiScale }
  private var agentColWidth: CGFloat { 84 * uiScale }
  private var numColWidth: CGFloat { 84 * uiScale }
  // 56 → 84 pt (mockup State 7): the action column gains the Delete link and
  // the Model column absorbs the delta.
  private var actionColWidth: CGFloat { 84 * uiScale }

  /// The scroll viewport fits this many rows; beyond that the list scrolls.
  private static let viewportRows = 5
  private static let rowSpacing: CGFloat = 8

  private var newestFirst: [CodingBenchRecord] { records.reversed() }

  /// Exactly as tall as the rows shown (never more than `viewportRows`),
  /// measured from the first row; 0 until it is measured.
  private var viewportHeight: CGFloat {
    guard rowHeight > 0 else { return 0 }
    let shown = min(newestFirst.count, Self.viewportRows)
    return CGFloat(shown) * rowHeight + CGFloat(shown - 1) * Self.rowSpacing
  }

  var body: some View {
    card {
      VStack(alignment: .leading, spacing: 8) {
        Text("SAVED RUNS (\(records.count))")
          .font(f(.caption2, .bold))
          .foregroundStyle(.secondary)
        header
        ScrollView {
          VStack(alignment: .leading, spacing: Self.rowSpacing) {
            ForEach(Array(newestFirst.enumerated()), id: \.offset) { offset, record in
              row(record)
                .onGeometryChange(for: CGFloat.self) {
                  $0.size.height
                } action: { height in
                  if offset == 0 { rowHeight = height }
                }
            }
          }
        }
        .frame(height: viewportHeight)
      }
    }
  }

  private var header: some View {
    HStack(spacing: 12) {
      Text("WHEN").frame(width: whenColWidth, alignment: .leading)
      Text("AGENT").frame(width: agentColWidth, alignment: .leading)
      Text("MODEL").frame(maxWidth: .infinity, alignment: .leading)
      Text("PASSED").frame(width: numColWidth, alignment: .trailing)
      Text("MEDIAN").frame(width: numColWidth, alignment: .trailing)
      Text("WALL").frame(width: numColWidth, alignment: .trailing)
      Text("").frame(width: actionColWidth, alignment: .leading)
    }
    .font(f(size: 10, weight: .bold))
    .foregroundStyle(.tertiary)
  }

  /// Selected row: 2 pt accent leading edge, semibold accent When cell and
  /// the accent tint background; "viewing" replaces the View link.
  private func row(_ record: CodingBenchRecord) -> some View {
    let isSelected = record == selected
    return HStack(spacing: 12) {
      // Row-selection tap lives on the data cells only, so a click on the
      // action cell (Delete) can never also select the row.
      HStack(spacing: 12) {
        Text(when(record.finishedAt))
          .font(f(size: 11, weight: isSelected ? .semibold : .regular, design: .monospaced))
          .monospacedDigit()
          .foregroundStyle(
            isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary)
          )
          .lineLimit(1)
          .frame(width: whenColWidth, alignment: .leading)
        Text(record.agent)
          .font(f(size: 11))
          .lineLimit(1)
          .frame(width: agentColWidth, alignment: .leading)
        // Model fixed + context flexible: the compact model name keeps its
        // full text (the AGENT column used to squeeze its distinguishing
        // tail) and the context truncates in the middle only when it cannot
        // fit alone. The full name and context stay in the tooltip.
        HStack(spacing: 0) {
          Text("\(Self.compactModelName(record.model)) · ")
            .font(f(size: 11))
            .lineLimit(1)
            .fixedSize()
            .layoutPriority(1)
          Text(record.contextLabel)
            .font(f(size: 11))
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .help("\(ModelCatalog.displayName(for: record.model)) · \(record.contextLabel)")
        numCell("\(record.passed)/\(record.total)")
        numCell(duration(record.medianTaskSeconds))
        numCell(duration(record.wallSeconds))
      }
      .contentShape(Rectangle())
      .onTapGesture { onSelect(record) }
      HStack(spacing: 6) {
        if isSelected {
          Text("viewing")
            .font(f(.caption))
            .foregroundStyle(.tertiary)
        } else {
          Button("View") { onSelect(record) }
            .buttonStyle(.link)
        }
        DeleteLink(when: when(record.finishedAt)) { onRequestDelete(record) }
      }
      .frame(width: actionColWidth, alignment: .leading)
    }
    .padding(.vertical, 3)
    .background(
      RoundedRectangle(cornerRadius: 4)
        .fill(isSelected ? Color.accentColor.opacity(0.08) : Color.clear)
    )
    .overlay(alignment: .leading) {
      if isSelected {
        RoundedRectangle(cornerRadius: 1)
          .fill(Color.accentColor)
          .frame(width: 2)
      }
    }
  }

  private func numCell(_ text: String) -> some View {
    Text(text)
      .font(f(size: 11, design: .monospaced))
      .monospacedDigit()
      .foregroundStyle(.secondary)
      .frame(width: numColWidth, alignment: .trailing)
  }

  /// Family + size + MoE, nothing else: the repo owner and the packaging
  /// suffixes the official releases and Prism's GGUF repos carry are noise in
  /// a 7-column row, and the quant tag loses to the context (effort · adapter
  /// · fresh) for the column's width — both live on in the row's tooltip.
  /// "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M" stays "Qwen4 35B A3B".
  static func compactModelName(_ id: String) -> String {
    var name = id.split(separator: "/").last.map(String.init) ?? id
    if let colon = name.firstIndex(of: ":") {
      name = String(name[..<colon])
    }
    for suffix in ["-gguf", "-GGUF", "-mlx", "-Splash"] where name.hasSuffix(suffix) {
      name = String(name.dropLast(suffix.count))
      break
    }
    return name.replacingOccurrences(of: "-", with: " ")
  }

  // Same "MMM d HH:mm" stamp as the results header's viewing badge; each
  // card file keeps its own copy (one concern per file).
  private static let whenFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "MMM d HH:mm"
    return formatter
  }()

  private func when(_ unix: Double?) -> String {
    guard let unix else { return "—" }
    return Self.whenFormatter.string(from: Date(timeIntervalSince1970: unix))
  }

  // Same duration idiom as CodingBenchView; each card file keeps its own
  // copy (one concern per file).
  private func duration(_ seconds: Double?) -> String {
    guard let seconds, seconds.isFinite, seconds >= 0 else { return "—" }
    let total = Int(seconds.rounded())
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 { return "\(h) h \(m) min" }
    if m > 0 { return "\(m) min \(s) s" }
    return "\(s) s"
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

  /// The `saved-runs` snap case: seven fake records (mixed agents, adapters and
  /// efforts) proving the viewport is five rows tall with rows 6–7 hidden below
  /// and the header fixed. Fake data only — never touches the history file.
  static var savedRunsSnap: some View {
    let base = Date(timeIntervalSince1970: 1_766_400_000).timeIntervalSince1970
    func record(_ i: Int, agent: String, lora: String? = nil, effort: String = "high")
      -> CodingBenchRecord
    {
      var r = CodingBenchRecord(
        dataset: "terminal-bench@2.0", agent: agent,
        model: "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M", total: 8, passed: 8 - i, failed: i,
        running: 0, pending: 0, tokensIn: 1000 * i, tokensOut: 100 * i, trials: [])
      r.finishedAt = base - Double(i) * 3600
      r.effort = effort
      r.lora = lora
      r.freshStart = true
      r.medianTaskSeconds = 300 + Double(i)
      r.wallSeconds = 3600 + Double(i) * 60
      return r
    }
    // Oldest first, as the engine stores it; the card reverses.
    let records = [
      record(6, agent: "pi"),
      record(5, agent: "pi", lora: "~/lora/qwen4-pi"),
      record(4, agent: "opencode-v2"),
      record(3, agent: "opencode-v2", lora: "~/lora/qwen4-opencode"),
      record(2, agent: "pi", effort: "medium"),
      record(1, agent: "opencode-v2", lora: "~/lora/qwen4-opencode", effort: "low"),
      record(0, agent: "pi", effort: "omitted"),
    ]
    return CodingBenchHistoryCard(
      records: records, selected: records.last, onSelect: { _ in }, onRequestDelete: { _ in })
  }
}

/// Per-row Delete link (mockup State 7): secondary ink at rest, danger on
/// hover, never hover-revealed. The hover flag lives here so each row tracks
/// its own pointer.
private struct DeleteLink: View {
  @State private var hovering = false

  let when: String
  let onDelete: () -> Void

  var body: some View {
    Button(action: onDelete) {
      Text("Delete")
        .foregroundStyle(hovering ? AnyShapeStyle(Color.red) : AnyShapeStyle(.secondary))
    }
    .buttonStyle(.plain)
    .onHover { hovering = $0 }
    .help("Delete saved run")
    .accessibilityLabel("Delete saved run \(when)")
  }
}
