import Charts
import SplashControlKit
import SwiftUI

// MARK: - Formatting helpers

private func fmt(_ value: Double?, _ format: String, suffix: String = "") -> String {
  guard let value else { return "—" }
  return String(format: format, value) + suffix
}

private func fmtGiB(_ bytes: UInt64?) -> String {
  guard let bytes else { return "—" }
  return String(format: "%.1f", Double(bytes) / 1_073_741_824)
}

private func fmtTok(_ tokens: UInt64?) -> String {
  guard let tokens else { return "—" }
  if tokens >= 1_000_000 {
    return String(format: "%.1fM", Double(tokens) / 1_000_000)
  } else if tokens >= 1_000 {
    return String(format: "%.1fK", Double(tokens) / 1_000)
  }
  return "\(tokens)"
}

/// Token counts read as tokens, not bytes: "3.6M", "737K".
func fmtTokenCount(_ tokens: Int) -> String {
  if tokens >= 1_000_000 {
    return String(format: "%.1fM", Double(tokens) / 1_000_000)
  }
  return String(format: "%.0fK", Double(tokens) / 1_000)
}

/// KV POOL's caption: the pool's fill against the KV capacity the plan
/// budgeted (`memory_plan.budget.kv_capacity_tokens`, splash 1.8+), then what
/// one request costs. At 85 % the pool starts evicting old prefixes, the one
/// thing worth warning about here. A server without the capacity key keeps the
/// old context-cap caption and never warns.
func kvPoolCaption(
  pool: Int?, capacity: Int?, ctxCap: Int?, ctxNative: Int?
) -> (text: String, warning: Bool) {
  func pct(of denominator: Int?) -> Double? {
    guard let pool, let denominator, denominator > 0 else { return nil }
    return Double(pool) / Double(denominator) * 100
  }
  let ctxText = ctxCap.map { String(format: "%.0fK", Double($0) / 1024) } ?? "?"
  // The enforced cap is min(native, memory budget, --max-context), so the
  // fallback says which ceiling bounds it instead of implying the model limit.
  let window =
    ctxNative.flatMap {
      $0 > (ctxCap ?? 0) ? " of \(String(format: "%.0fK", Double($0) / 1024)) window" : nil
    } ?? ""

  if let capacity, let fill = pct(of: capacity) {
    let warning = fill >= 85
    let tail = warning ? "evicting soon" : "\(ctxText) per request"
    return (
      "\(String(format: "%.0f", fill))% of \(fmtTokenCount(capacity)) · \(tail)", warning
    )
  }
  return (
    "\(pct(of: ctxCap).map { String(format: "%.0f", $0) } ?? "-")% of ctx cap · \(ctxText)\(window)",
    false
  )
}

/// One formatter for the scrub readout and the window buttons. Local time, the
/// same zone both log channels are pinned to, so a caret time can be matched
/// against a log line by eye.
enum Stamp {
  static let clock: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(identifier: "Europe/Berlin")
    f.dateFormat = "HH:mm:ss"
    return f
  }()
}

// MARK: - Hero panels

private struct HeroPanel: View {
  @Environment(\.uiScale) private var uiScale
  private var f: ScaledFont { ScaledFont(s: uiScale) }
  let title: String
  let value: String
  let unit: String
  let accent: Color
  let caption: String
  /// Optional status icon, top-right of the title row (e.g. power ⚡, pressure ⚠).
  var icon: (() -> AnyView)? = nil

  /// Base 108 pt panel height, grown with the zoom step so the 40 pt value
  /// never clips. Chrome stays system-sized; only the panel box follows text.
  private var heroHeight: CGFloat { 108 * uiScale }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 4) {
        Text(title.uppercased())
          .font(f(.caption2, .semibold))
          .foregroundStyle(.secondary)
        Spacer(minLength: 4)
        if let icon { icon() }
      }
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Text(value)
          .font(f(size: 40, weight: .bold, design: .rounded))
          .monospacedDigit()
          .lineLimit(1)
          .minimumScaleFactor(0.3)
          .foregroundStyle(accent)
        Text(unit)
          .font(f(.title3, .medium))
          .foregroundStyle(.secondary)
      }
      Text(caption)
        .font(f(.caption))
        .foregroundStyle(.tertiary)
        .lineLimit(1)
    }
    // The 40 pt hero value scales with the zoom step, so the panel height
    // scales with it — a fixed 108 would clip the value at 175–200 %.
    .frame(maxWidth: .infinity, minHeight: heroHeight, maxHeight: heroHeight, alignment: .leading)
    .padding()
    .background(.surfaceCard, in: RoundedRectangle(cornerRadius: 12))
    .overlay(
      RoundedRectangle(cornerRadius: 12)
        .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
    )
  }
}

// MARK: - Chart

struct SeriesChart: View {
  @Environment(\.uiScale) private var uiScale
  private var f: ScaledFont { ScaledFont(s: uiScale) }
  let title: String
  let unit: String
  let samples: [Sample]
  let markers: [Marker]
  let value: (Sample) -> Double?
  let color: Color
  var primaryName: String = "value"
  /// Shared scrub instant. One binding, four charts: the same x position means
  /// the same second everywhere, which is what makes a TTFT spike readable
  /// against the memory curve that preceded it.
  @Binding var hoverDate: Date?
  /// Extra series. An array rather than one `secondary` because a memory chart
  /// legitimately carries three lines (load, available, and a floor marker),
  /// and a second slot would have meant inventing a third property each time.
  var extras: [Extra] = []
  struct Extra {
    let name: String
    let color: Color
    let value: (Sample) -> Double?
  }
  /// Fixed y-axis ceiling (e.g. 150 tok/s on this machine, or physical memory
  /// on the memory chart); nil = auto-scale
  var yMax: Double? = nil
  /// Minimum y-axis floor to prevent micro-decimal ticks when idle (e.g. 1.0 s on TTFT)
  var yMinFloor: Double? = nil
  /// Desired count of x-axis tick marks (fewer for side-by-side charts)
  var desiredTicks: Int = 5
  /// Rolling window for the x-axis (the buffer may retain more).
  var window: TimeInterval = 60 * 60
  /// Optional horizontal threshold rules (e.g. context ceiling)
  var thresholdLines: [ThresholdLine] = []
  /// Optional suffix appended to the primary series value in the scrub header (e.g. "% of cap")
  var scrubSuffix: ((Double?) -> String)? = nil
  struct ThresholdLine: Equatable {
    let value: Double
    let label: String
    let color: Color
    var position: AnnotationPosition = .bottom
    var alignment: Alignment = .leading
    var pinsMax: Bool = true
  }
  /// Primary-series render mode: plain line or prominent bars.
  var mode: Mode = .line

  enum Mode {
    case line
    case bars
  }

  private var bucketName: String {
    let seconds = Int(bucketDuration)
    return seconds >= 60 ? "\(seconds / 60)m avg" : "\(seconds)s avg"
  }

  private var seriesNames: [String] {
    [primaryName] + extras.map(\.name)
  }

  private var seriesColors: [Color] {
    [color] + extras.map(\.color)
  }

  /// One closure for every plotted series, indexed the same way as
  /// `seriesNames` — so the bucketing below has a single extract function
  /// instead of a parallel array of optionals per sample.
  private var extractors: [(Sample) -> Double?] {
    [value] + extras.map(\.value)
  }

  private var rawPoints: [StatsModel.ChartPoint] {
    var out: [StatsModel.ChartPoint] = []
    for s in windowSamples {
      let v = s.gap ? nil : value(s)
      out.append(StatsModel.ChartPoint(date: s.date, value: v, series: primaryName))
      for e in extras {
        out.append(
          StatsModel.ChartPoint(
            date: s.date, value: s.gap ? nil : e.value(s),
            series: e.name))
      }
    }
    return out
  }

  private var bucketDuration: TimeInterval {
    guard mode == .bars else { return 1 }
    // Dynamic batch duration scaling with window:
    // - 15m (900s)  -> 10s buckets (90 bars max, solid 6-10pt width, responsive real-time view)
    // - 30m (1800s) -> 20s buckets (90 bars max, solid 6-10pt width)
    // - 1h  (3600s) -> 40s buckets (90 bars max, solid 6-10pt width)
    if window <= 900 {
      return 10
    } else if window <= 1800 {
      return 20
    } else {
      return 40
    }
  }

  private func barDate(for point: StatsModel.ChartPoint) -> Date {
    let count = seriesNames.count
    guard count > 1 else {
      return point.date.addingTimeInterval(bucketDuration * 0.5)
    }
    let idx = seriesNames.firstIndex(of: point.series) ?? 0
    if count == 2 {
      let frac = idx == 0 ? 0.28 : 0.72
      return point.date.addingTimeInterval(bucketDuration * frac)
    }
    let step = 0.8 / Double(count - 1)
    let frac = 0.1 + Double(idx) * step
    return point.date.addingTimeInterval(bucketDuration * frac)
  }

  private var barWidth: CGFloat {
    guard let domain = xDomain else { return 6.0 }
    let span = max(bucketDuration, domain.upperBound.timeIntervalSince(domain.lowerBound))
    let visibleSlots = max(1.0, span / bucketDuration)
    let slotWidth = 740.0 / visibleSlots
    let seriesCount = CGFloat(max(1, seriesNames.count))
    if seriesCount > 1 {
      let dynamic = slotWidth * 0.38
      return max(2.0, min(5.0, dynamic))
    } else {
      let dynamic = slotWidth * 0.75
      return max(4.0, min(10.0, dynamic))
    }
  }

