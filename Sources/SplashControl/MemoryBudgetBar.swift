import SplashControlKit
import SwiftUI

/// The numbers the hub rows print under their controls — the same ones the bar
/// and the verdict box use, so a row can never disagree with the bar.
struct HubSummary {
  let lanes: Int
  let contextLabel: String
  let demandGiB: Double?
  let verdict: Verdict
  let kvBytesPerToken: Double?

  /// Shared GiB formatting: "48" when whole, "48.3" otherwise.
  static func gib(_ value: Double) -> String {
    value.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(value))" : String(format: "%.1f", value)
  }
}

/// The one-line verdict other cards print beside their controls, computed by the
/// same calculator as the memory bar so the two can never disagree.
struct HubVerdict {
  let presetTitle: String
  let lanes: Int
  let contextLabel: String
  let verdict: Verdict
  /// The GiB the outcome text prints: the spill, or the SSD overflow.
  let spillGiB: Double
  /// The SSD cache the verdict was checked against (Auto resolved).
  let ssdCacheGiB: Double
}

/// The single control for `--max-memory` (DESIGN.md § 2.13, § 2.14): one bar
/// scaled to this Mac's physical RAM, segmented model floor · KV room · free ·
/// GPU cap, with one handle that writes the budget back into the config. The KV
/// segment draws demand inside room, the spill strip shows KV past the budget,
/// and the verdict box states the outcome.
/// The rows the card carries sit between the KV line and the verdict, so the
/// budget bar is the hub for everything that sizes the engine's memory.
struct MemoryBudgetBar<Rows: View>: View {
  @Environment(\.uiScale) private var uiScale
  private var f: ScaledFont { ScaledFont(s: uiScale) }
  @ObservedObject var config: ConfigStore
  @ObservedObject var stats: StatsModel
  @ObservedObject var process: SplashProcess
  private let rows: (HubSummary) -> Rows

  init(
    config: ConfigStore, stats: StatsModel, process: SplashProcess,
    @ViewBuilder rows: @escaping (HubSummary) -> Rows
  ) {
    self.config = config
    self.stats = stats
    self.process = process
    self.rows = rows
  }

  private let barHeight: CGFloat = 34
  private let barRadius: CGFloat = 7
  private let handleHeight: CGFloat = 42

  var body: some View {
    let b = budget()
    let gib = currentBudgetGiB(b)
    let verdict = verdictFor(b, gib)
    let lanes = config.config.maxConcurrentRequests ?? SplashConfig.defaultConcurrentRequests
    let summary = HubSummary(
      lanes: lanes,
      contextLabel: config.config.maxContext ?? "Auto",
      demandGiB: b.demandGiB(lanes: lanes, contextTokens: contextTokens()),
      verdict: verdict,
      kvBytesPerToken: b.kvBytesPerToken
    )
    card(
      "Memory budget",
      family: ModelPreset.family(for: config.config.model) ?? "",
      detail: " · \(presetTitle()) · \(b.floorMeasured ? "measured" : "est.")"
    ) {
      VStack(alignment: .leading, spacing: 8) {
        if process.runningMatchesSaved == false { pendingRestart }
        GeometryReader { geo in bar(b, gib, geo.size.width) }
          .frame(height: handleHeight)
        spillRow(b, gib, verdict)
        GeometryReader { geo in snaps(b, geo.size.width) }
          .frame(height: 14)
        legend(b, gib)
        resultLine(b, gib)
        Text(kvLine(b, gib))
          .font(f(size: 10))
          .foregroundStyle(.secondary)
          .lineLimit(1)
        VStack(alignment: .leading, spacing: 10) {
          rows(summary)
        }
        .padding(.top, 2)
        verdictBox(verdict, parts(b, gib), summary)
      }
    }
  }

  // MARK: - Numbers

