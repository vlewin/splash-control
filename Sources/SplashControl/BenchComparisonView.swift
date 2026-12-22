import SplashControlKit
import SwiftUI

// The BENCHMARK COMPARISON card — the side-by-side bars — the scenario ×
// config decode table multi-config runs add beneath it, and the per-model /
// per-config colour identity the bars, the table and the results blocks
// share. Split out of BenchView.swift (DESIGN.md: a view file stops growing
// past ~600 lines of new UI).

/// One bar of the comparison card: a completed model (single-config runs) or
/// a completed measurement point (multi-config runs), with the rows its bars
/// average over.
private struct BarItem {
  let model: String
  let label: String
  let color: Color
  let rows: [BenchResult]
}

extension BenchSection {
  /// Distinct, harmonious Apple HIG palette for multi-model comparison.
  /// Eliminates duplicated bar colors so each model has a consistent color identity.
  func modelColor(for model: String) -> Color {
    let idx = bench.plan.firstIndex(of: model) ?? 0
    let palette: [Color] = [
      Color(red: 0.04, green: 0.52, blue: 1.0),  // macOS System Blue (#0A84FF)
      Color(red: 0.69, green: 0.32, blue: 0.87),  // macOS System Purple (#AF52DE)
      Color(red: 1.00, green: 0.58, blue: 0.00),  // macOS System Orange (#FF9500)
      Color(red: 0.00, green: 0.78, blue: 0.75),  // macOS System Teal (#00C7BE)
      Color(red: 1.00, green: 0.18, blue: 0.33),  // macOS System Pink (#FF2D55)
      Color(red: 0.35, green: 0.34, blue: 0.84),  // macOS System Indigo (#5856D6)
    ]
    return palette[idx % palette.count]
  }

  /// The config axis's palette: the legend swatch and the column header of one
  /// config share its identity across the decode table. Same first hues as the
  /// model palette — one system palette, two axes.
  private func configColor(_ index: Int) -> Color {
    let palette: [Color] = [
      Color(red: 0.04, green: 0.52, blue: 1.0),  // macOS System Blue (#0A84FF)
      Color(red: 0.69, green: 0.32, blue: 0.87),  // macOS System Purple (#AF52DE)
      Color(red: 1.00, green: 0.58, blue: 0.00),  // macOS System Orange (#FF9500)
      Color(red: 0.00, green: 0.78, blue: 0.75),  // macOS System Teal (#00C7BE)
    ]
    return palette[index % palette.count]
  }

  /// One row per scenario per model, and the side-by-side bars.
  /// Not private: BenchView.swift's body renders it from another file's code.
  var comparison: some View {
    // Single-config runs chart completed models — the card's original shape.
    // Multi-config runs chart completed measurement points instead: a model's
    // rows averaged across configs would mix the very settings the run varies
    // on purpose, and chart the blend against full points as if comparable.
    let items = isMultiConfig ? pointItems : modelItems
    // The legend maps each bar colour back to a model: one entry per model
    // the charted items carry, in first-appearance order.
    var legendModels: [String] = []
    for item in items where !legendModels.contains(item.model) {
      legendModels.append(item.model)
    }

    return VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .firstTextBaseline) {
        Text("BENCHMARK COMPARISON")
          .font(f(.caption2, .bold))
          .foregroundStyle(.secondary)
        Spacer()
        HStack(spacing: 12) {
          ForEach(legendModels, id: \.self) { model in
            HStack(spacing: 4) {
              Circle()
                .fill(modelColor(for: model))
                .frame(width: 6, height: 6)
              Text(ModelCatalog.displayName(for: model))
                .font(f(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            }
          }
        }
      }
      .padding(.horizontal, 4)

      // A placeholder, not an empty card: hiding the whole comparison while
      // the first model is in flight makes the page jump the moment it
      // completes.
      if items.isEmpty {
        Text(
          isMultiConfig
            ? "No measurement point has finished its scenarios yet — bars appear as each point completes."
            : "No model has finished all \(bench.scenarioCount) scenarios yet — bars appear as each one completes."
        )
        .font(f(.caption))
        .foregroundStyle(.tertiary)
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
      } else {
        barChart(
          title: "Throughput (mean output tok/s — higher is better)",
          items: items, higherIsBetter: true
        ) { item in
          let ok = item.rows.filter {
            $0.metrics.error == nil && $0.metrics.skipped == nil
          }
          let tps = ok.compactMap { $0.metrics.outputTps }
          return tps.isEmpty ? nil : tps.reduce(0, +) / Double(tps.count)
        }
        barChart(
          title: "Prefill (mean TTFT in seconds — lower is better)",
          items: items, higherIsBetter: false, unit: "s"
        ) { item in
          let ok = item.rows.filter {
            $0.metrics.error == nil && $0.metrics.skipped == nil
          }
          let ttft = ok.compactMap { $0.metrics.ttft }
          return ttft.isEmpty ? nil : ttft.reduce(0, +) / Double(ttft.count)
        }
        barChart(
          title: "Memory (mean resident in GiB — lower is better)",
          items: items, higherIsBetter: false, unit: " GiB"
        ) { item in
          let ok = item.rows.filter {
            $0.metrics.error == nil && $0.metrics.skipped == nil
          }
          let mems = ok.compactMap { $0.metrics.memoryGiB }
          return mems.isEmpty ? nil : mems.reduce(0, +) / Double(mems.count)
        }
        barChart(
          title: "Load time (seconds — lower is better)",
          items: items, higherIsBetter: false, unit: "s"
        ) { item in
          item.rows.first { $0.loadSeconds != nil }?.loadSeconds
        }
      }
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.surfaceCard, in: RoundedRectangle(cornerRadius: 12))
    .overlay(
      RoundedRectangle(cornerRadius: 12)
        .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
    )
  }