  private func bucketStart(for date: Date) -> Date {
    StatsModel.bucketStart(for: date, duration: bucketDuration)
  }

  /// Samples inside the rolling x window. `samples` is append-only in date
  /// order, so the lower bound is a binary search rather than a filter: a 5 h
  /// retention buffer at a 1 s poll holds ~18 000 samples, and building marks
  /// for all of them to keep the ~900 on screen is what made every layout
  /// pass cost ~200 ms. One bucket of slack keeps a bucket straddling the
  /// lower bound fully accumulated, so the leftmost bar is unchanged.
  private var windowSamples: ArraySlice<Sample> {
    guard let last = samples.last?.date else { return [] }
    let cutoff = last.addingTimeInterval(-window - bucketDuration)
    return samples[StatsModel.lowerBound(cutoff, in: samples)...]
  }

  /// Bar charts bucket; line charts plot raw samples. Bucketing itself lives in
  /// `StatsModel.chartPoints` — pure, assertable, and no longer part of this
  /// view's body evaluation.
  private var points: [StatsModel.ChartPoint] {
    guard mode == .bars else { return rawPoints }
    let fns = extractors
    return StatsModel.chartPoints(
      samples: windowSamples, series: seriesNames,
      duration: bucketDuration
    ) { sample, i in
      fns[i](sample)
    }
  }

  /// Points inside the rolling x window. Marks outside the domain would be
  /// clipped anyway; filtering keeps the mark count small for wide buffers.
  private var visiblePoints: [StatsModel.ChartPoint] {
    guard let d = xDomain else { return points }
    return points.filter { d.contains($0.date) }
  }

  private var visiblePrimaryValues: [Double] {
    visiblePoints.filter { $0.series == primaryName }.compactMap(\.value)
  }

  private var visibleAverage: Double? {
    let values = visiblePrimaryValues
    guard !values.isEmpty else { return nil }
    return values.reduce(0.0, +) / Double(values.count)
  }

  /// Fixed-span rolling window: the axis always covers the last `window`
  /// of wall-clock time (clamped to the first sample while the buffer fills).
  private var xDomain: ClosedRange<Date>? {
    guard let last = samples.last?.date else { return nil }
    let lower = max(samples.first?.date ?? last, last.addingTimeInterval(-window))
    return lower...last
  }

  private var barPadding: TimeInterval {
    guard mode == .bars else { return 1 }
    return bucketDuration
  }

  private var plotDomain: ClosedRange<Date>? {
    guard let domain = xDomain else { return nil }
    guard mode == .bars else {
      return domain.lowerBound...domain.upperBound.addingTimeInterval(1.5)
    }
    let padding = barPadding
    return domain.lowerBound.addingTimeInterval(
      -padding)...domain.upperBound.addingTimeInterval(padding)
  }

  private var yUpper: Double {
    if let yMax { return yMax }
    let top = visiblePoints.compactMap(\.value).max() ?? 0
    let bound = max(top, thresholdLines.filter(\.pinsMax).map(\.value).max() ?? 0)
    if let yMinFloor { return max(bound, yMinFloor) }
    if mode != .bars { return max(bound, 1.0) }
    return StatsModel.autoScaleCeiling(observed: bound)
  }

  private func statLabel(_ name: String, _ v: Double?) -> some View {
    HStack(spacing: 3) {
      Text("\(name):")
        .foregroundStyle(.secondary)
      Text(v.map { String(format: "%.1f", $0) + (unit.isEmpty ? "" : " " + unit) } ?? "—")
        .fontWeight(.semibold)
        .monospacedDigit()
    }
    .font(f(.caption2))
  }

  private func lastValue(upTo date: Date? = nil, extractor: (Sample) -> Double?) -> Double? {
    if let date {
      return windowSamples.filter { $0.date <= date }.reversed().lazy.compactMap(extractor).first
    }
    return windowSamples.reversed().lazy.compactMap(extractor).first
  }

  private func legendItem(_ name: String, _ col: Color, value: Double? = nil) -> some View {
    HStack(spacing: 4) {
      Circle()
        .fill(col)
        .frame(width: 6, height: 6)
      Text(name)
        .font(f(.caption2))
        .foregroundStyle(.secondary)
      if let value {
        Text(unit == "%" ? String(format: "%.0f%%", value) : String(format: "%.1f", value))
          .font(f(.caption2, .semibold))
          .monospacedDigit()
          .foregroundStyle(.primary)
      }
    }
  }

  /// Readout for the scrub cursor, reporting values for all series at this chart's instant.
  private var scrubReadout: some View {
    guard let d = hoverDate else {
      return AnyView(EmptyView())
    }
    let pv: Double?
    let evs: [(String, Color, Double?)]
    if mode == .bars {
      let bStart = bucketStart(for: d)
      let bVal = points.first(where: { $0.series == primaryName && $0.date == bStart })?.value
      pv = bVal ?? lastValue(upTo: d, extractor: value)
      evs = extras.map { e in
        let ebVal = points.first(where: { $0.series == e.name && $0.date == bStart })?.value
        let val = ebVal ?? lastValue(upTo: d, extractor: e.value)
        return (e.name, e.color, val)
      }
    } else {
      guard let s = nearest(to: d) else { return AnyView(EmptyView()) }
      pv = value(s) ?? lastValue(upTo: d, extractor: value)
      evs = extras.map { e in
        let val = e.value(s) ?? lastValue(upTo: d, extractor: e.value)
        return (e.name, e.color, val)
      }
    }
    return AnyView(
      HStack(spacing: 8) {
        HStack(spacing: 3) {
          Circle().fill(color).frame(width: 5, height: 5)
          let formatted =
            (pv.map { unit == "%" ? String(format: "%.0f%%", $0) : String(format: "%.1f", $0) }
              ?? "—") + (scrubSuffix?(pv) ?? "")
          Text("\(primaryName) \(formatted)")
            .font(f(size: 10, weight: .semibold, design: .monospaced))
        }
        ForEach(evs, id: \.0) { name, col, val in
          HStack(spacing: 3) {
            Circle().fill(col).frame(width: 5, height: 5)
            let formatted =
              val.map { unit == "%" ? String(format: "%.0f%%", $0) : String(format: "%.1f", $0) }
              ?? "—"
            Text("\(name) \(formatted)")
              .font(f(size: 10, weight: .semibold, design: .monospaced))
          }
        }
      }
    )
  }

  /// Closest sample in the window to an instant. Binary search, because the
  /// buffer reaches 18 000 samples and this runs on every pointer move.
  private func nearest(to date: Date) -> Sample? {
    let all = Array(windowSamples)
    guard !all.isEmpty else { return nil }
    var lo = 0
    var hi = all.count - 1
    while lo < hi {
      let mid = lo + (hi - lo) / 2
      if all[mid].date < date { lo = mid + 1 } else { hi = mid }
    }
    return [max(0, lo - 1), lo]
      .map { all[$0] }
      .min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
  }

  /// Shared scrub cursor. A drag (or hover) anywhere on any chart sets the date;
  /// every chart then draws its rule at that instant. `.chartOverlay` rather
  /// than per-chart geometry so the x position is mapped by the framework.
  private var scrubOverlay: some View {
    GeometryReader { geo in
      Rectangle()
        .fill(.clear)
        .contentShape(Rectangle())
        .gesture(
          DragGesture(minimumDistance: 0)
            .onChanged { drag in
              let domain = plotDomain ?? .distantPast ... .distantFuture
              let span = domain.upperBound.timeIntervalSince(domain.lowerBound)
              guard span > 0 else { return }
              let x = min(max(drag.location.x, 0), geo.size.width)
              hoverDate = domain.lowerBound.addingTimeInterval(span * x / geo.size.width)
            }
        )
        .onTapGesture { hoverDate = nil }
    }
  }

