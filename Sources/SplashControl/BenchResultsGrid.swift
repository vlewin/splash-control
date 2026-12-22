import SplashControlKit
import SwiftUI

// The results grid: the per-row metric table, the Δ columns beside the four
// metrics that carry one, and the cell formatters. Split out of
// BenchResultsView.swift (DESIGN.md: a view file stops growing past ~600
// lines of new UI). `baselineRun` stays in BenchResultsView.swift and is read
// from here; `grid` is called from there too, so neither is private.

extension BenchSection {
  func grid(_ rows: [BenchResult], expansionKey: String) -> some View {
    // The stored run the Δ columns measure against, matched per row below.
    let stored = baselineRun
    // The Δ columns appear when a baseline exists to compare against: the
    // stored run when one is chosen, else a model measured under several
    // points. The baseline point's own rows have no in-run baseline — they
    // are the reference — so their block keeps today's columns.
    let showDelta =
      stored != nil
      || rows.contains { BenchCompare.inRunBaseline(for: $0, in: bench.results) != nil }
    // Pinned so the table never jitters between rows (DESIGN.md § 2.3).
    let deltaWidth: CGFloat = 44
    return VStack(spacing: 3) {
      // The readable table (docs/mockups/benchmark-two-axis.html): the
      // scenario column takes the slack, the metric columns are pinned wide
      // enough for their 13 pt figures and right-aligned. EFFORT, IN/OUT TOK,
      // THINK, END and CACHE moved into the expanded detail line
      // (scenarioDetailRow) — a dozen fixed columns truncated the rows.
      HStack(spacing: 0) {
        Text("SCENARIO")
          .frame(maxWidth: .infinity, alignment: .leading)
          .lineLimit(1)
        headerCell("DECODE (tok/s)", width: 90)
        if showDelta { deltaHeader(width: deltaWidth) }
        headerCell("TTFT (s)", width: 56)
        if showDelta { deltaHeader(width: deltaWidth) }
        headerCell("PREFILL (tok/s)", width: 100)
        if showDelta { deltaHeader(width: deltaWidth) }
        headerCell("PEAK MEM", width: 60)
        if showDelta { deltaHeader(width: deltaWidth) }
        headerCell("TIME", width: 52)
        Text("")
          .frame(width: 40, alignment: .center)
      }
      .font(f(size: 10, weight: .bold))
      .foregroundStyle(.tertiary)

      ForEach(rows) { r in
        let isExpanded = expandedPromptByModel[expansionKey] == r.promptID
        // The stored run replaces the in-run baseline — see comparisonBaseline.
        let base = BenchCompare.comparisonBaseline(for: r, in: bench.results, stored: stored)
        HStack(spacing: 0) {
          Text(r.promptID)
            .font(f(size: 13))
            .foregroundStyle(Color.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .lineLimit(1)
          numCell(r.metrics.outputTps.map { String(format: "%.1f", $0) } ?? "—", width: 90)
          if showDelta {
            deltaCell(r, base: base, metric: .decode, fmt: "%.1f", width: deltaWidth)
          }
          numCell(r.metrics.ttft.map { String(format: "%.2f", $0) } ?? "—", width: 56)
          if showDelta {
            deltaCell(r, base: base, metric: .ttft, fmt: "%.2f", width: deltaWidth)
          }
          numCell(r.metrics.promptTps.map { String(format: "%.0f", $0) } ?? "—", width: 100)
          if showDelta {
            deltaCell(r, base: base, metric: .prefill, fmt: "%.0f", width: deltaWidth)
          }
          numCell(r.metrics.memoryGiB.map { String(format: "%.1fG", $0) } ?? "—", width: 60)
          if showDelta {
            deltaCell(r, base: base, metric: .memory, fmt: "%.1f", width: deltaWidth)
          }
          numCell(r.metrics.elapsed.map { String(format: "%.2fs", $0) } ?? "—", width: 52)
          Button {
            withAnimation(.easeInOut(duration: 0.18)) {
              if isExpanded {
                expandedPromptByModel[expansionKey] = nil
              } else {
                expandedPromptByModel[expansionKey] = r.promptID
              }
            }
          } label: {
            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
              .font(f(size: 9, weight: .bold))
              .foregroundStyle(isExpanded ? Color.accentColor : Color.secondary)
              .frame(width: 24, height: 18)
              .background(
                isExpanded ? Color.accentColor.opacity(0.12) : Color.clear,
                in: RoundedRectangle(cornerRadius: 4))
          }
          .buttonStyle(.plain)
          .frame(width: 40, alignment: .center)
          .help(
            isExpanded
              ? "Hide prompt & response preview" : "Inspect prompt & response for \(r.promptID)")
        }
        if let msg = r.metrics.error ?? r.metrics.skipped {
          Text(msg)
            .font(f(.caption2))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }
  }

  /// The compact labelled line the table's removed columns moved into:
  /// effort, token counts, think/end/cache — rendered inside the expanded
  /// detail, above the scenario preview (BenchResultsView.swift).
  func scenarioDetailRow(_ r: BenchResult) -> some View {
    var parts = ["effort \(r.effort)"]
    if let i = r.metrics.promptTokens { parts.append("in \(i)") }
    if let o = r.metrics.completionTokens { parts.append("out \(o)") }
    if let t = r.metrics.reasoningTokens { parts.append("think \(t)") }
    parts.append("end \(end(r))")
    if let c = r.metrics.cacheN { parts.append("cache \(c)") }
    return Text(parts.joined(separator: " · "))
      .font(f(.caption2))
      .foregroundStyle(.tertiary)
      .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// One header cell. The row's 10 pt bold tertiary font and the trailing
  /// alignment carry it; the flexible SCENARIO header is built inline above.
  private func headerCell(_ t: String, width: CGFloat) -> some View {
    Text(t)
      .frame(width: width, alignment: .trailing)
      .lineLimit(1)
  }

  /// One metric cell: 13 pt with monospaced digits (DESIGN.md § 1.5 —
  /// monospaced digits, never the monospaced design), pinned and trailing.
  private func numCell(_ t: String, width: CGFloat) -> some View {
    Text(t)
      .font(f(size: 13).monospacedDigit())
      .foregroundStyle(Color.primary)
      .frame(width: width, alignment: .trailing)
      .lineLimit(1)
  }

  /// The Δ column's header. The symbol is a label, not a number, so it keeps
  /// SF Pro (DESIGN.md § 1.5); the header row's font and ink carry it.
  private func deltaHeader(width: CGFloat) -> some View {
    Text("Δ")
      .frame(width: width, alignment: .trailing)
      .lineLimit(1)
  }

  /// One Δ column cell: the signed percent of the baseline for decode,
  /// prefill and TTFT; the absolute move for memory, which carries no verdict
  /// and stays tertiary ink. "—" when there is no baseline row or either side
  /// has no number — skipped, errored or unmeasured.
  private func deltaCell(
    _ r: BenchResult, base: BenchResult?, metric: BenchCompare.DeltaMetric, fmt: String,
    width: CGFloat
  ) -> some View {
    let delta = base.flatMap {
      BenchCompare.delta(
        shown: r[keyPath: metric.keyPath], baseline: $0[keyPath: metric.keyPath])
    }
    let tone = delta.map { BenchCompare.tone(of: $0, metric: metric) }
    let text: String?
    let ink: AnyShapeStyle
    if let delta {
      // Memory reads its absolute move (+0.2); the tok/s and second metrics
      // read the share of the baseline. A zero baseline has no percent to
      // report — the absolute step in for it.
      let absolute =
        (delta.absolute >= 0 ? "+" : "-") + String(format: fmt, abs(delta.absolute))
      if metric == .memory {
        text = absolute
        ink = AnyShapeStyle(.tertiary)
      } else if let percent = delta.percent {
        text = String(format: "%+.0f%%", percent)
        ink = AnyShapeStyle(toneColor(tone))
      } else {
        text = absolute
        ink = AnyShapeStyle(toneColor(tone))
      }
    } else {
      text = nil
      ink = AnyShapeStyle(.tertiary)
    }
    return Text(text ?? "—")
      .font(f(size: 13).monospacedDigit())
      .foregroundStyle(ink)
      .frame(width: width, alignment: .trailing)
      .lineLimit(1)
  }

  private func toneColor(_ tone: BenchCompare.Tone?) -> Color {
    switch tone {
    case .better: return .green
    case .worse: return .red
    default: return .secondary
    }
  }

  private func end(_ r: BenchResult) -> String {
    if r.metrics.contentChars == 0 { return "empty" }
    guard let reason = r.metrics.finishReason else { return "—" }
    return reason == "length" ? "truncated" : reason
  }
}
