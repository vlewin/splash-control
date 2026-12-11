import SwiftUI

// Two-axis benchmark setup: the CONFIGS chip row — the Context + ANE pickers
// are the draft config, "+ add config" snapshots it into a chip list — and
// the cost line that prices the selection before it runs. Split out of
// BenchView.swift (DESIGN.md: a view file stops growing past ~600 lines).

/// Minutes one measurement point is expected to take, for the cost line.
/// Documented constant, not derived: the five scenarios are fixed and the
/// long-context one dominates; the design reference prices two points at
/// 30–40 min (docs/mockups/benchmark-two-axis.html). Flat across context
/// sizes — an order-of-magnitude price, not a schedule.
private let minutesPerPoint = 15

extension BenchSection {
  /// The CONFIGS axis: one chip per added config, plus the "+ add config"
  /// chip that appends the pickers' current state (the draft). Wraps like
  /// the MODELS grid so a long list cannot clip the card.
  var configsRow: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Text("CONFIGS")
          .font(f(size: 10, weight: .bold))
          .foregroundStyle(.secondary)
        Text(
          addedConfigs.isEmpty
            ? "Run uses the pickers above"
            : addedConfigs.count == 1
              ? "Run uses this config"
              : "two or more configs run as one benchmark"
        )
        .font(f(size: 10, design: .monospaced))
        .foregroundStyle(.tertiary)
        .lineLimit(1)
      }

      LazyVGrid(
        columns: [GridItem(.adaptive(minimum: 150 * uiScale), spacing: 8)],
        alignment: .leading, spacing: 6
      ) {
        ForEach(addedConfigs.indices, id: \.self) { i in
          configChip(at: i)
        }
        addConfigChip
      }
    }
  }

  /// One added config: run-order number, the config's short label (the same
  /// `id` the archive stamps rows with), and a remove control.
  private func configChip(at i: Int) -> some View {
    HStack(spacing: 5) {
      Text("\(i + 1)")
        .font(f(size: 9, weight: .bold, design: .monospaced))
        .foregroundStyle(.tertiary)
      Text(addedConfigs[i].id)
        .font(f(size: 11, design: .monospaced))
        .lineLimit(1)
      Button {
        addedConfigs.remove(at: i)
      } label: {
        Image(systemName: "xmark")
          .font(f(size: 9, weight: .bold))
          .foregroundStyle(.tertiary)
      }
      .buttonStyle(.plain)
      .help("Remove this config from the run")
    }
    .padding(.horizontal, 6)
    .padding(.vertical, 2)
    .frame(maxWidth: .infinity, alignment: .leading)
    // DESIGN.md § 2.4: condition chips take the border-subtle fill.
    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
  }

  /// Appends the draft config — the Context + ANE pickers' current values.
  /// A duplicate would measure the same cell twice, so it is refused.
  private var addConfigChip: some View {
    Button {
      let draft = BenchConfig(longContextK: bench.longContextK, aneEnabled: bench.aneEnabled)
      guard !addedConfigs.contains(draft) else { return }
      addedConfigs.append(draft)
    } label: {
      HStack(spacing: 4) {
        Image(systemName: "plus")
          .font(f(size: 9, weight: .bold))
        Text("add config")
          .font(f(size: 11))
          .lineLimit(1)
      }
      .foregroundStyle(.secondary)
      .padding(.horizontal, 6)
      .padding(.vertical, 2)
      .background(
        RoundedRectangle(cornerRadius: 4)
          .strokeBorder(
            Color.secondary.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
      )
    }
    .buttonStyle(.plain)
    .frame(maxWidth: .infinity, alignment: .leading)
    .help(
      "Adds the current Context + ANE pickers as a config chip. Two or more chips "
        + "run as one benchmark (models × configs); with one, Run uses that chip; "
        + "with none, Run uses the pickers as-is."
    )
  }

  /// The price of the selection before it runs: models × configs points at
  /// `minutesPerPoint` each.
  var costLine: some View {
    let models = bench.selectedModels.count
    let configs = max(addedConfigs.count, 1)
    let points = models * configs
    return Text(
      "\(models) model\(models == 1 ? "" : "s") × \(configs) config\(configs == 1 ? "" : "s") "
        + "= \(points) point\(points == 1 ? "" : "s") · ≈ \(points * minutesPerPoint) min"
    )
    .font(f(.caption))
    .foregroundStyle(.secondary)
    .lineLimit(1)
  }

  /// "model · config  n/m" for the point in flight, read from
  /// `pointProgress` — the same value the per-model chips' done count uses.
  /// Falls back to the bare model name when no run is in flight.
  func pointProgressText(model: String, detail: String) -> String {
    guard let pp = bench.pointProgress else {
      return "\(ModelCatalog.displayName(for: model)) · \(detail)"
    }
    let name = ModelCatalog.displayName(for: pp.point.model)
    return "\(name) · \(pp.point.config.id)  \(pp.index)/\(pp.total) · \(detail)"
  }
}