  private var styledChart: some View {
    let currentPoints = visiblePoints
    let currentBarWidth = barWidth
    let currentThresholds = thresholdLines.filter { $0.value <= yUpper }
    let domain = plotDomain ?? .distantPast ... .distantFuture
    let chart = Chart {
      ForEach(currentThresholds, id: \.label) { threshold in
        RuleMark(y: .value("Threshold", threshold.value))
          .foregroundStyle(threshold.color.opacity(0.85))
          .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
          .annotation(position: threshold.position, alignment: threshold.alignment, spacing: 2) {
            Text(threshold.label)
              .font(f(size: 8, weight: .semibold, design: .monospaced))
              .foregroundStyle(threshold.color)
              .padding(.horizontal, 4)
              .padding(.vertical, 1.5)
              .background(
                RoundedRectangle(cornerRadius: 3)
                  .fill(Color(nsColor: .controlBackgroundColor).opacity(0.85))
              )
              .overlay(
                RoundedRectangle(cornerRadius: 3)
                  .strokeBorder(threshold.color.opacity(0.5), lineWidth: 0.5)
              )
          }
      }
      if mode == .bars {
        ForEach(currentPoints) { point in
          if let pv = point.value {
            if extras.isEmpty {
              BarMark(
                x: .value("Time", barDate(for: point)),
                y: .value(unit, pv),
                width: .fixed(currentBarWidth)
              )
              .foregroundStyle(color.opacity(0.85))
              .cornerRadius(2)
            } else {
              BarMark(
                x: .value("Time", barDate(for: point)),
                y: .value(unit, pv),
                width: .fixed(currentBarWidth)
              )
              .foregroundStyle(by: .value("Series", point.series))
              .cornerRadius(1.5)
            }
          }
        }
      } else {
        ForEach(currentPoints) { point in
          if let pv = point.value {
            LineMark(
              x: .value("Time", point.date),
              y: .value(unit, pv),
              series: .value("Series", point.series)
            )
            .foregroundStyle(by: .value("Series", point.series))
            .interpolationMethod(.monotone)
          }
        }
      }
      ForEach(markers.filter { domain.lowerBound <= $0.date && $0.date <= domain.upperBound }) {
        marker in
        if marker.label.hasPrefix(StatsModel.optionsMarkerPrefix) {
          // A changed running option: the change itself above the line, the
          // generic slider badge below. caption2, one line, middle truncation —
          // a long list must not cover the chart title or the plot.
          let change = String(marker.label.dropFirst(StatsModel.optionsMarkerPrefix.count))
          RuleMark(x: .value("Mark", marker.date))
            .foregroundStyle(Color.secondary.opacity(0.75))
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            .annotation(
              position: .top, alignment: .leading,
              overflowResolution: .init(x: .fit(to: .chart), y: .disabled)
            ) {
              Text(change)
                .font(f(.caption2))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
            }
            .annotation(
              position: .bottom, alignment: .center, spacing: 23,
              overflowResolution: .init(x: .fit(to: .chart), y: .disabled)
            ) {
              Image(systemName: "slider.horizontal.3")
                .font(f(size: 7, weight: .semibold))
                .foregroundStyle(Color.secondary)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(
                  RoundedRectangle(cornerRadius: 3)
                    .fill(Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                  RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(Color.secondary.opacity(0.6), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.12), radius: 1, x: 0, y: 1)
                .help(marker.label)
            }
        } else {
          let markerColor: Color = {
            switch marker.severity {
            case .critical: return .red
            case .warn: return .orange
            default:
              if marker.label.starts(with: "Thermal") { return .orange }
              if marker.label.starts(with: "Compact") { return .orange }
              return .blue
            }
          }()

          RuleMark(x: .value("Mark", marker.date))
            .foregroundStyle(markerColor.opacity(0.75))
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            .annotation(position: .bottom, alignment: .center, spacing: 18) {
              Image(systemName: "arrowtriangle.up.fill")
                .font(f(size: 6))
                .foregroundStyle(markerColor)
            }
            .annotation(
              position: .bottom, alignment: .center, spacing: 23,
              overflowResolution: .init(x: .fit(to: .chart), y: .disabled)
            ) {
              let (icon, badgeText): (String, String?) = {
                if marker.label.starts(with: "Thermal") {
                  return ("flame.fill", nil)
                } else if marker.label.starts(with: "Power") {
                  return ("bolt.fill", nil)
                } else if marker.label.starts(with: "Compact") {
                  return ("scissors", marker.compactDuration)
                }
                return ("circle.fill", nil)
              }()
              HStack(spacing: 2) {
                Image(systemName: icon)
                  .font(f(size: 7, weight: .semibold))
                if let badgeText {
                  Text(badgeText)
                    .font(f(size: 8, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
                }
              }
              .foregroundStyle(markerColor)
              .padding(.horizontal, 4)
              .padding(.vertical, 2)
              .background(
                RoundedRectangle(cornerRadius: 3)
                  .fill(Color(nsColor: .controlBackgroundColor))
              )
              .overlay(
                RoundedRectangle(cornerRadius: 3)
                  .strokeBorder(markerColor.opacity(0.6), lineWidth: 1)
              )
              .shadow(color: Color.black.opacity(0.12), radius: 1, x: 0, y: 1)
              .help(marker.label)
            }
        }
      }
      // The scrub rule, drawn last so it sits above the data.
      if let hoverDate, plotDomain.map({ $0.contains(hoverDate) }) == true {
        RuleMark(x: .value("Scrub", hoverDate))
          .foregroundStyle(.primary.opacity(0.55))
          .lineStyle(StrokeStyle(lineWidth: 1))
          .zIndex(10)
      }
    }
    .chartForegroundStyleScale(domain: seriesNames, range: seriesColors)
    .chartLegend(.hidden)
    .chartXAxis {
      // Seconds are mandatory below a minute. Four consecutive 15 s bars
      // formatted hour:minute all read "23:32", which is exactly how a
      // working 15 s chart was read as one bar per minute.
      AxisMarks(values: .automatic(desiredCount: desiredTicks)) { _ in
        AxisGridLine()
        AxisValueLabel(
          format: bucketDuration < 60
            ? .dateTime.hour().minute().second()
            : .dateTime.hour().minute(),
          anchor: .top)
      }
    }
    .chartYScale(domain: 0...yUpper)
    .chartOverlay { _ in scrubOverlay }
    .padding(.top, 4)
    .padding(.bottom, 22)
    .frame(height: 136)

    if let domain = plotDomain {
      return AnyView(chart.chartXScale(domain: domain))
    }
    return AnyView(chart)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Text(
          "\(title) \(unit.isEmpty ? "" : "(" + unit + ")")\(mode == .bars ? " · \(bucketName)" : "")"
        )
        .font(f(.caption, .semibold))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        Spacer()
        if hoverDate != nil {
          scrubReadout
        } else if !extras.isEmpty {
          HStack(spacing: 8) {
            legendItem(primaryName, color, value: lastValue(extractor: value))
            ForEach(extras, id: \.name) { e in
              legendItem(e.name, e.color, value: lastValue(extractor: e.value))
            }
          }
          .lineLimit(1)
        } else if mode == .bars {
          HStack(spacing: 8) {
            statLabel("min", visiblePrimaryValues.min())
            statLabel("max", visiblePrimaryValues.max())
            statLabel("avg", visibleAverage)
            statLabel("last", visiblePrimaryValues.last)
          }
          .lineLimit(1)
        }
      }
      // Not `points.isEmpty`: empty buckets now contribute nil-valued
      // points, so a chart with nothing to plot is non-empty.
      if points.allSatisfy({ $0.value == nil }) {
        Text("collecting…")
          .font(f(.caption))
          .foregroundStyle(.tertiary)
          .frame(maxWidth: .infinity, minHeight: 90)
      } else {
        styledChart
      }
    }
    .padding(12)
    .background(.surfaceCard, in: RoundedRectangle(cornerRadius: 12))
    .overlay(
      RoundedRectangle(cornerRadius: 12)
        .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
    )
    .frame(maxWidth: .infinity, alignment: .center)
  }
}

// MARK: - Small stat tiles

private struct Tile: View {
  @Environment(\.uiScale) private var uiScale
  private var f: ScaledFont { ScaledFont(s: uiScale) }
  let title: String
  var info: String? = nil
  let value: String
  var warning: Bool = false
  var caption: String? = nil
  /// Orange caption instead of the tertiary grey: the figure under the value
  /// is the warning, the value itself stays neutral like every other tile.
  var captionWarning: Bool = false
  /// When set, a warning icon appears top-right of the title with this as tooltip.
  var alert: String? = nil
  var alertColor: Color = .orange
  /// Optional action control, top-right of the title row after any alert icon
  /// (e.g. the SSD tier's cache reset). Rigid like the alert: it must never
  /// flex or the title's Spacer math shifts.
  var action: (() -> AnyView)? = nil

  /// The caption's ink: tertiary grey, or orange when the figure below the
  /// value is the warning. A Color pair, because `.tertiary` on a ShapeStyle
  /// is the hierarchical level and the compiler cannot pick it here.
  private var captionInk: Color { captionWarning ? .orange : Color(.tertiaryLabelColor) }

  var body: some View {
    // Exactly three rows on every tile; the caption row always exists
    // (blank when unused), truncates with ellipsis, full text on hover.
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 4) {
        Text(title.uppercased())
          .font(f(.caption2, .semibold))
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .truncationMode(.tail)
          .help(info ?? "")
        if let info {
          Image(systemName: "info.circle")
            .font(f(.caption2))
            .foregroundStyle(.secondary)
            .accessibilityLabel(info)
            .help(info)
        }
        Spacer(minLength: 4)
        if let alert {
          Image(systemName: "exclamationmark.triangle.fill")
            .font(f(.caption2))
            .foregroundStyle(alertColor)
            .help(alert)
        }
        if let action { action() }
      }
      Text(value)
        .font(f(.body, .semibold))
        .monospacedDigit()
        .foregroundStyle(warning ? .orange : .primary)
        .lineLimit(1)
        .truncationMode(.tail)
      Text(caption ?? " ")
        .font(f(.caption2))
        .foregroundStyle(captionInk)
        .lineLimit(1)
        .truncationMode(.tail)
        .help(caption ?? "")
    }
    .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
    .padding(10)
    .background(
      RoundedRectangle(cornerRadius: 8)
        .fill(Color.primary.opacity(0.04))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 8)
        .stroke(Color.primary.opacity(0.05), lineWidth: 0.5)
    )
  }
}

// MARK: - Dashboard Navigation

final class DashboardNavigation: ObservableObject {
  @Published var selectedTab: Int

  init(selectedTab: Int = DashboardView.initialTab) {
    self.selectedTab = selectedTab
  }
}

// MARK: - Dashboard