  /// Single-config runs: one item per completed model — the card's original shape.
  private var modelItems: [BarItem] {
    bench.plan.filter { runStatus(for: $0) == .completed }.map { model in
      BarItem(
        model: model,
        label: ModelCatalog.displayName(for: model),
        color: modelColor(for: model),
        rows: bench.results.filter { $0.model == model }
      )
    }
  }

  /// Multi-config runs: one item per completed measurement point, labelled
  /// "model · config". A point is complete when its own scenario set is
  /// covered and it is not the point in flight — a partial point is not
  /// charted, the same honesty rule the per-model card applies.
  private var pointItems: [BarItem] {
    let inFlight = bench.pointProgress.map { $0.index - 1 }
    // One model: the bars differ only by config, so they take the decode
    // table's config colours and drop the repeated model name.
    let tables = BenchCompare.decodeTables(bench.results, plan: bench.plan)
    let singleModel = Set(bench.results.map(\.model)).count == 1
    return BenchCompare.pointBlocks(bench.results).compactMap { block in
      // Every point issues the run's prompt set — context is a run-wide
      // picker, not a per-point knob.
      let expected = BenchCompare.pointScenarioIDs(
        runScenarioIDs: bench.runScenarioIDs, longContextK: bench.longContextK)
      guard
        BenchCompare.pointBlockComplete(
          block, expected: expected, inFlightOrder: inFlight, runDone: bench.phase == .done)
      else { return nil }
      let configLabel = block.config?.configLabel ?? "—"
      let column =
        tables.first { $0.model == block.model }?.columns
        .firstIndex { $0.configLabel == configLabel } ?? 0
      return BarItem(
        model: block.model,
        label: singleModel
          ? configLabel : "\(ModelCatalog.displayName(for: block.model)) · \(configLabel)",
        color: singleModel ? configColor(column) : modelColor(for: block.model),
        rows: block.rows
      )
    }
  }

  private func barChart(
    title: String, items: [BarItem],
    higherIsBetter: Bool = true,
    unit: String = "",
    value: (BarItem) -> Double?
  ) -> some View {
    let values = items.map(value)
    let present = values.compactMap { $0 }
    let bestValue = higherIsBetter ? present.max() : present.min()
    let maxMagnitude = present.max() ?? 1.0

    return VStack(alignment: .leading, spacing: 6) {
      Text(title)
        .font(f(.caption2, .semibold))
        .foregroundStyle(.secondary)
      if present.isEmpty || maxMagnitude == 0 {
        Text("no data")
          .font(f(.caption2))
          .foregroundStyle(.tertiary)
      } else {
        ForEach(items.indices, id: \.self) { i in
          let item = items[i]
          let v = values[i]
          let isBest = (v != nil && bestValue != nil && abs(v! - bestValue!) < 0.001)
          let frac = (v != nil && maxMagnitude > 0) ? (v! / maxMagnitude) : 0
          let color = item.color

          HStack(spacing: 8) {
            HStack(spacing: 5) {
              Circle()
                .fill(color)
                .frame(width: 6, height: 6)
              Text(item.label)
                .font(f(size: 13))
                .lineLimit(1)
                // Multi-config labels ("model · config") overflow the column;
                // middle truncation keeps the config — the bar's differentiator —
                // readable. Single-config labels keep today's tail truncation.
                .truncationMode(isMultiConfig ? .middle : .tail)
            }
            .frame(width: 260 * uiScale, alignment: .leading)

            GeometryReader { geo in
              RoundedRectangle(cornerRadius: 3)
                .fill(color.opacity(isBest ? 1.0 : 0.72))
                .frame(width: max(3, geo.size.width * frac))
            }
            .frame(height: 12)

            HStack(spacing: 4) {
              Text(v.map { String(format: "%.1f", $0) + unit } ?? "—")
                .font(f(size: 13).monospacedDigit())
                .fontWeight(isBest ? .bold : .regular)
                .foregroundStyle(isBest ? Color.green : Color.primary)
                .lineLimit(1)
              if isBest && present.count > 1 {
                Text("BEST")
                  .font(f(size: 10, weight: .bold))
                  .foregroundStyle(.green)
                  .lineLimit(1)
                  .padding(.horizontal, 3.5)
                  .padding(.vertical, 1)
                  .background(Color.green.opacity(0.14), in: RoundedRectangle(cornerRadius: 3))
              }
            }
            .fixedSize(horizontal: true, vertical: false)
            .frame(width: 108 * uiScale, alignment: .trailing)
          }
        }
      }
    }
  }

