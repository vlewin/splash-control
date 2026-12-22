import SplashControlKit
import SwiftUI

/// Save prompt card of the Coding sub-tab's finished view (mockup State 5):
/// previews the pending record's failed trials so the user decides before
/// anything is stored. Nothing persists until Save is pressed; starting a
/// new run discards the pending result.
struct CodingBenchSaveCard: View {
  @Environment(\.uiScale) private var uiScale

  /// The pending record: its failed trials feed the preview rows.
  let record: CodingBenchRecord
  let onSave: () -> Void
  let onDiscard: () -> Void

  private var f: ScaledFont { ScaledFont(s: uiScale) }

  private var elapsedColWidth: CGFloat { 84 * uiScale }

  var body: some View {
    card {
      VStack(alignment: .leading, spacing: 8) {
        Text("SAVE BENCH RESULTS?")
          .font(f(.caption2, .bold))
          .foregroundStyle(.secondary)
        previewHeader
        if failedTrials.isEmpty {
          noFailuresRow
        } else {
          ForEach(failedTrials) { trial in
            previewRow(trial)
          }
        }
        footnote(
          "Stored in \(historyPath); the entry then feeds later runs' Δ lines and the header chip."
        )
        footnote("Not stored until you choose Save; starting a new run discards this result.")
        HStack(spacing: 14) {
          Spacer()
          Button("Save to history", action: onSave)
            .buttonStyle(.borderedProminent)
            .tint(.blue)
          Button("Discard", action: onDiscard)
            .buttonStyle(.link)
        }
        .padding(.top, 4)
      }
    }
  }

  /// Failed trials, most recent first, capped at 3 preview rows.
  private var failedTrials: [CodingBenchTrial] {
    Array(
      record.trials
        .filter { $0.status == "failed" }
        .sorted { ($0.finishedAt ?? 0) > ($1.finishedAt ?? 0) }
        .prefix(3))
  }

  private var previewHeader: some View {
    HStack(spacing: 12) {
      Text("TOP FAILURES").frame(maxWidth: .infinity, alignment: .leading)
      Text("ELAPSED").frame(width: elapsedColWidth, alignment: .trailing)
      Text("WHY").frame(maxWidth: .infinity, alignment: .leading)
    }
    .font(f(size: 10, weight: .bold))
    .foregroundStyle(.tertiary)
  }

  private func previewRow(_ trial: CodingBenchTrial) -> some View {
    HStack(spacing: 12) {
      Text(trial.task)
        .font(f(size: 11, design: .monospaced))
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(maxWidth: .infinity, alignment: .leading)
      Text(duration(trial.elapsedSeconds))
        .font(f(size: 11, design: .monospaced))
        .monospacedDigit()
        .foregroundStyle(.primary)
        .frame(width: elapsedColWidth, alignment: .trailing)
      Text(trial.failure ?? "—")
        .font(f(size: 11, design: .monospaced))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.tail)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  /// A run with zero failed trials previews a single "No failures" row.
  private var noFailuresRow: some View {
    HStack(spacing: 12) {
      Text("No failures")
        .font(f(size: 11))
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
      Text("—")
        .font(f(size: 11, design: .monospaced))
        .foregroundStyle(.tertiary)
        .frame(width: elapsedColWidth, alignment: .trailing)
      Text("—")
        .font(f(size: 11, design: .monospaced))
        .foregroundStyle(.tertiary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private func footnote(_ text: String) -> some View {
    Text(text)
      .font(f(size: 10))
      .foregroundStyle(.tertiary)
      .fixedSize(horizontal: false, vertical: true)
  }

  /// The history file with the home directory folded to `~`.
  private var historyPath: String {
    let path = CodingBenchHistory.defaultURL.path
    let home = NSHomeDirectory()
    return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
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
}