struct DashboardView: View {
  // NOT `@Environment(\.uiScale)`: the `.environment` injection in `body`
  // reaches child views only — this view's own environment reads always see
  // the 1.0 default at the hosting root. The step therefore comes from the
  // observed config directly; `config` is `@ObservedObject`, so a zoom pick
  // re-renders this view at the new factor. Children keep the environment.
  private var uiScale: CGFloat { CGFloat(config.config.dashboardScaleFactor) }
  private var f: ScaledFont { ScaledFont(s: uiScale) }
  /// Read here on the root view, not inside the toolbar: a ToolbarItem's own
  /// environment does not reliably reach its content (the `uiScale` trap
  /// above), so the `.sharedBackgroundVisibility` branch in `.toolbar` below
  /// captures this value instead of reading the environment there.
  @Environment(\.colorScheme) private var colorScheme
  /// Tag the dashboard opens on. Named because `AppDelegate.showDashboard`
  /// sizes the window from it: the window has to be at the right height before
  /// the view's `onAppear` could report anything, and by then the view has
  /// already appeared once (inside `NSWindow(contentViewController:)`).
  /// Debug/screenshot hook: Scripts/screenshot.sh sets `dashboard_tab` in
  /// UserDefaults before reloading the UI.
  static var initialTab: Int {
    UserDefaults.standard.object(forKey: "dashboard_tab") as? Int ?? 0
  }

  @ObservedObject var stats: StatsModel
  @ObservedObject var process: SplashProcess
  @ObservedObject var config: ConfigStore
  @ObservedObject var modelStats: ModelStats
  @ObservedObject var bench: BenchmarkEngine
  @ObservedObject var coding: CodingBenchEngine
  @ObservedObject var navigation: DashboardNavigation
  @ObservedObject var callers: CallerMonitor
  /// The scrub instant shared by every chart in the Live tab.
  @State private var hoverDate: Date?
  /// True for a beat after a clipboard write, so the buttons confirm.
  @State private var copiedWhat: String?
  @State private var confirmRestart = false
  @State private var confirmSSDCacheReset = false
  @State private var isPurging = false
  private let client = SplashClient()

  init(
    stats: StatsModel, process: SplashProcess, config: ConfigStore,
    modelStats: ModelStats, bench: BenchmarkEngine, coding: CodingBenchEngine,
    navigation: DashboardNavigation = DashboardNavigation(), callers: CallerMonitor
  ) {
    self.stats = stats
    self.process = process
    self.config = config
    self.modelStats = modelStats
    self.bench = bench
    self.coding = coding
    self.navigation = navigation
    self.callers = callers
  }

  /// Coding bench "Fresh server": wipe the SSD prefix cache, restart the
  /// server, and wait for it to answer again before Harbor starts. True when
  /// the server is running; false on the 600 s timeout or a refusal.
  /// `adapter` replaces the everyday LoRA for this run only (nil = none);
  /// the override lives on the process, and AppDelegate clears it and
  /// restarts the server once the run ends.
  @MainActor
  private func prepareFreshServer(_ adapter: String?) async -> Bool {
    let serving = stats.latest?.instance?.model
    // resetDiskCache refuses (and restarts nothing) on a model mismatch; a run
    // must not then proceed against the warm server as if it were fresh.
    if let serving, serving != config.config.model { return false }
    process.benchLoRAOverrideActive = true
    process.benchLoRAOverride = adapter
    await process.resetDiskCache(serving: serving)
    for _ in 0..<600 {
      // `.running` follows /health; the model may still be loading until ready.
      if process.state == .running, stats.latest?.ready == true { return true }
      try? await Task.sleep(for: .seconds(1))
    }
    // The run never started: hand the server back its normal config now.
    process.benchLoRAOverrideActive = false
    process.benchLoRAOverride = nil
    return false
  }

  var body: some View {
    VStack(spacing: 0) {
      // Each branch builds its view only when selected, so the Logs tab's
      // 2 s refresh stops the moment you switch away.
      switch navigation.selectedTab {
      case 0: live
      case 1: metrics
      case 2:
        StatsView(
          stats: modelStats, bench: bench, config: config, coding: coding,
          prepareFreshServer: prepareFreshServer)
      case 3: LogsView()
      case 4: SettingsView(config: config, process: process, stats: stats, onClose: nil)
      case 5: InfoView(config: config, process: process, stats: stats)
      case 6: ClientsView(monitor: callers, config: config)
      default: InfoView(config: config, process: process, stats: stats)
      }
    }
    // The floor for *every* tab, pinned on the container rather than on each
    // branch: LogsView has no intrinsic height (its content is a scroll view
    // over a list that is briefly empty while the next channel is read), so on
    // the switch the hosting controller recomputed the fitting size from the
    // header + footer alone and shrank the window to ~150 pt, leaving three log
    // rows. One pin here covers all seven tabs.
    //
    // 380, not 560: the window no longer stays at full screen height, so the
    // floor only has to clear the shortest tab (`AppDelegate.tabHeights`).
    // Below this the hosting controller would refuse to shrink further.
    // Weg B: the tray Zoom step scales typography and icons only. Injected
    // here (not per tab) so every child `ScaledFont` reads the same step,
    // and the window geometry, grids and native chrome stay exactly as at
    // 100 %. `config` is an @ObservedObject, so a zoom pick re-renders the
    // whole tree at the new size — re-rasterised text, sharp at every step.
    .environment(\.uiScale, CGFloat(config.config.dashboardScaleFactor))
    .frame(minWidth: 760, minHeight: 380)
    // Per-tab height. Logs keeps its fixed table height; every other tab
    // applies its measured content height (ContentHeightKey), which
    // refires on sub-tab switches and model-count changes, so the window
    // follows the content. A report is applied only to the tab that
    // measured it: one landing after a fast tab switch shrank the new
    // tab to the old tab's height and cut its header.
    // There is deliberately no `onAppear` here: the view has already
    // appeared by the time AppDelegate can name this window, so the
    // opening height is set from `showDashboard` instead.
    .onChange(of: navigation.selectedTab) { _, new in
      if new == 3 { resizeDashboard(new) }
    }
    .onPreferenceChange(ContentHeightKey.self) { report in
      // "-cards" is SettingsView's inner report; it republishes cards + bars.
      guard let report, !report.source.hasSuffix("-cards") else { return }
      let source = report.source
      let owner: Int? = {
        if source.hasPrefix("live") { return 0 }
        if source.hasPrefix("metrics") { return 1 }
        if source.hasPrefix("stats") { return 2 }
        if source.hasPrefix("settings") { return 4 }
        if source.hasPrefix("info") { return 5 }
        if source.hasPrefix("clients") { return 6 }
        return nil
      }()
      guard owner == navigation.selectedTab else {
        SplashLog.shared.log(
          "content-report dropped stale source=\(report.source) tab=\(navigation.selectedTab)")
        return
      }
      resizeToContent(report.height)
    }
    // (was: .toolbar(.visible, for: .windowToolbar) — AppKit then forces the
    // titlebar-title "Splash" into the bar and lays the principal item out
    // right of it: the pill sat ~90 pt right of center at 100 % width.)
    .toolbar {
      ToolbarItem(placement: .principal) {
        // 600, not 530: seven segments need room for "Statistics" and
        // "Settings" without truncation. Clients uses index 6 but is shown
        // after Logs, so every existing tab index keeps its old value.
        FixedSegmented(
          width: 600,
          titles: ["Live", "Metrics", "Statistics", "Logs", "Clients", "Settings", "Info"],
          values: [0, 1, 2, 3, 6, 4, 5], selection: $navigation.selectedTab,
          scale: uiScale, bold: true, selectedBezel: true,
          identifiers: [
            "main.tab.live", "main.tab.metrics", "main.tab.statistics", "main.tab.logs",
            "main.tab.clients", "main.tab.settings", "main.tab.info",
          ]
        )
        // Dark mode drops the system glass (see `.sharedBackgroundVisibility`
        // below) and draws the pill itself: `surface-card` navy fill with a
        // hairline stroke. Both colours are `.clear` in light, so light keeps
        // exactly the system look it has today.
        .background(Capsule().fill(Color(nsColor: Surfaces.pillBackground)))
        .overlay(Capsule().strokeBorder(Color(nsColor: Surfaces.pillHairline), lineWidth: 1))
        // The pill rides the zoom step like every other control. `scale:` is
        // passed explicitly rather than left to `.environment(\\.uiScale)`:
        // a ToolbarItem's environment does not reliably reach the
        // representable's own environment reads - that partial leak once let
        // the font grow without the width and truncated "Statistics". With
        // the step explicit, font and pinned width always scale together,
        // and the window grows with the pill (600·step fits inside 880·step).
        // `.id`: the toolbar caches the principal item's fitting size. An
        // in-place width change re-measures the NSView but not the toolbar
        // slot - stepping down left the pill holding the previous step's
        // width until a click dirtied the bar. Re-creating on a step change
        // runs makeNSView at the new font and forces a toolbar re-measure,
        // same as the level filter. Selection lives in `navigation`.
        .fixedSize()
        .id(uiScale)
      }
      // macOS 26 (API: `ToolbarContent.sharedBackgroundVisibility`, macOS
      // 26.0+): dark hides the shared glass background the toolbar gives the
      // item and puts it in its own grouping, so the navy Capsule inside is
      // the pill and nothing else paints behind it. Light keeps `.automatic`
      // - the system glass pill around all seven tabs, exactly as before the
      // navy toolbar branch; `.hidden` there stripped the bar of its container
      // and left only the selected segment.
      .sharedBackgroundVisibility(colorScheme == .dark ? .hidden : .automatic)
    }
  }