  // MARK: - Scenario × config decode table (multi-config runs)

  /// The scenario × config decode table card — the mockup's use case B chart
  /// card (docs/mockups/benchmark-two-axis.html). Rows are the run's scenarios,
  /// columns its configs, one block per model. The bars above aggregate each
  /// point to one mean; this card shows every scenario cell, so a config that
  /// wins one scenario and loses another reads at a glance.
  /// Not private: BenchView.swift's body renders it from another file's code.
  var decodeTableCard: some View {
    let tables = BenchCompare.decodeTables(bench.results, plan: bench.plan)
    return VStack(alignment: .leading, spacing: 12) {
      Text("DECODE TOK/S — SCENARIO × CONFIG")
        .font(f(.caption2, .bold))
        .foregroundStyle(.secondary)
        .lineLimit(1)

      // One legend for the card: every model is measured under the same config
      // set, so a column means the same thing in every table below.
      if let columns = tables.first?.columns {
        HStack(spacing: 12) {
          ForEach(Array(columns.enumerated()), id: \.offset) { i, config in
            HStack(spacing: 4) {
              Circle()
                .fill(configColor(i))
                .frame(width: 6, height: 6)
              Text(config.configLabel)
                .font(f(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
              if i == 0 {
                Text("(baseline)")
                  .font(f(size: 12))
                  .foregroundStyle(.tertiary)
                  .lineLimit(1)
              }
            }
          }
        }
      }

      ForEach(tables) { table in
        modelDecodeTable(table)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(16)
    .background(.surfaceCard, in: RoundedRectangle(cornerRadius: 12))
    .overlay(
      RoundedRectangle(cornerRadius: 12)
        .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
    )
  }

  /// One model's table: scenarios down, its configs across. A cell is the
  /// point's decode tok/s; the row's best carries the emphasis, and a missing
  /// cell reads "—" — a scenario the config skipped, errored on, or has not
  /// measured yet has no number.
  private func modelDecodeTable(_ table: BenchCompare.DecodeTable) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(ModelCatalog.displayName(for: table.model))
        .font(f(size: 13, weight: .semibold))
        .lineLimit(1)
        .padding(.top, 4)

      HStack(spacing: 0) {
        Text("SCENARIO")
          .font(f(size: 10, weight: .bold))
          .foregroundStyle(.tertiary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .lineLimit(1)
        ForEach(Array(table.columns.enumerated()), id: \.offset) { i, config in
          Text(config.configLabel.uppercased())
            .font(f(size: 10, weight: .bold))
            .foregroundStyle(configColor(i))
            .frame(width: 110, alignment: .trailing)
            .lineLimit(1)
          // The Δ column trails every config but the baseline: the baseline
          // column is the reference, it carries no delta of its own.
          if i > 0 {
            Text("Δ")
              .font(f(size: 10, weight: .bold))
              .foregroundStyle(.tertiary)
              .frame(width: 64, alignment: .trailing)
              .lineLimit(1)
          }
        }
      }

      ForEach(table.rows) { row in
        HStack(spacing: 0) {
          Text(row.scenarioID)
            .font(f(size: 13))
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .lineLimit(1)
          ForEach(Array(row.cells.enumerated()), id: \.offset) { i, cell in
            Group {
              if let cell {
                Text(String(format: "%.1f", cell.tps))
                  .font(f(size: 13).monospacedDigit())
                  .fontWeight(cell.best ? .bold : .regular)
                  .foregroundStyle(cell.best ? Color.green : Color.primary)
              } else {
                Text("—")
                  .font(f(size: 13).monospacedDigit())
                  .foregroundStyle(.tertiary)
              }
            }
            .frame(width: 110, alignment: .trailing)
            .lineLimit(1)
            if i > 0 {
              decodeDeltaCell(row.deltas[i])
            }
          }
        }
      }
    }
  }

  /// One decode Δ cell: the signed percent of the baseline config's decode —
  /// higher is better, so up is green and down red — or the absolute move
  /// when the baseline is zero and has no percent. "—" when either config
  /// lacks the scenario's number.
  private func decodeDeltaCell(_ delta: BenchCompare.Delta?) -> some View {
    let tone = delta.map { BenchCompare.tone(of: $0, metric: .decode) }
    let text: String
    let ink: AnyShapeStyle
    if let delta {
      if let percent = delta.percent {
        text = String(format: "%+.0f%%", percent)
      } else {
        text = (delta.absolute >= 0 ? "+" : "-") + String(format: "%.1f", abs(delta.absolute))
      }
      ink = AnyShapeStyle(deltaToneColor(tone))
    } else {
      text = "—"
      ink = AnyShapeStyle(.tertiary)
    }
    return Text(text)
      .font(f(size: 13).monospacedDigit())
      .foregroundStyle(ink)
      .frame(width: 64, alignment: .trailing)
      .lineLimit(1)
  }

  private func deltaToneColor(_ tone: BenchCompare.Tone?) -> Color {
    switch tone {
    case .better: return .green
    case .worse: return .red
    default: return .secondary
    }
  }
}
