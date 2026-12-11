import SwiftUI

// The results grid: the per-row metric table, its Δ sub-lines against the
// matched baseline row, and the cell formatters. Split out of
// BenchResultsView.swift (DESIGN.md: a view file stops growing past ~600
// lines of new UI). `baselineRun` stays in BenchResultsView.swift and is read
// from here; `grid` is called from there too, so neither is private.

extension BenchSection {
  func grid(_ rows: [BenchResult], expansionKey: String) -> some View {
    // The stored run the Δ columns measure against, matched per row below.
    let baseline = baselineRun
    return VStack(spacing: 3) {
      HStack(spacing: 0) {
        cell("PROMPT", width: 96, align: .leading, dim: true)
        cell("EFFORT", width: 50, dim: true)
        cell("TOK/S", width: 58, dim: true)
        cell("PREFILL", width: 58, dim: true)
        cell("TTFT", width: 52, dim: true)
        cell("MEM", width: 48, dim: true)
        cell("IN/OUT TOK", width: 76, dim: true)
        cell("THINK", width: 48, dim: true)
        cell("END", width: 46, dim: true)
        cell("CACHE", width: 44, dim: true)
        cell("TIME", width: 46, dim: true)
        cell("", width: 40, dim: true)
      }
      .font(f(size: 9, weight: .bold))
      .foregroundStyle(.tertiary)

      ForEach(rows) { r in
        let isExpanded = expandedPromptByModel[expansionKey] == r.promptID
        let base = baseline.flatMap { BenchCompare.baselineMatch(for: r, in: $0) }
        HStack(spacing: 0) {
          cell(r.promptID, width: 96, align: .leading, dim: false)
          cell(r.effort, width: 50)
          metricCell(
            r.metrics.outputTps, keyPath: \.metrics.outputTps, fmt: "%.1f", width: 58,
            higherIsBetter: true, baseline: base)
          metricCell(
            r.metrics.promptTps, keyPath: \.metrics.promptTps, fmt: "%.0f", width: 58,
            higherIsBetter: true, baseline: base)
          metricCell(
            r.metrics.ttft, keyPath: \.metrics.ttft, fmt: "%.2f", width: 52,
            higherIsBetter: false, baseline: base)
          metricCell(
            r.metrics.memoryGiB, keyPath: \.metrics.memoryGiB, fmt: "%.1fG", width: 48,
            higherIsBetter: false, baseline: base)
          cell(tokens(r), width: 76)
          cell(think(r), width: 48)
          cell(end(r), width: 46)
          cell(r.metrics.cacheN.map(String.init) ?? "—", width: 44)
          cell(r.metrics.elapsed.map { String(format: "%.2fs", $0) } ?? "—", width: 46)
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
        .font(f(.caption2))
        if let msg = r.metrics.error ?? r.metrics.skipped {
          HStack(spacing: 0) {
            cell(msg, width: 624, align: .leading, dim: true)
          }.font(f(.caption2))
        }
      }
    }
  }

  /// A metric cell with its Δ vs the matched baseline row underneath: the
  /// value as today, plus a signed percent and absolute delta coloured by
  /// direction — decode/prefill up is better, TTFT/memory down is better.
  /// With a baseline chosen but nothing to compare (no matching row, or a
  /// metric either side lacks — skipped, errored, unmeasured), the Δ reads
  /// "—". Without a baseline the cell is exactly today's.
  private func metricCell(
    _ value: Double?, keyPath: KeyPath<BenchResult, Double?>, fmt: String, width: CGFloat,
    higherIsBetter: Bool, baseline: BenchResult?
  ) -> some View {
    let text = value.map { String(format: fmt, $0) } ?? "—"
    let delta = baseline.flatMap {
      BenchCompare.delta(shown: value, baseline: $0[keyPath: keyPath])
    }
    let tone = delta.map {
      BenchCompare.tone(of: $0, direction: higherIsBetter ? .higherIsBetter : .lowerIsBetter)
    }
    return Group {
      if baseline != nil {
        VStack(spacing: 0) {
          cell(text, width: width)
          deltaLine(delta, tone: tone, fmt: fmt, width: width)
        }
      } else {
        cell(text, width: width)
      }
    }
  }

  /// The Δ sub-line: the direction verdict first ("-23%"), the magnitude
  /// second ("+53.3"), in the metric's own format. No delta to show reads
  /// "—".
  private func deltaLine(
    _ delta: BenchCompare.Delta?, tone: BenchCompare.Tone?, fmt: String, width: CGFloat
  ) -> some View {
    let percent = delta?.percent.map { String(format: "%+.0f%%", $0) }
    let absolute = delta.map { d in
      (d.absolute >= 0 ? "+" : "-") + String(format: fmt, abs(d.absolute))
    }
    return HStack(spacing: 3) {
      if let percent {
        Text(percent)
          .foregroundStyle(toneColor(tone))
      }
      if let absolute {
        Text(absolute)
          .foregroundStyle(.tertiary)
      }
      if percent == nil, absolute == nil {
        Text("—")
          .foregroundStyle(.tertiary)
      }
    }
    .font(f(size: 8, design: .monospaced))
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

  private func tokens(_ r: BenchResult) -> String {
    guard let i = r.metrics.promptTokens, let o = r.metrics.completionTokens else { return "—" }
    return "\(i)/\(o)"
  }

  private func think(_ r: BenchResult) -> String {
    guard let out = r.metrics.completionTokens, let t = r.metrics.reasoningTokens else {
      return "—"
    }
    return "\(t) (\(max(0, out - t)))"
  }

  private func end(_ r: BenchResult) -> String {
    if r.metrics.contentChars == 0 { return "empty" }
    guard let reason = r.metrics.finishReason else { return "—" }
    return reason == "length" ? "truncated" : reason
  }

  private func cell(
    _ t: String, width: CGFloat, align: Alignment = .trailing,
    dim: Bool = false
  ) -> some View {
    Text(t)
      .font(f(size: 10, design: .monospaced))
      .foregroundStyle(dim ? Color.secondary : Color.primary)
      .frame(width: width, alignment: align)
      .lineLimit(1)
  }
}