  /// Ask `AppDelegate` to fit the window to the active tab's height.
  ///
  /// Two things in here are load-bearing, both from the window collapsing to
  /// 432 pt (= the 380 floor below plus the 52 pt toolbar) when switching from
  /// a tab that is already full height:
  ///
  /// - `MainActor.assumeIsolated`, because SwiftUI's `onChange` action is not
  ///   actor-isolated while `AppDelegate` is `@MainActor`, and both already run
  ///   on the main thread — the hop would be a lie about where we are.
  /// - The `async` hop. Read the frame in the same turn as the tab change and
  ///   it is still the *old* tab's correct height, so `resizeDashboard`
  ///   computed a delta of ~0 and returned without doing anything; `LogsView`
  ///   then laid out over a briefly empty list, `contentMinSize` dropped, and
  ///   AppKit clamped the window down to the floor with nothing left to
  ///   correct it. Coming back from a shorter tab masked it, because there the
  ///   delta is real and the explicit `setFrame` lands after the clamp.
  private func resizeDashboard(_ tab: Int) {
    DispatchQueue.main.async {
      MainActor.assumeIsolated {
        (NSApp.delegate as? AppDelegate)?.resizeDashboard(forTab: tab)
      }
    }
  }

  /// Fit the window to measured tab content (see ContentHeightKey). Same
  /// main-thread hop as above, for the same reason.
  private func resizeToContent(_ height: CGFloat) {
    let tab = navigation.selectedTab
    DispatchQueue.main.async {
      MainActor.assumeIsolated {
        (NSApp.delegate as? AppDelegate)?.resizeDashboardToContent(height, tab: tab)
      }
    }
  }

  /// Controls that used to require leaving this window for the menu bar.
  /// Restarting from here is a real action on a real process, so it keeps the
  /// same confirm-if-a-model-swap guard the menu has — one guard, two doors,
  /// rather than a second, lazier one.
  private var actionBar: some View {
    HStack(spacing: 8) {
      Button {
        guard !process.isBusy else { return }
        if case .running = process.state { process.stop() } else { process.start() }
      } label: {
        Label(isRunning ? "Stop" : "Start", systemImage: isRunning ? "stop.fill" : "play.fill")
          .font(f(size: 11))
      }
      .zoomButton()
      .accessibilityIdentifier("live.start-stop")
      .disabled(process.isBusy)
      Button {
        confirmRestart = true
      } label: {
        Label("Restart", systemImage: "arrow.clockwise")
          .font(f(size: 11))
      }
      .zoomButton()
      .disabled(process.isBusy)
      Divider().frame(height: 18 * uiScale)
      Button {
        copy("endpoint", process.endpointURL)
      } label: {
        Label(
          copiedWhat == "endpoint" ? "Copied" : process.endpointURL,
          systemImage: copiedWhat == "endpoint" ? "checkmark" : "link"
        )
        .font(f(size: 11))
        .lineLimit(1)
      }
      .zoomButton()
      .help("Copy the OpenAI-compatible base URL")
      Button {
        copy("curl", process.curlSnippet(serving: stats.latest?.instance?.model))
      } label: {
        Label(
          copiedWhat == "curl" ? "Copied" : "curl",
          systemImage: copiedWhat == "curl" ? "checkmark" : "terminal"
        )
        .font(f(size: 11))
      }
      .zoomButton()
      .help("Copy a runnable chat-completion request")
      Button {
        if let url = URL(string: "http://127.0.0.1:\(config.config.port)/") {
          NSWorkspace.shared.open(url)
        }
      } label: {
        Label("WebUI", systemImage: "safari")
          .font(f(size: 11))
      }
      .zoomButton()
      .disabled(!stats.webUIAvailable)
      .help("Open the server's own web interface")
      Spacer()
    }
    // Vector chrome on the action buttons (set per button, not on the
    // stack — the confirmationDialog below must keep its native style):
    // the bordered bezel AppKit draws is fixed at three system sizes, so it
    // stays stubby next to step-scaled labels. ZoomButtonStyle draws the
    // same shapes in SwiftUI, so they follow the step and stay vector-sharp.
    .confirmationDialog("Hard restart the server?", isPresented: $confirmRestart) {
      Button("Restart") {
        Task { await process.hardRestart(serving: stats.latest?.instance?.model) }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      // Says which model goes away and which arrives, because that is the
      // part with consequences: cached prefixes are dropped and the
      // configured model replaces whatever is serving.
      if let other = StatsModel.modelMismatch(
        configured: config.config.model,
        serving: stats.latest?.instance?.model)
      {
        Text(
          "Restarting stops \(ModelCatalog.displayName(for: other)) and starts "
            + "\(ModelCatalog.displayName(for: config.config.model)). "
            + "Cached prefixes are discarded, so the next request pays a cold prefill.")
      } else {
        Text("Cached prefixes are discarded, so the next request pays a cold prefill.")
      }
      if stats.hasActiveRequests {
        Text("Requests are in flight; restarting will interrupt them.")
          .foregroundStyle(.orange)
      }
    }
  }

  private var isRunning: Bool {
    if case .running = process.state { return true }
    return false
  }

  private func copy(_ what: String, _ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    SplashLog.shared.log("dashboard_copy what=\(what) bytes=\(text.count)")
    copiedWhat = what
    Task {
      try? await Task.sleep(for: .seconds(1.5))
      if copiedWhat == what { copiedWhat = nil }
    }
  }

  private func purgeMemory() {
    guard !isPurging, isRunning else { return }
    isPurging = true
    let port = config.config.port
    Task {
      do {
        _ = try await client.releaseMemory(port: port)
        await MainActor.run { isPurging = false }
      } catch {
        await MainActor.run { isPurging = false }
      }
    }
  }

  private var live: some View {
    ScrollView {
      VStack(spacing: 16) {
        VStack(alignment: .leading, spacing: 10) {
          header
          actionBar
        }

        Divider()

        hero
        grid
        Text(
          "Polling 127.0.0.1:\(String(config.config.port))/status every \(Int(config.config.pollIntervalSec)) s \u{b7} tok/s = sustained \u{b7} batch peak swings with draft acceptance \u{b7} percentiles = engine rolling window"
        )
        .font(f(.caption2))
        .foregroundStyle(.tertiary)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(16)
      .reportContentHeight("live")
    }
    .frame(minWidth: 760)
  }

  private var metrics: some View {
    ScrollView {
      VStack(spacing: 14) {
        metricsHeader

        Divider()

        charts

        HStack(spacing: 6) {
          Image(systemName: "info.circle")
            .foregroundStyle(.tertiary)
          Text(
            "Drag horizontally on any chart to inspect synchronized values across all four series"
          )
          .font(f(.caption2))
          .foregroundStyle(.tertiary)

          if let d = hoverDate {
            Spacer()
            Text("Scrubbing \(Stamp.clock.string(from: d))")
              .font(f(.caption2, nil).monospaced())
              .foregroundStyle(.secondary)
            Button("Clear") { hoverDate = nil }
              .buttonStyle(.link)
              .font(f(.caption2))
          }
        }
        .padding(.top, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(16)
      .reportContentHeight("metrics")
    }
    .frame(minWidth: 760)
  }

  private var metricsHeader: some View {
    let model = stats.latest?.instance?.model ?? config.config.model
    return VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 8) {
        Text("Metrics")
          .font(f(.title3, .semibold))
        statusChip
        Spacer()
        HStack(spacing: 8) {
          Text("Window:")
            .font(f(.subheadline, .medium))
            .foregroundStyle(.secondary)
          FixedSegmented(
            width: 210, titles: ["15 min", "30 min", "1 h"], values: [15, 30, 60],
            selection: $config.config.windowMinutes
          )
          .fixedSize()
        }
      }
      Text("Rolling engine time series \u{b7} \(ModelCatalog.displayName(for: model))")
        .font(f(.caption))
        .foregroundStyle(.secondary)
      metricsOptionChips
    }
  }

  /// The options the running server was started with (DESIGN.md § 2.4 "Metrics
  /// header"): what the charts' numbers were produced under, never a saved
  /// value that is not running yet. No server, no row.
  @ViewBuilder
  private var metricsOptionChips: some View {
    let options = RunningOptions(args: process.launchedArgs ?? process.adoptedArgs)
    if process.state == .running, let options {
      MetricsOptionChips(
        chips: options.chips(
          powerName: stats.powerMode.map(PowerMode.name), thermal: stats.latest?.thermalState),
        gpuHelp: gpuShareHelp(share: Int(options.gpu) ?? config.config.gpuShare),
        heatHelp: thermalHelp, adapterHelp: runningAdapterPath)
    }
  }

  /// The four charts, bound to one scrub instant.
  /// Rows 1 & 2 span full width for time-series throughput/latency resolution.
  /// Row 3 places Memory and KV cache side-by-side for direct resource comparison.
  private var charts: some View {
    VStack(spacing: 12) {
      let window = TimeInterval(config.config.windowMinutes * 60)
      SeriesChart(
        title: "Decode throughput", unit: "tok/s",
        samples: stats.samples, markers: stats.markers,
        // Primary line is the sustained rate — the figure comparable to
        // the server's own per-request log line. Was bars of the
        // per-batch reading, which is not a rate: its spread comes from
        // speculative-draft acceptance, measured 36.7 to 323.7 tok/s on
        // one model inside a single request.
        value: { $0.sustainedTps }, color: decodeColor,
        primaryName: "sustained",
        hoverDate: $hoverDate,
        // Overlay keeps the batch reading visible, because a collapse in
        // draft acceptance is a real upstream fault worth spotting.
        extras: [
          SeriesChart.Extra(
            name: "batch peak", color: .orange,
            value: { $0.decodeTps })
        ],
        yMinFloor: 50.0,
        window: window,
        mode: .bars
      )
      SeriesChart(
        title: "Prefill throughput", unit: "tok/s",
        samples: stats.samples, markers: stats.markers,
        value: { $0.prefillTps }, color: .purple,
        primaryName: "sustained",
        hoverDate: $hoverDate,
        extras: [
          SeriesChart.Extra(
            name: "batch peak", color: .pink,
            value: { $0.prefillBatchTps })
        ],
        yMinFloor: 100.0,
        window: window,
        mode: .bars
      )
      HStack(spacing: 12) {
        SeriesChart(
          title: "Hardware load", unit: "%",
          samples: stats.samples, markers: stats.markers,
          value: { $0.gpuUtilization }, color: .blue,
          primaryName: "GPU",
          hoverDate: $hoverDate,
          extras: [
            SeriesChart.Extra(
              name: "ANE", color: .purple,
              value: { $0.aneUtilization })
          ],
          yMax: 100,
          desiredTicks: 3,
          window: window
        )
        SeriesChart(
          title: "KV context cache", unit: "K tokens",
          samples: stats.samples, markers: stats.markers,
          value: { $0.kvActiveTokens.map { Double($0) / 1000.0 } }, color: .teal,
          primaryName: "active",
          hoverDate: $hoverDate,
          extras: [
            SeriesChart.Extra(
              name: "pool", color: .indigo,
              value: { $0.kvPoolTokens.map { Double($0) / 1000.0 } })
          ],
          yMinFloor: 32.0,
          desiredTicks: 3,
          window: window,
          thresholdLines: contextCeilingLines,
          scrubSuffix: { val in
            guard let v = val, let cap = stats.contextCap, cap > 0 else { return "" }
            let pct = (v * 1000.0) / Double(cap) * 100.0
            return String(format: " (%.0f%%)", pct)
          }
        )
      }
    }
  }

  private var contextCeilingLines: [SeriesChart.ThresholdLine] {
    guard let maxTok = stats.contextCap, maxTok > 0 else { return [] }
    let capK = Double(maxTok) / 1000.0
    let capLabel = String(format: "cap %.0fK", Double(maxTok) / 1024.0)

    return [
      SeriesChart.ThresholdLine(
        value: capK,
        label: capLabel,
        color: Color.secondary.opacity(0.75),
        position: .bottom,
        alignment: .leading,
        pinsMax: capK <= 280.0
      )
    ]
  }

  /// Compact age for a held reading: seconds while that is meaningful, then
  /// minutes. A held hero value that never admits it is minutes old is the
  /// same defect as a stale average.
  private static func ageLabel(_ t: TimeInterval) -> String {
    t < 90 ? "\(max(0, Int(t.rounded())))s ago" : "\(max(1, Int((t / 60).rounded())))m ago"
  }

  private var availableModels: [String] {
    var ids = ModelCatalog.sortedByDisplayName(ModelCatalog.selectable())
    let current = config.config.model
    if !ids.contains(current) {
      ids.insert(current, at: 0)
    }
    return ids
  }

  private func selectModel(_ id: String) {
    if id == config.config.model { return }
    let serving = stats.latest?.instance?.model
    guard confirmModelSwitch(to: id, config: config, stats: stats, serving: serving) else { return }
    config.setModel(id)
  }

  private var modelSelector: some View {
    let currentId = stats.latest?.instance?.model ?? config.config.model
    let shortName = (currentId as NSString).lastPathComponent
    let labelText = modelStatusText(modelName: shortName)

    return Menu {
      Section("Installed Models") {
        ForEach(availableModels, id: \.self) { id in
          Button {
            selectModel(id)
          } label: {
            if id == currentId {
              Label(ModelCatalog.displayName(for: id), systemImage: "checkmark")
            } else {
              Text(ModelCatalog.displayName(for: id))
            }
          }
        }
      }
      Divider()
      Button {
        UserDefaults.standard.set(
          SettingsView.SettingsSubTab.model.rawValue, forKey: SettingsView.subTabDefaultsKey)
        navigation.selectedTab = 4
      } label: {
        Label("Use Model ID…", systemImage: "character.cursor.ibeam")
      }
      Button {
        NSWorkspace.shared.open(ModelCatalog.modelsRoot)
      } label: {
        Label("Reveal Models in Finder", systemImage: "folder")
      }
      Button {
        navigation.selectedTab = 4
      } label: {
        Label("Configure in Settings…", systemImage: "gearshape")
      }
    } label: {
      Text(labelText)
        .font(f(.title3, .semibold))
        .foregroundStyle(.primary)
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.visible)
    .fixedSize()
  }

  private var modelCopyButton: some View {
    let currentId = stats.latest?.instance?.model ?? config.config.model
    let isCopied = copiedWhat == "model"
    return Button {
      copy("model", currentId)
    } label: {
      Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
        .font(f(.caption))
        .foregroundStyle(isCopied ? .green : .secondary)
        .frame(width: 18, height: 18)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(isCopied ? "Copied!" : "Copy model ID: \(currentId)")
  }

  private var header: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        modelSelector
        modelCopyButton
        statusChip
        if process.isBusy {
          ProgressView()
            .controlSize(.small)
            .tint(.orange)
        }
        Spacer()
      }

      // Line 2: every fact except engine status, as neutral labelled chips
      // (DESIGN.md § 2.4 "Live header").
      HeaderChips(
        chips: headerChips,
        gpuHelp: gpuShareHelp,
        heatHelp: thermalHelp,
        adapterHelp: adapterHelp
      )

      // The title above is the *serving* model; the tray starts the
      // *configured* one. When they differ, the next tray-started server
      // will be a different model, so it is rendered on its own line under the model name.
      if let other = StatsModel.modelMismatch(
        configured: config.config.model,
        serving: stats.latest?.instance?.model)
      {
        HStack(spacing: 6) {
          Image(systemName: "exclamationmark.triangle.fill")
            .font(f(.caption2))
          Text(
            "Tray will start \((config.config.model as NSString).lastPathComponent), not \((other as NSString).lastPathComponent)"
          )
          .font(f(.caption))
        }
        .foregroundStyle(.orange)
        .padding(.horizontal, 8 * uiScale)
        .padding(.vertical, 3 * uiScale)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
        .help(
          "The configured model and the serving model differ. A tray-started server will replace the running one."
        )
      }
    }
  }

