import SwiftUI

/// Cross-model performance history and benchmark suite.
///
/// Organized with view nested tabs (`[ Model History | Benchmark ]`) conforming to
/// DESIGN.md guidelines:
/// - Nested segmented control directly beneath the window toolbar.
/// - Clear domain separation between passive accumulated telemetry across serving sessions
///   and active synthetic multi-model benchmarking.
struct StatsView: View {
  @Environment(\.uiScale) private var uiScale
  private var f: ScaledFont { ScaledFont(s: uiScale) }
  @ObservedObject var stats: ModelStats
  @ObservedObject var bench: BenchmarkEngine
  @ObservedObject var config: ConfigStore
  @ObservedObject var coding: CodingBenchEngine
  var onReset: () -> Void = {}
  /// Passed through to CodingBenchView: wipes the SSD prefix cache and
  /// restarts the server before a coding run. Injected from DashboardView.
  var prepareFreshServer: ((String?) async -> Bool)? = nil

  enum SubTab: String, CaseIterable, Identifiable {
    case history = "Model History"
    case benchmark = "Benchmark"
    case coding = "Coding"
    var id: String { rawValue }
  }
  // Persisted per DESIGN.md §2.1; also lets Scripts/screenshot.sh select it.
  @AppStorage("stats_subtab") private var subTab: SubTab = .history

  private let columns: [(id: String, title: String)] = [
    ("min", "MIN"), ("p50", "P50"), ("avg", "AVG"),
    ("p95", "P95"), ("max", "MAX"),
  ]
  private var metricColWidth: CGFloat { 110 * uiScale }
  private var colWidth: CGFloat { 65 * uiScale }
  private var avgColWidth: CGFloat { 70 * uiScale }
  private var unitColWidth: CGFloat { 48 * uiScale }
  private var countColWidth: CGFloat { 58 * uiScale }

  var body: some View {
    ScrollView {
      VStack(spacing: 0) {
        // Nested Sub-Navigation (DESIGN.md § 2.1): 8 pt above and below as
        // seen on screen — the space above comes from the toolbar's own 8 pt,
        // so the bar sets only the bottom and the stack adds no top padding.
        FixedSegmented(
          width: 480, titles: SubTab.allCases.map(\.rawValue), values: SubTab.allCases,
          selection: $subTab
        )
        .fixedSize()
        .padding(.bottom, 8)

        VStack(spacing: 16) {
          switch subTab {
          case .history:
            historyContent
          case .benchmark:
            BenchSection(bench: bench)
          case .coding:
            CodingBenchView(config: config, engine: coding, prepareFreshServer: prepareFreshServer)
          }
        }
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 16)
      .reportContentHeight("stats-\(subTab.rawValue)-rows\(stats.rows.count)")
    }
    .frame(minWidth: 760)
    .scrollIndicators(.automatic)
  }

  // MARK: - Model History Tab

  private var historyContent: some View {
    VStack(spacing: 16) {
      header
      if stats.rows.isEmpty {
        emptyState
      } else {
        // Two-up only when the window fits two ~720 pt cards; below that the
        // adaptive grid falls back to a single column.
        LazyVGrid(
          columns: [GridItem(.adaptive(minimum: 720 * uiScale), spacing: 16)],
          alignment: .leading, spacing: 16
        ) {
          ForEach(groupedRows, id: \.model) { group in
            modelCard(group)
          }
        }
      }
    }
  }

  /// Config buckets in first-seen order, so one model's buckets stay under
  /// one card instead of repeating the model name per bucket.
  private var groupedRows: [(model: String, rows: [ModelStats.Row])] {
    var order: [String] = []
    var buckets: [String: [ModelStats.Row]] = [:]
    for row in stats.rows {
      if buckets[row.key.model] == nil { order.append(row.key.model) }
      buckets[row.key.model, default: []].append(row)
    }
    return order.map { ($0, buckets[$0] ?? []) }
  }

  private var header: some View {
    HStack(alignment: .center) {
      VStack(alignment: .leading, spacing: 2) {
        Text("Model Performance History")
          .font(f(.title3, .semibold))
        Text("Aggregated telemetry across serving sessions and restarts")
          .font(f(.caption))
          .foregroundStyle(.secondary)
      }
      Spacer()
      Button {
        stats.resetAll()
        onReset()
      } label: {
        Label("Reset All", systemImage: "arrow.counterclockwise")
          .font(f(size: 11))
      }
      .zoomButton()
      .disabled(stats.rows.isEmpty)
    }
  }