  /// Measured plan while the running server matches the saved config, or the
  /// last measured plan for this floor-flag combination; otherwise a host estimate.
  func budget() -> MemoryBudget {
    if process.runningMatchesSaved == true, let plan = stats.latest?.memoryPlan,
      let measured = MemoryBudget.measured(plan)
    {
      // Recording in the view body is safe: record() is idempotent.
      MeasuredBudgets.record(measured, flags: SplashProcess.memoryFlags(process.launchArgs))
      return measured
    }
    let physical = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
    if let saved = MeasuredBudgets.lookup(
      flags: SplashProcess.memoryFlags(process.launchArgs), physicalGiB: physical)
    {
      return saved
    }
    let presets = ModelPreset.presets(for: config.config)
    let active = presets.values.first { $0.matches(config.config) } ?? presets[.maxSpeed]
    let borrowed = MeasuredBudgets.borrowed(flags: SplashProcess.memoryFlags(process.launchArgs))
    return MemoryBudget(
      physicalGiB: physical,
      gpuCeilingGiB: borrowed?.gpuCeilingGiB ?? physical * 0.75,
      modelFloorGiB: Double(active?.minMaxMemoryGiB ?? 0),
      floorMeasured: false,
      kvBytesPerToken: borrowed?.kvBytesPerToken
    )
  }

  /// Saved memory flags differ from the running server: numbers are not live yet.
  private var pendingRestart: some View {
    HStack(spacing: 8) {
      Image(systemName: "arrow.clockwise.circle").foregroundStyle(.orange)
      Text("Saved \(presetTitle()) differs from the running server · restart to apply")
        .foregroundStyle(.secondary)
      Spacer()
      Button("Restart Server") {
        NotificationCenter.default.post(name: .restartServerRequest, object: nil)
      }
      .controlSize(.small)
    }
    .font(f(size: 11))
  }

  func presetTitle() -> String {
    ModelPreset.presets(for: config.config).values.first { $0.matches(config.config) }?.title
      ?? "Custom"
  }

  // shortcut: digits plus an optional K/M suffix, the only form the config
  // writes; upgrade if another unit ever lands.
  private func contextTokens() -> Int {
    guard let raw = config.config.maxContext else {
      return stats.latest?.memoryPlan?.maximumContextTokens ?? 0
    }
    let s = raw.uppercased()
    guard let digits = Int(s.filter { $0.isNumber }) else {
      return stats.latest?.memoryPlan?.maximumContextTokens ?? 0
    }
    if s.hasSuffix("K") { return digits * 1024 }
    if s.hasSuffix("M") { return digits * 1_048_576 }
    return digits
  }

  // shortcut: "48G" / "48"; nil or "auto" follows the cache volume like the server.
  func ssdCacheGiB() -> Double {
    if let n = Int(config.config.maxCacheDisk?.filter { $0.isNumber } ?? "") { return Double(n) }
    return Self.autoSSDCacheGiB(cacheDir: config.config.cacheDir)
  }

  /// Auto quota for the volume holding the cache folder (home when unset); 32 if unreadable.
  static func autoSSDCacheGiB(cacheDir: String?) -> Double {
    let path = (cacheDir.map { ($0 as NSString).expandingTildeInPath }) ?? NSHomeDirectory()
    let keys: Set<URLResourceKey> = [.volumeAvailableCapacityKey, .volumeTotalCapacityKey]
    guard let v = try? URL(fileURLWithPath: path).resourceValues(forKeys: keys),
      let free = v.volumeAvailableCapacity, let total = v.volumeTotalCapacity
    else { return 32 }
    return MemoryBudget.autoSSDCacheGiB(
      freeGiB: Double(free) / MemoryBudget.gib, volumeGiB: Double(total) / MemoryBudget.gib)
  }

  func verdictFor(_ b: MemoryBudget, _ gib: Double) -> Verdict {
    b.verdict(
      budget: gib,
      lanes: config.config.maxConcurrentRequests ?? SplashConfig.defaultConcurrentRequests,
      contextTokens: contextTokens(),
      ssdCacheGiB: ssdCacheGiB()
    )
  }

  // shortcut: digits only, "48G" / "48"; upgrade if a non-GiB unit ever lands.
  private func typedGiB() -> Int? {
    guard let raw = config.config.maxMemory else { return nil }
    return Int(raw.filter { $0.isNumber })
  }