  /// The `--lora` path of the running server. When neither the launched nor
  /// the adopted command line survived, the saved adapter stands in for it,
  /// so an adopted server never shows a false "after restart" warning.
  private var runningAdapterPath: String? {
    guard let args = process.launchedArgs ?? process.adoptedArgs else {
      return ServerArguments.flagValue("--lora", in: process.launchArgs)
    }
    return ServerArguments.flagValue("--lora", in: args)
  }

  private var savedAdapterPath: String? {
    ServerArguments.flagValue("--lora", in: process.launchArgs)
  }

  private var headerChips: [HeaderChip] {
    HeaderChip.chips(
      isRunning: process.state == .running,
      runningAdapter: runningAdapterPath,
      savedAdapter: savedAdapterPath,
      gpuShare: config.config.gpuShare,
      powerName: stats.powerMode.map(PowerMode.name),
      thermal: stats.latest?.thermalState,
      deviceName: stats.latest?.memoryPlan?.device?.deviceName,
      completed: stats.latest?.requests?.completed,
      timedOut: stats.latest?.requests?.timedOut)
  }

  /// The GPU chip keeps the old pill's help: share, this run's pauses, and
  /// the flag that sets it.
  private var gpuShareHelp: String { gpuShareHelp(share: config.config.gpuShare) }

  /// The Live chip shows the configured share, the Metrics chip the one the
  /// running server was started with, so each help names its own.
  private func gpuShareHelp(share: Int) -> String {
    "GPU share \(share) %"
      + (stats.latest?.gpuShare?.pausedMs.map {
        " · \(String(format: "%.1f", $0 / 1000)) s paused this run"
      } ?? "")
      + " · --gpu-share \(share) (splash 1.8.1+)"
  }

  /// The heat chip keeps the old pill's help.
  private var thermalHelp: String? {
    guard let thermal = stats.latest?.thermalState, !thermal.isEmpty else { return nil }
    return "Thermal state: \(thermal.capitalized). GPU/CPU throttling may occur."
  }

  /// The adapter chip shows the name; its help carries the full path.
  private var adapterHelp: String? {
    process.state == .running ? (runningAdapterPath ?? savedAdapterPath) : savedAdapterPath
  }

