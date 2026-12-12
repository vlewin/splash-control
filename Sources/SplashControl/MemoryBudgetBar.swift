import SplashControlKit
import SwiftUI

/// The single control for `--max-memory` (DESIGN.md § 2.13): one bar scaled to
/// this Mac's physical RAM, segmented model floor · KV room · free · GPU cap,
/// with one handle that writes the budget back into the config.
struct MemoryBudgetBar: View {
  @Environment(\.uiScale) private var uiScale
  private var f: ScaledFont { ScaledFont(s: uiScale) }
  @ObservedObject var config: ConfigStore
  @ObservedObject var stats: StatsModel

  private let barHeight: CGFloat = 34
  private let barRadius: CGFloat = 7
  private let handleHeight: CGFloat = 42

  var body: some View {
    let b = budget()
    let gib = currentBudgetGiB(b)
    card("Memory budget") {
      VStack(alignment: .leading, spacing: 8) {
        if let family = ModelPreset.family(for: config.config.model) {
          Text(family)
            .font(f(.caption2))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        GeometryReader { geo in bar(b, gib, geo.size.width) }
          .frame(height: handleHeight)
        GeometryReader { geo in snaps(b, geo.size.width) }
          .frame(height: 14)
        resultLine(b, gib)
        Text(kvLine(b, gib))
          .font(f(size: 10))
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
    }
  }

  // MARK: - Numbers

  /// Measured plan when the server has one, otherwise a host estimate.
  private func budget() -> MemoryBudget {
    if let plan = stats.latest?.memoryPlan, let measured = MemoryBudget.measured(plan) {
      return measured
    }
    let physical = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
    let presets = ModelPreset.presets(for: config.config)
    let active = presets.values.first { $0.matches(config.config) } ?? presets[.maxSpeed]
    return MemoryBudget(
      physicalGiB: physical,
      gpuCeilingGiB: physical * 0.75,
      modelFloorGiB: Double(active?.minMaxMemoryGiB ?? 0),
      floorMeasured: false,
      kvBytesPerToken: nil
    )
  }

  // shortcut: digits only, "48G" / "48"; upgrade if a non-GiB unit ever lands.
  private func typedGiB() -> Int? {
    guard let raw = config.config.maxMemory else { return nil }
    return Int(raw.filter { $0.isNumber })
  }

  /// The value the handle sits at: the typed config value, or the first snap.
  private func currentBudgetGiB(_ b: MemoryBudget) -> Double {
    let raw = typedGiB().map(Double.init) ?? b.budgetGiB(keepFree: b.snapPoints().first ?? 0)
    return min(max(raw, b.modelFloorGiB), b.gpuCeilingGiB)
  }

  private func isSnap(_ b: MemoryBudget, _ gib: Double) -> Bool {
    b.snapPoints().contains { abs(b.budgetGiB(keepFree: $0) - gib) < 0.5 }
  }

  private func set(_ b: MemoryBudget, _ value: Double) {
    let clamped = min(max(value, b.modelFloorGiB), b.gpuCeilingGiB).rounded()
    let snapped = b.snapPoints()
      .map { b.budgetGiB(keepFree: $0) }
      .filter { abs($0 - clamped) <= 1 }
      .min { abs($0 - clamped) < abs($1 - clamped) }
    config.config.maxMemory = "\(Int(snapped ?? clamped))G"
  }

  private func gibText(_ value: Double) -> String {
    value.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(value))" : String(format: "%.1f", value)
  }

  // MARK: - Bar

  @ViewBuilder
  private func bar(_ b: MemoryBudget, _ gib: Double, _ width: CGFloat) -> some View {
    if b.modelFloorGiB > b.gpuCeilingGiB {
      RoundedRectangle(cornerRadius: barRadius)
        .fill(Color.red.opacity(0.25))
        .frame(width: width, height: barHeight)
        .offset(y: (handleHeight - barHeight) / 2)
        .overlay(
          Text(
            "model needs \(gibText(b.modelFloorGiB)) GiB · this Mac's GPU allows \(gibText(b.gpuCeilingGiB)) GiB"
          )
          .font(f(size: 9.5, weight: .medium))
          .lineLimit(1)
        )
    } else {
      let floor = min(b.modelFloorGiB, b.physicalGiB)
      let budget = min(gib, b.physicalGiB)
      let ceiling = min(b.gpuCeilingGiB, b.physicalGiB)
      let kv = max(budget - floor, 0)
      let free = max(ceiling - budget, 0)
      let scale = width / b.physicalGiB
      ZStack(alignment: .topLeading) {
        HStack(spacing: 0) {
          segment(floor * scale, "model \(gibText(floor))", Color.secondary.opacity(0.35))
          segment(kv * scale, "KV \(gibText(kv))", Color.accentColor.opacity(0.55))
          segment(free * scale, "free \(gibText(free))", Color.primary.opacity(0.06))
          segment((b.physicalGiB - ceiling) * scale, "GPU cap", Color.primary.opacity(0.03))
        }
        .clipShape(RoundedRectangle(cornerRadius: barRadius))
        .offset(y: (handleHeight - barHeight) / 2)
        RoundedRectangle(cornerRadius: 3)
          .fill(Color.white)
          .frame(width: 6, height: handleHeight)
          .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.accentColor, lineWidth: 1.5))
          .offset(x: budget * scale - 3)
      }
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { value in set(b, Double(value.location.x) / width * b.physicalGiB) }
      )
      .accessibilityElement()
      .accessibilityLabel("Memory budget")
      .accessibilityValue("\(Int(budget)) gigabytes")
      .accessibilityAdjustableAction { direction in
        set(b, budget + (direction == .increment ? 1 : -1))
      }
    }
  }

  private func segment(_ width: CGFloat, _ label: String, _ color: Color) -> some View {
    Rectangle()
      .fill(color)
      .frame(width: max(width, 0), height: barHeight)
      .overlay {
        if width >= 60 {
          Text(label)
            .font(f(size: 9.5, weight: .medium))
            .foregroundStyle(.primary)
            .lineLimit(1)
        }
      }
  }

  private func snaps(_ b: MemoryBudget, _ width: CGFloat) -> some View {
    ZStack(alignment: .topLeading) {
      ForEach(b.snapPoints(), id: \.self) { keepFree in
        Text("\(Int(keepFree))")
          .font(f(size: 9.5))
          .foregroundStyle(.tertiary)
          .opacity(b.isDimmed(keepFree: keepFree) ? 0.4 : 1)
          .frame(width: 36, alignment: .center)
          .offset(x: b.budgetGiB(keepFree: keepFree) / b.physicalGiB * width - 18)
      }
    }
  }

  private func resultLine(_ b: MemoryBudget, _ gib: Double) -> some View {
    let warning = !b.fits(budget: gib)
    return HStack(spacing: 4) {
      Text("Max Memory \(Int(gib))G · keep free \(Int(b.physicalGiB - gib)) GiB")
        .font(f(size: 11, weight: .medium))
        .foregroundStyle(warning ? Color.orange : Color.primary)
        .lineLimit(1)
      if !isSnap(b, gib) {
        Text("· Custom")
          .font(f(size: 11))
          .foregroundStyle(Color.accentColor)
          .lineLimit(1)
      }
      if !b.floorMeasured {
        Text("· est.")
          .font(f(size: 11))
          .foregroundStyle(.tertiary)
          .lineLimit(1)
      }
    }
  }

  private func kvLine(_ b: MemoryBudget, _ gib: Double) -> String {
    guard let tokens = b.kvTokens(budget: gib) else { return "KV room — known after first start" }
    let lanes = Double(config.config.maxConcurrentRequests ?? 1)
    return "KV room \(tokens / 1000)K tokens · \(Int(Double(tokens) / lanes / 1000))K per lane"
  }

  private func cardChrome<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      content()
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(12)
    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    .overlay(
      RoundedRectangle(cornerRadius: 12)
        .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
    )
  }

  private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content)
    -> some View
  {
    cardChrome {
      Text(title.uppercased())
        .font(f(.caption2, .bold))
        .foregroundStyle(.secondary)
      content()
    }
  }
}