  /// The value the handle sits at: the typed config value, or the first snap.
  func currentBudgetGiB(_ b: MemoryBudget) -> Double {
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
    HubSummary.gib(value)
  }

  /// Whether a GiB amount is big enough to print; anything that rounds to 0 is
  /// dropped from the legend instead of showing "0".
  private func printable(_ value: Double) -> Bool {
    gibText(value) != "0" && gibText(value) != "0.0"
  }

  /// Bar label for the KV segment: the room is a ceiling, and demand is the
  /// worst case (every lane at full context at once), never what is loaded now.
  private func kvLabel(_ room: Double, _ demand: Double?) -> String {
    guard let demand else { return "KV \(gibText(room))" }
    return "KV \(gibText(room)) · worst \(gibText(demand))"
  }

  /// One source of the bar's numbers, so the legend can't drift from the bar.
  private struct Parts {
    let floor: Double
    let budget: Double
    let room: Double
    let demand: Double?
    let keepFree: Double
    let gpuLimit: Double
    var used: Double { min(demand ?? 0, room) }
    var roomLeft: Double { room - used }
  }

  private func parts(_ b: MemoryBudget, _ gib: Double) -> Parts {
    let floor = min(b.modelFloorGiB, b.physicalGiB)
    let budget = min(gib, b.physicalGiB)
    let ceiling = min(b.gpuCeilingGiB, b.physicalGiB)
    return Parts(
      floor: floor,
      budget: budget,
      room: max(budget - floor, 0),
      demand: b.demandGiB(
        lanes: config.config.maxConcurrentRequests ?? SplashConfig.defaultConcurrentRequests,
        contextTokens: contextTokens()),
      keepFree: b.physicalGiB - budget,
      gpuLimit: b.physicalGiB - ceiling
    )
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
      let p = parts(b, gib)
      let free = max(p.keepFree - p.gpuLimit, 0)
      let scale = width / b.physicalGiB
      ZStack(alignment: .topLeading) {
        RoundedRectangle(cornerRadius: barRadius)
          .fill(Color.primary.opacity(0.06))
          .frame(width: width, height: barHeight)
        HStack(spacing: 0) {
          segment(
            p.floor * scale, "model \(gibText(p.floor))", Color.primary.opacity(0.18), .primary)
          kvSegment(p.room * scale, p.room, p.demand)
          segment(free * scale, "free \(gibText(free))", Color.green.opacity(0.35), .primary)
          segment(
            p.gpuLimit * scale, "GPU limit",
            ZStack {
              Color.green.opacity(0.35)
              HatchPattern(color: Color.primary.opacity(0.18))
            },
            .secondary
          )
        }
        .clipShape(RoundedRectangle(cornerRadius: barRadius))
        .offset(y: (handleHeight - barHeight) / 2)
        RoundedRectangle(cornerRadius: 3)
          .fill(Color.white)
          .frame(width: 6, height: handleHeight)
          .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.accentColor, lineWidth: 2))
          .shadow(radius: 2)
          .offset(x: p.budget * scale - 3)
      }
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { value in set(b, Double(value.location.x) / width * b.physicalGiB) }
      )
      .focusable()
      .focusEffectDisabled()
      .onKeyPress(.leftArrow) {
        set(b, p.budget - 1)
        return .handled
      }
      .onKeyPress(.rightArrow) {
        set(b, p.budget + 1)
        return .handled
      }
      .accessibilityElement()
      .accessibilityLabel("Memory budget")
      .accessibilityValue("\(Int(p.budget)) gigabytes")
      .accessibilityAdjustableAction { direction in
        set(b, p.budget + (direction == .increment ? 1 : -1))
      }
    }
  }

  /// One segment: a fill (flat or hatched) with its label inside, dropped when
  /// the segment is narrower than 60 pt (DESIGN.md § 2.13).
  private func segment(
    _ width: CGFloat, _ label: String, _ fill: some View, _ labelColor: some ShapeStyle
  ) -> some View {
    fill
      .frame(width: max(width, 0), height: barHeight)
      .overlay {
        if width >= 60 {
          Text(label)
            .font(f(size: 9.5, weight: .medium))
            .foregroundStyle(labelColor)
            .lineLimit(1)
        }
      }
  }

  private func kvSegment(_ width: CGFloat, _ room: Double, _ demand: Double?) -> some View {
    Rectangle()
      .fill(Color.accentColor.opacity(0.25))
      .frame(width: max(width, 0), height: barHeight)
      .overlay(alignment: .leading) {
        if let demand, room > 0 {
          Rectangle()
            .fill(Color.accentColor.opacity(0.6))
            .frame(width: max(width, 0) * min(demand / room, 1), height: barHeight)
        }
      }
      .overlay {
        if width >= 60 {
          Text(kvLabel(room, demand))
            .font(f(size: 9.5, weight: .medium))
            .foregroundStyle(.primary)
            .lineLimit(1)
        }
      }
  }

  @ViewBuilder
  private func spillRow(_ b: MemoryBudget, _ gib: Double, _ verdict: Verdict) -> some View {
    let spill =
      switch verdict {
      case .spills(let gig): gig
      case .exceedsSSD(let over): ssdCacheGiB() + over
      default: 0.0
      }
    let ink =
      switch verdict {
      case .exceedsSSD: Color.red
      default: Color.orange
      }
    if spill > 0 {
      GeometryReader { geo in
        VStack(alignment: .leading, spacing: 2) {
          HatchPattern(color: Color.orange.opacity(0.5))
            .frame(width: max(spill / b.physicalGiB * geo.size.width, 6), height: 10)
            .clipShape(RoundedRectangle(cornerRadius: 3))
          Text("↳ up to \(gibText(spill)) GiB may spill to SSD")
            .font(f(size: 10))
            .foregroundStyle(ink)
            .lineLimit(1)
            .fixedSize()
        }
        .offset(x: min(gib / b.physicalGiB * geo.size.width, geo.size.width - 180))
      }
      .frame(height: 26)
      .padding(.top, -4)
    }
  }

  private func verdictBox(_ verdict: Verdict, _ parts: Parts, _ summary: HubSummary) -> some View {
    let lanes = max(summary.lanes, 1)
    // Lanes that fit at the configured context: the room divided by one lane's
    // worst-case KV, which is the total demand divided by the lane count.
    let fitting =
      summary.demandGiB.map { max(0, Int(parts.room * Double(lanes) / $0)) } ?? 0
    let (outcome, color) =
      switch verdict {
      case .fitsInRAM(let spare):
        (
          "fits in RAM · \(gibText(spare)) GiB KV to spare · \(Int(parts.keepFree)) GiB free for macOS",
          Color.green
        )
      case .spills(let gig):
        (
          "fits \(fitting) \(fitting == 1 ? "lane" : "lanes") at \(summary.contextLabel) · \(lanes) full lanes spill \(gibText(gig)) GiB to SSD — slower, not an error",
          Color.orange
        )
      case .exceedsSSD(let over):
        ("\(lanes) full lanes overflow the SSD cache by \(gibText(over)) GiB", Color.red)
      case .unknown:
        ("unknown until first start", Color.secondary)
      }
    return HStack(spacing: 4) {
      Text("Verdict:")
        .font(f(size: 12))
        .foregroundStyle(.secondary)
        .lineLimit(1)
      Text(outcome)
        .font(f(size: 12, weight: .bold))
        .foregroundStyle(color)
        .lineLimit(1)
    }
    .padding(.vertical, 8)
    .padding(.horizontal, 10)
    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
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

  /// Colour key under the snap row; carries the numbers the bar drops on
  /// segments under 60 pt (DESIGN.md § 2.13). Values come from the same
  /// parts() as the bar, so they cannot drift.
  private func legend(_ b: MemoryBudget, _ gib: Double) -> some View {
    let p = parts(b, gib)
    return HStack(spacing: 14) {
      if printable(p.floor) {
        legendItem("model \(gibText(p.floor))") {
          RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(0.18))
        }
      }
      if process.runningMatchesSaved == true, let allocated = stats.latest?.kv?.allocatedBytes {
        let used = Double(allocated) / 1_073_741_824
        if printable(used) {
          legendItem("KV in use now \(gibText(used))") {
            RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(0.6))
          }
        }
      }
      if let demand = p.demand {
        if demand > p.room {
          // Outline, not fill: a ceiling, not memory in use.
          legendItem("KV worst case \(gibText(demand))") {
            RoundedRectangle(cornerRadius: 2).strokeBorder(Color.accentColor, lineWidth: 1.5)
          }
        } else if printable(demand) {
          legendItem("KV worst case \(gibText(demand))") {
            RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(0.6))
          }
        }
      }
      if printable(p.roomLeft) {
        legendItem("KV room \(gibText(p.roomLeft))") {
          RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(0.25))
        }
      }
      if printable(p.keepFree) {
        legendItem("free for macOS \(gibText(p.keepFree))") {
          RoundedRectangle(cornerRadius: 2).fill(Color.green.opacity(0.35))
        }
      }
      if p.gpuLimit > 0 {
        legendItem("GPU limit \(gibText(p.gpuLimit))") {
          ZStack {
            Color.green.opacity(0.35)
            HatchPattern(color: Color.primary.opacity(0.18))
          }
        }
      }
    }
    .font(f(size: 10.5))
    .foregroundStyle(.secondary)
    .lineLimit(1)
  }

  private func legendItem(_ label: String, @ViewBuilder _ swatch: () -> some View) -> some View {
    HStack(spacing: 4) {
      swatch()
        .frame(width: 8, height: 8)
        .clipShape(RoundedRectangle(cornerRadius: 2))
      Text(label)
    }
  }

  private func resultLine(_ b: MemoryBudget, _ gib: Double) -> some View {
    let warning = !b.fits(budget: gib)
    return HStack(spacing: 4) {
      Text("Max Memory \(Int(gib)) GiB · keep free \(Int(b.physicalGiB - gib)) GiB")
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
    let lanes = Double(
      config.config.maxConcurrentRequests ?? SplashConfig.defaultConcurrentRequests)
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

  private func card<Content: View>(
    _ title: String, family: String, detail: String, @ViewBuilder content: () -> Content
  ) -> some View {
    cardChrome {
      HStack(spacing: 6) {
        Text(title.uppercased())
          .font(f(.caption2, .bold))
          .foregroundStyle(.secondary)
          .lineLimit(1)
        Spacer()
        if !family.isEmpty {
          HStack(spacing: 0) {
            Text(family)
              .font(f(.caption, .bold))
              .lineLimit(1)
            Text(detail)
              .font(f(.caption))
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
        }
      }
      content()
    }
  }
}

extension MemoryBudgetBar<EmptyView> {
  /// The verdict line other cards print beside their controls, built from this
  /// bar's own numbers so no math is duplicated.
  @MainActor
  static func hubVerdict(
    config: ConfigStore, stats: StatsModel, process: SplashProcess
  ) -> HubVerdict {
    let bar = MemoryBudgetBar(config: config, stats: stats, process: process) { _ in EmptyView() }
    let b = bar.budget()
    let verdict = bar.verdictFor(b, bar.currentBudgetGiB(b))
    let spill =
      switch verdict {
      case .spills(let gig): gig
      case .exceedsSSD(let over): over
      default: 0.0
      }
    return HubVerdict(
      presetTitle: bar.presetTitle(),
      lanes: config.config.maxConcurrentRequests ?? SplashConfig.defaultConcurrentRequests,
      contextLabel: config.config.maxContext ?? "Auto",
      verdict: verdict,
      spillGiB: spill,
      ssdCacheGiB: bar.ssdCacheGiB()
    )
  }
}

extension Notification.Name {
  /// Posted by in-window Restart buttons; TrayController runs its confirmed restart.
  static let restartServerRequest = Notification.Name("SplashControl.restartServerRequest")
}