  /// Engine status, from `StatsModel.agentStatus`. Falls back to our own
  /// lifecycle while the server is down (there is no `/status` to read).
  private var statusChip: some View {
    let resolved: AgentStatus
    switch process.state {
    case .stopped: resolved = .stopped
    case .starting, .restarting: resolved = .starting
    case .running: resolved = stats.agentStatus ?? .starting
    case .failed: resolved = .error
    }
    let base = chip(resolved.displayName, color(for: resolved.severity))
    if let detail = stats.agentStatusDetail {
      return AnyView(base.help(detail))
    }
    return AnyView(base)
  }

  private func color(for severity: AgentStatus.Severity) -> Color {
    switch severity {
    case .ok: return .green
    case .busy: return .blue
    case .warn: return .orange
    case .bad: return .red
    }
  }

  /// "Qwen 3.6 35B A3B (12m)" — model and uptime only. The status word lives
  /// in `statusChip`, so it is not repeated here.
  private func modelStatusText(modelName: String) -> String {
    guard let duration = process.startupDuration else { return modelName }
    let durationStr =
      duration >= 60
      ? String(format: "%.1fm", duration / 60)
      : String(format: "%.0fs", duration)
    return "\(modelName) (\(durationStr))"
  }

  private func chip(_ text: String, _ color: Color) -> some View {
    Text(text)
      .font(f(.caption, .medium))
      // Padding rides the step: a fixed 8×3 pill around a 2× caption reads
      // as a shrunken badge next to it. The Capsule itself is a SwiftUI
      // shape, so it draws sharp at every step.
      .padding(.horizontal, 8 * uiScale)
      .padding(.vertical, 3 * uiScale)
      .background(color.opacity(0.15), in: Capsule())
      .foregroundStyle(color)
  }

  private var powerColor: Color {
    switch stats.powerMode {
    case 1: return .green  // Efficiency (Low Power)
    case 2: return .orange  // Performance (Amber)
    default: return .blue  // Auto / Standard (Blue)
    }
  }

  /// Accent color for decode throughput and power mode (Auto -> Blue, Performance -> Amber).
  private var decodeColor: Color {
    powerColor
  }

  /// The hero number is the sustained rate, so the caption says which
  /// evidence backs it: this step's draft acceptance — the only visible cause
  /// of the per-batch rate spread (without it a 9x swing between two adjacent
  /// readings looks like a broken counter rather than speculative decoding
  /// having a bad round) — or, failing that, the last batch rate. Kept short
  /// on purpose: the tile truncates, and a clipped acceptance ratio tells you
  /// less than the batch rate does.
  private var decodeCaption: String {
    guard let b = stats.latestDecodeBatch else { return "sustained \u{b7} no batch yet" }
    if let drafted = b.draftedTokens, drafted > 0 {
      return "sustained \u{b7} step \(b.acceptedDraftTokens ?? 0)/\(drafted) accepted"
    }
    if let rate = b.tokensPerSecond {
      return String(format: "sustained \u{b7} step %.0f tok/s", rate)
    }
    return "sustained \u{b7} no batch yet"
  }

  private var hero: some View {
    HStack(spacing: 14) {
      HeroPanel(
        title: "Decode",
        value: fmt(stats.displayTps, "%.1f"),
        unit: "tok/s",
        accent: decodeColor,
        caption: decodeCaption
      )
      let prefillProg = stats.activePrefillProgress
      HeroPanel(
        title: "Prefill",
        value: fmt(stats.latestPrefillTps, "%.0f"),
        unit: "tok/s",
        accent: .purple,
        // The value is a windowed rate (Δ tokens ÷ Δ wall between polls),
        // held from the last prefill that actually ran. When an active
        // request is prefilling, show live token progress.
        caption: prefillProg.map {
          "prefilling \(fmtTok($0.processed)) / \(fmtTok($0.total)) (\($0.percentText))"
        }
          ?? (stats.latestPrefillTpsAge.map { "last prefill \(Self.ageLabel($0))" }
            ?? "no prefill measured yet"),
        icon: prefillProg != nil
          ? {
            AnyView(
              ProgressView(value: prefillProg!.fraction)
                .progressViewStyle(.linear)
                .frame(width: 44)
                .tint(.purple)
            )
          } : nil
      )
      memoryHero
      let cache = stats.latest?.cache
      let hitRate = cache?.hitRate.map { $0 * 100 }
      HeroPanel(
        title: "Cache hit rate",
        value: fmt(hitRate, "%.1f"),
        unit: "%",
        accent: (hitRate ?? 0) >= 80 ? .mint : .teal,
        caption: cache.map { "\($0.hits ?? 0) hits · \(fmtTok($0.reusedTokens)) reused" }
          ?? "prefix & state reuse"
      )
    }
  }

  private var memoryHero: some View {
    let released = stats.weightsReleased
    let g = stats.latest?.memoryActual?.currentBytes.map { Double($0) / 1_073_741_824 }
    let budget = stats.latest?.memoryGovernor?.limitBytes.map { Double($0) / 1_073_741_824 }
    // A released engine is not a small engine. Reporting the percentage
    // anyway is how "1.2 GiB · 2% of 51 GiB budget" happened: true of the
    // bytes resident, false as a statement about the model.
    let pct = released ? nil : g.flatMap { x in budget.flatMap { b in b > 0 ? x / b * 100 : nil } }
    let pm = stats.latest?.memoryPressure
    // The hero is pressure's prominent home: the Decode & request tile became
    // the Neural Engine tile (issue #3), so the state reads here now. nil =
    // pre-1.3.0 or unanswered: keep the old text, never a fake "ok".
    let pressureText = pm.map { "· pressure \($0)" } ?? "budget · Metal"
    let accent: Color
    if pm == "critical" {
      accent = .red
    } else if let p = pct, p >= 95 {
      accent = .red
    } else if let p = pct, p >= 85 {
      accent = .orange
    } else {
      accent = .teal
    }
    var icon: (() -> AnyView)? = nil
    if pm == "critical" || pm == "warning" {
      icon = {
        AnyView(
          Image(systemName: "exclamationmark.triangle.fill")
            .font(f(.caption))
            .foregroundStyle(pm == "critical" ? Color.red : Color.orange)
            .help(
              pm == "critical"
                ? "Engine is at its --max-memory budget — expect evictions; sustained critical risks an OOM kill. Close other apps or raise --max-memory."
                : "Engine is approaching its --max-memory budget — file cache and KV pages may be evicted or lazily unmapped."
            )
        )
      }
    }
    return HeroPanel(
      title: "Memory",
      value: g.map { String(format: "%.1f", $0) } ?? "-",
      unit: "GiB",
      accent: accent,
      caption: released
        ? "weights released · on demand"
        : "\(pct.map { String(format: "%.0f", $0) } ?? "-")% of \(budget.map { String(format: "%.0f", $0) } ?? "-") GiB \(pressureText)",
      icon: icon
    )
  }