  private func modelCard(_ group: (model: String, rows: [ModelStats.Row])) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .center, spacing: 10) {
        Image(systemName: "cpu")
          .font(f(.subheadline))
          .foregroundStyle(.secondary)
        Text(group.model)
          .font(f(size: 13, weight: .semibold, design: .monospaced))
          .lineLimit(1)
          .truncationMode(.middle)

        Spacer()
      }

      VStack(alignment: .leading, spacing: 14) {
        ForEach(group.rows) { row in
          bucketSection(row)
        }
      }

      HStack(spacing: 4) {
        Image(systemName: "info.circle")
          .font(f(.caption2))
        Text(
          "min/avg/max cover all recorded history · p50/p95 cover the most recent \(ModelStats.Reservoir().limit) samples"
        )
        .font(f(size: 10))
      }
      .foregroundStyle(.tertiary)
    }
    .padding(16)
    .background(.surfaceCard, in: RoundedRectangle(cornerRadius: 12))
    .overlay(
      RoundedRectangle(cornerRadius: 12)
        .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
    )
  }

  /// One config bucket: its condition chips, its reset, and the metric table.
  private func bucketSection(_ row: ModelStats.Row) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .center, spacing: 10) {
        conditionChips(row.key)

        Spacer()

        Button {
          stats.reset(row.id)
          onReset()
        } label: {
          Label("Reset", systemImage: "trash")
        }
        .buttonStyle(.borderless)
        .font(f(.caption))
        .foregroundStyle(.secondary)
        .help("Reset telemetry for this model configuration")
      }

      VStack(spacing: 0) {
        tableHeaderView
        Divider().opacity(0.3).padding(.vertical, 6)
        metricRow(
          name: "Decode", icon: "bolt.fill", iconColor: .green,
          unit: "tok/s", agg: row.decode, reservoir: row.decodeReservoir)
        Divider().opacity(0.15).padding(.vertical, 4)
        metricRow(
          name: "Prefill", icon: "arrow.right.to.line.compact", iconColor: .purple,
          unit: "tok/s", agg: row.prefill, reservoir: row.prefillReservoir)
        Divider().opacity(0.15).padding(.vertical, 4)
        metricRow(
          name: "Memory", icon: "memorychip", iconColor: .orange,
          unit: "GiB", agg: row.memory, reservoir: row.memoryReservoir)
      }
      .padding(12)
      .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
      .overlay(
        RoundedRectangle(cornerRadius: 8)
          .stroke(Color.primary.opacity(0.05), lineWidth: 0.5)
      )
    }
  }

  @ViewBuilder
  private func conditionChips(_ key: ModelStats.Key) -> some View {
    HStack(spacing: 6) {
      if !key.kvFormat.isEmpty {
        chip("KV \(key.kvFormat)")
      }
      if !key.maxContext.isEmpty {
        chip("CTX \(key.maxContext)")
      }
      if !key.maxMemory.isEmpty {
        chip("MEM \(key.maxMemory)")
      }
      if !key.maxCacheDisk.isEmpty {
        chip("DISK \(key.maxCacheDisk)")
      }
    }
  }

  private func chip(_ text: String) -> some View {
    Text(text)
      .font(f(size: 10, weight: .medium, design: .monospaced))
      .foregroundStyle(.secondary)
      .padding(.horizontal, 6 * uiScale)
      .padding(.vertical, 2 * uiScale)
      .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
  }

  private var tableHeaderView: some View {
    HStack(spacing: 12) {
      Text("METRIC")
        .frame(width: metricColWidth, alignment: .leading)
      ForEach(columns, id: \.id) { col in
        Text(col.title)
          .frame(width: col.id == "avg" ? avgColWidth : colWidth, alignment: .trailing)
      }
      Text("UNIT")
        .frame(width: unitColWidth, alignment: .leading)
      Text("SAMPLES")
        .frame(width: countColWidth, alignment: .trailing)
    }
    .font(f(size: 10, weight: .bold))
    .foregroundStyle(.tertiary)
  }

  private func metricRow(
    name: String, icon: String, iconColor: Color,
    unit: String, agg: ModelStats.Aggregate,
    reservoir: ModelStats.Reservoir?
  ) -> some View {
    let values: [(String, Double?)] = [
      (fmt(agg.min), agg.min),
      (fmt(reservoir?.percentile(0.50)), reservoir?.percentile(0.50)),
      (fmt(agg.avg), agg.avg),
      (fmt(reservoir?.percentile(0.95)), reservoir?.percentile(0.95)),
      (fmt(agg.max), agg.max),
    ]
    return HStack(spacing: 12) {
      HStack(spacing: 6) {
        Image(systemName: icon)
          .font(f(size: 11))
          .foregroundStyle(iconColor)
          .frame(width: 14)
        Text(name)
          .font(f(size: 12, weight: .medium))
      }
      .frame(width: metricColWidth, alignment: .leading)

      ForEach(Array(values.enumerated()), id: \.offset) { i, pair in
        let (formatted, _) = pair
        let isAvg = (i == 2)
        Text(formatted)
          .font(f(size: 12, weight: isAvg ? .bold : .regular, design: .monospaced))
          .monospacedDigit()
          .foregroundStyle(
            formatted == "—"
              ? AnyShapeStyle(.tertiary)
              : (isAvg ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
          )
          .frame(width: isAvg ? avgColWidth : colWidth, alignment: .trailing)
      }

      Text(unit)
        .font(f(size: 10))
        .foregroundStyle(.tertiary)
        .frame(width: unitColWidth, alignment: .leading)

      Text(agg.count > 0 ? String(agg.count) : "—")
        .font(f(size: 11, design: .monospaced))
        .monospacedDigit()
        .foregroundStyle(.tertiary)
        .frame(width: countColWidth, alignment: .trailing)
    }
  }

  private func fmt(_ v: Double?) -> String {
    guard let v, v.isFinite else { return "—" }
    if v >= 1000 { return String(format: "%.0f", v) }
    if v >= 100 { return String(format: "%.0f", v) }
    return String(format: "%.1f", v)
  }

  private var emptyState: some View {
    VStack(spacing: 12) {
      Image(systemName: "chart.bar.xaxis")
        .font(f(size: 36))
        .foregroundStyle(.tertiary)
      Text("No Model Telemetry Recorded")
        .font(f(.subheadline, .semibold))
        .foregroundStyle(.secondary)
      Text("Telemetry accumulates automatically once requests are decoded or prefilled.")
        .font(f(.caption))
        .foregroundStyle(.tertiary)
        .multilineTextAlignment(.center)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 48)
    .background(.surfaceCard, in: RoundedRectangle(cornerRadius: 12))
    .overlay(
      RoundedRectangle(cornerRadius: 12)
        .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
    )
  }
}