  private var grid: some View {
    let s = stats.latest
    // Four columns: the four groups (Cache, Engine, Host, Decode) form four
    // equal cards side-by-side in a balanced row, leaving no orphaned cards.
    let cols = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)
    let kv = kvPoolCaption(
      pool: stats.kvPoolTokens, capacity: stats.kvCapacityTokens,
      ctxCap: stats.contextCap, ctxNative: stats.contextNative)
    return LazyVGrid(columns: cols, spacing: 14) {
      tileGroup("Cache & KV pool") {
        Tile(
          title: "KV pool",
          info:
            "Conversation tokens held in memory, ready to use at once. The limit is what fits in the memory budget; one request can use at most its context window.",
          value: stats.kvPoolTokens.map { String(format: "%.1fK", Double($0) / 1000) } ?? "—",
          caption: kv.text,
          captionWarning: kv.warning)
        // KV CACHE was removed here. It was not a second fact but a
        // decomposition of MEMORY IN USE: fixed runtime 18.00 + KV 3.81
        // + state 10.19 = 32.00 GiB, exactly the card it duplicated.
        // KV is bounded by the context cap, and that bound is already on
        // screen as a percentage in KV POOL, so the byte figure carried
        // no threshold to act on. State is bounded by nothing, so FILE
        // CACHE below stays: it is the only view of an unbounded number.
        // The DTO mapping is kept and still tested - this is a display
        // decision, not a schema one.
        Tile(
          title: "State cache",
          info:
            "Saved points in conversations that the model can continue from, held in memory. Evicted: points removed from memory to make room.",
          value: fmt(s?.state?.residentBytes.map { Double($0) / 1_073_741_824 }, "%.1f") + " GiB",
          caption: "\(s?.state?.evictions.map(String.init) ?? "0") evicted")
        Tile(
          title: "Tokens reused",
          info:
            "Prompt tokens taken from the cache instead of computed again since the server started. Higher is better. SSD: how many of them came from the SSD cache.",
          value: s?.cache?.reusedTokens.map { fmtTok($0) + " tok" } ?? "—",
          caption: s?.cache.map { c in
            var parts = [
              c.tokenHitRate.map { String(format: "%.1f%% prompt", $0 * 100) }
                ?? "\(c.hits ?? 0) prefix hits"
            ]
            if let disk = c.reusedDiskTokens, disk > 0 {
              parts.append("\(fmtTok(disk)) SSD")
            }
            return parts.joined(separator: " · ")
          } ?? "prompt tokens saved")
        // The SSD tier. `used_bytes` is the tier's whole quota use — the
        // quota is shared by states and KV, so it already includes the KV
        // that `kv_bytes` reports; summing the two is how this tile read
        // 132.7% of a 16 GiB quota the server never exceeded. Saturation
        // needs the quota as the denominator, and the refusals are what
        // say whether it is idle or full.
        //
        // The reset action is only offered while the tier is actually
        // enabled: a disabled tier has no files to wipe.
        let ssdReset: (() -> AnyView)? =
          (s?.disk?.capacityBytes ?? 0) > 0
          ? {
            AnyView(
              GhostIconButton(
                symbol: "arrow.counterclockwise", font: f,
                help: "Reset the SSD cache: delete the on-disk tier and restart the server",
                disabled: process.isBusy
              ) {
                confirmSSDCacheReset = true
              }
              .confirmationDialog("Reset the SSD cache?", isPresented: $confirmSSDCacheReset) {
                Button("Reset", role: .destructive) {
                  Task { await process.resetDiskCache(serving: stats.latest?.instance?.model) }
                }
                Button("Cancel", role: .cancel) {}
              } message: {
                Text(
                  "Deletes the on-disk SSD cache and restarts the server. "
                    + "Warm conversation prefixes are dropped, so the next "
                    + "long-context request prefills from scratch.")
              }
            )
          }
          : nil
        Tile(
          title: "SSD cache",
          info:
            "Processed conversation text kept on the SSD, so it can be loaded instead of computed again. Full is normal: the least useful data is deleted to make room. Refused: data that was not saved because nothing could be deleted. It may need computing again later.",
          value: s?.disk.map { d in
            fmtGiB(d.usedBytes ?? 0) + " / " + fmtGiB(d.capacityBytes) + " GiB"
          } ?? "—",
          warning: s?.disk?.isWarning ?? false,
          caption: s?.disk.map { d in
            if let off = d.offReason, !off.isEmpty { return "off: \(off)" }
            let sat =
              d.saturation.map {
                $0 >= 0.99
                  ? "Full, replacing old data" : String(format: "%.1f%% used", $0 * 100)
              } ?? "—"
            let refused =
              (d.kvDemotionsRefused ?? 0) > 0
              ? " · \(d.kvDemotionsRefused!) refused" : ""
            return sat + refused
          } ?? "no disk tier reported",
          action: ssdReset)
      }
      tileGroup("Engine memory") {
        // Memory release is a maintenance action on the weights tile, not a
        // restart: the server stays up and the prefix cache is preserved.
        // Same ghost icon as the SSD tier reset, without its confirmation —
        // this action is reversible by the next request (weights restore).
        let weightRelease: (() -> AnyView)? =
          isRunning
          ? {
            AnyView(
              GhostIconButton(
                symbol: "arrow.counterclockwise", font: f,
                help:
                  "Free model memory: unwire weights from RAM without restarting. "
                  + "Prefix cache is kept; the next prompt restores weights.",
                disabled: stats.weightsReleased || isPurging || process.isBusy
              ) {
                purgeMemory()
              }
            )
          }
          : nil
        Tile(
          title: "Model weights",
          value: fmtGiB(s?.memoryPlan?.model?.memory?.totalWeightsBytes) + " GiB",
          caption: stats.weightsReleased
            ? "weights released · prefix cache kept"
            : "target+draft+vision, fixed",
          action: weightRelease)
        Tile(
          title: "KV cache",
          value: fmtGiB(s?.kv?.residentBackingBytes) + " GiB",
          caption: s?.kv?.pagesResident.map { "\($0) allocated pages" } ?? "GPU allocation")
        let budget = s?.memoryGovernor?.limitBytes
        Tile(
          title: "Engine budget",
          value: fmtGiB(budget) + " GiB",
          warning: (s?.memoryGovernor?.growthAllowed ?? true) == false,
          caption: s.flatMap { st -> String? in
            guard let b = st.memoryActual?.currentBytes,
              let l = st.memoryGovernor?.limitBytes, l > 0
            else { return nil }
            // Same rule as the hero: never express a released
            // engine's byte count as a share of the budget.
            if stats.weightsReleased { return "weights released · on demand" }
            return String(
              format: "%.0f%% used · headroom %@ GiB",
              Double(b) / Double(l) * 100,
              fmtGiB(st.memoryGovernor?.headroomBytes))
          } ?? "--max-memory")
        if let win = s?.kv?.window {
          if let slimBytes = win.slimBytes {
            Tile(
              title: "KV window",
              value: fmtGiB(slimBytes) + " GiB slim",
              warning: (win.refusedStates ?? 0) > 0,
              caption: {
                let slim = win.slimPages ?? 0
                let full = win.fullPages ?? 0
                let trimmed = win.trimmedPages ?? 0
                return "\(trimmed) trimmed · \(slim) slim / \(full) full pages"
              }())
          } else {
            Tile(
              title: "KV window",
              value: win.windowUnits.map { "\($0) units" }
                ?? win.windowPages.map { "\($0) pages" } ?? "—",
              warning: (win.refusedStates ?? 0) > 0,
              caption: {
                var parts = [
                  "\(win.windowPages ?? 0) window",
                  "\(win.pinnedBlocks ?? 0) pinned",
                ]
                if let r = win.refusedStates, r > 0 {
                  parts.append("\(r) refused")
                } else if let u = win.upgrades, u > 0 {
                  parts.append("\(u) upgrades")
                }
                return parts.joined(separator: " · ")
              }())
          }
        } else {
          Tile(
            title: "KV reclaimable",
            value: s?.kv?.reclaimableBytes.map { fmtGiB($0) + " GiB" } ?? "—",
            caption: "KV memory the engine could hand back")
        }
      }
      tileGroup("Host system memory") {
        Tile(
          title: "Physical RAM",
          value: fmtGiB(s?.memoryPlan?.device?.physicalMemoryBytes) + " GiB",
          caption: s?.memoryPlan?.device?.deviceName ?? "—")
        Tile(
          title: "System in use",
          value: fmtGiB(
            s.flatMap { st in
              st.memoryPlan?.device?.physicalMemoryBytes
                .flatMap { p in st.memoryGovernor?.hostAvailableBytes.map { p - $0 } }
            }) + " GiB",
          caption: "physical − host available")
        Tile(
          title: "Host available", value: fmtGiB(s?.memoryGovernor?.hostAvailableBytes) + " GiB",
          caption: "OS free+cache, outside engine")
        Tile(
          title: "Other apps",
          value: fmtGiB(
            s.flatMap { st -> UInt64? in
              guard st.memoryGovernor?.hostMeasurementValid == true,
                let p = st.memoryPlan?.device?.physicalMemoryBytes,
                let o = st.memoryGovernor?.observedResidentBytes,
                let a = st.memoryGovernor?.hostAvailableBytes,
                a <= p, o <= p - a
              else { return nil }
              return p - o - a
            }) + " GiB",
          // A residual, and stated as one: it absorbs whatever splash
          // is not currently holding, so right after a cold start it
          // reads high. That is why it is a tile and not a chart line.
          caption: "residual · overstates when cold")
      }
      tileGroup("Decode & request") {
        Tile(
          title: "Prefill (TTFT)",
          value: fmt(s?.metrics?.ttftMs?.p50.map { $0 / 1000 }, "%.1f") + " s",
          caption:
            "p95 \(fmt(s?.metrics?.ttftMs?.p95.map { $0 / 1000 }, "%.1f")) s · n=\(s?.metrics?.ttftMs?.samples.map(String.init) ?? "-")"
        )
        Tile(
          title: "Stream latency", value: fmt(s?.metrics?.itlMs?.p50, "%.0f") + " ms",
          caption: "p95 \(fmt(s?.metrics?.itlMs?.p95, "%.0f")) ms inter-token")
        Tile(
          title: "Draft acceptance",
          value: fmt(s?.metrics?.draftAcceptanceRate.map { $0 * 100 }, "%.0f", suffix: "%"),
          caption: "spec-decode accepts")
        // Neural Engine FFN split (splash 1.3.0+): state as the value,
        // share + reruns as the caption. Takes the Memory pressure slot —
        // that signal already lives, more prominently, in the Memory hero's
        // accent + caption. `reason` is free text and is never rendered.
        let aneState = s?.aneFfn?.state
        Tile(
          title: "Neural Engine",
          value: aneState ?? "—",
          warning: aneState == "stopped",
          caption: {
            guard let aneState else { return "not reported by this server" }
            if aneState == "off" { return "GPU-only prefill" }
            if aneState == "stopped" { return "split halted · see Logs" }
            let share =
              s?.aneFfn?.share.map { String(format: "share %.0f%%", $0 * 100) } ?? "share —"
            let reruns = s?.aneFfn?.reruns.map { "\($0) reruns" } ?? "— reruns"
            return "\(share) · \(reruns)"
          }(),
          alert: aneState == "stopped"
            ? "The split stopped for the life of the process; it re-engages on the next engine restart. The engine's warning is in Logs."
            : nil)
      }
    }
  }

  /// A labeled card holding its own tiles. Was a caption above a bare grid, so
  /// the groups had no shared boundary and the orphan tile looked like a bug in
  /// the layout rather than in the data.
  private func tileGroup(_ title: String, @ViewBuilder _ tiles: () -> some View) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title.uppercased())
        .font(f(.caption2, .bold))
        .foregroundStyle(.secondary)
      VStack(spacing: 8) { tiles() }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(12)
    .background(.surfaceCard, in: RoundedRectangle(cornerRadius: 12))
    .overlay(
      RoundedRectangle(cornerRadius: 12)
        .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
    )
  }
}
