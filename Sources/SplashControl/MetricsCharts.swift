import Charts
import SplashControlKit
import SwiftUI

struct SeriesChart: View {
  @Environment(\.uiScale) private var uiScale
  @Environment(\.colorScheme) private var colorScheme
  private var f: ScaledFont { ScaledFont(s: uiScale) }
  /// Measured chart width, for `barWidth`: it assumed a 740 pt plot, which
  /// overlaps the bars of a half-width chart.
  @State private var plotWidth: CGFloat? = nil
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
  /// Desired y-axis floor (e.g. 40 °C on the temperature chart); a reading
  /// below it lowers the floor rather than clipping.
  var yMin: Double? = nil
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
  /// Primary-series render mode: plain line, prominent bars, or two stacked
  /// parts of one total (decode: draft over model).
  var mode: Mode = .line

  /// Stacked mode's upper part colour ("from model"); the lower part is
  /// `color`.
  var stackTopColor: Color = .orange
  /// Heat level background bands (DESIGN.md § 2.7), drawn first and never
  /// as a line of their own.
  var heatBands: [HeatBand] = []
  /// Series drawn as a dashed line (the GPU limit).
  var dashedSeries: [String] = []
  /// Whether an option-change marker draws its text. The sketch keeps the
  /// line in every chart but the text only in the first.
  var optionText: Bool = true
  /// Longer buckets for a narrower chart: 2 at half width gives the same bars
  /// as a full-width chart.
  var bucketScale: Double = 1

  private var bucketName: String {
    let seconds = Int(bucketDuration)
    return seconds >= 60 && seconds % 60 == 0 ? "\(seconds / 60)m avg" : "\(seconds)s avg"
  }

  enum Mode {
    case line
    case bars
    case stackedBars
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
    guard mode != .line else { return 1 }
    // Dynamic batch duration scaling with window:
    // - 15m (900s)  -> 10s buckets (90 bars max, solid 6-10pt width, responsive real-time view)
    // - 30m (1800s) -> 20s buckets (90 bars max, solid 6-10pt width)
    // - 1h  (3600s) -> 40s buckets (90 bars max, solid 6-10pt width)
    if window <= 900 {
      return 10 * bucketScale
    } else if window <= 1800 {
      return 20 * bucketScale
    } else {
      return 40 * bucketScale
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
    // The measured plot, not the 740 pt assumption: a half-width chart's
    // slots are narrower, and a bar wider than its slot overlaps its neighbour.
    let plot = max(160, (plotWidth ?? 740) - 34)
    let slotWidth = plot / visibleSlots
    // Stacked parts share one slot, so they get the single-series width.
    let seriesCount = mode == .stackedBars ? 1 : CGFloat(max(1, seriesNames.count))
    if seriesCount > 1 {
      let dynamic = slotWidth * 0.38
      return max(2.0, min(5.0, dynamic))
    } else {
      let dynamic = slotWidth * 0.75
      return max(1.5, min(10.0, dynamic))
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
    guard mode != .line else { return rawPoints }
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

  /// Fixed-span rolling window: the axis always covers the last `window`
  /// of wall-clock time (clamped to the first sample while the buffer fills).
  private var xDomain: ClosedRange<Date>? {
    guard let last = samples.last?.date else { return nil }
    let lower = max(samples.first?.date ?? last, last.addingTimeInterval(-window))
    return lower...last
  }

  private var barPadding: TimeInterval {
    guard mode != .line else { return 1 }
    return bucketDuration
  }

  private var plotDomain: ClosedRange<Date>? {
    guard let domain = xDomain else { return nil }
    guard mode != .line else {
      return domain.lowerBound...domain.upperBound.addingTimeInterval(1.5)
    }
    let padding = barPadding
    return domain.lowerBound.addingTimeInterval(
      -padding)...domain.upperBound.addingTimeInterval(padding)
  }

  private var yUpper: Double {
    if let yMax { return yMax }
    // Stacked bars reach the bucket total, not the tallest part.
    let top =
      mode == .stackedBars
      ? (stackBuckets.map(\.top).max() ?? 0) : (visiblePoints.compactMap(\.value).max() ?? 0)
    let bound = max(top, thresholdLines.filter(\.pinsMax).map(\.value).max() ?? 0)
    // Headroom so an option-change text stands above the stacked bars.
    if mode == .stackedBars { return max(bound, yMinFloor ?? 1.0) * 1.25 }
    if let yMinFloor { return max(bound, yMinFloor) }
    if mode != .line { return max(bound, 1.0) }
    return StatsModel.autoScaleCeiling(observed: bound)
  }

  /// The y-axis floor: `yMin` when set, lowered by any visible reading below
  /// it so a quiet machine is not clipped; 0 otherwise.
  private var yLower: Double {
    guard let yMin else { return 0 }
    return visiblePoints.compactMap(\.value).min().map { min(yMin, $0) } ?? yMin
  }

  /// One stacked bar per bucket: the lower part (`color`, "from draft") from
  /// zero and the upper part (`stackTopColor`, "from model") on top of it.
  /// Both parts are bucket means over the same samples, so they add up to the
  /// total the legend names.
  private struct StackBucket: Identifiable {
    let date: Date
    let bottom: Double
    let top: Double
    var id: Date { date }
  }

  private var stackBuckets: [StackBucket] {
    var bottoms: [Date: Double] = [:]
    var tops: [Date: Double] = [:]
    for point in visiblePoints {
      guard let value = point.value else { continue }
      if point.series == primaryName {
        bottoms[point.date] = value
      } else {
        tops[point.date] = value
      }
    }
    return bottoms.map { date, bottom in
      // Centred in its slot, like every single-series bar.
      StackBucket(
        date: date.addingTimeInterval(bucketDuration * 0.5), bottom: bottom,
        top: bottom + (tops[date] ?? 0))
    }
    .sorted { $0.date < $1.date }
  }

  /// Heat bands with their colour and — only when the band is wide enough to
  /// hold it — their word. Hoisted once before the builder, never inside a
  /// mark closure.
  private var resolvedHeatBands: [(band: HeatBand, color: Color, word: String?)] {
    let plot = max(160, (plotWidth ?? 740) - 34)
    let span = max(xDomain.map { $0.upperBound.timeIntervalSince($0.lowerBound) } ?? window, 1)
    return heatBands.compactMap { band in
      let color: Color
      switch band.level {
      case 1: color = HeatPalette.moderate(colorScheme)
      case 2: color = .orange
      case 3, 4: color = .red
      default: return nil
      }
      let fraction = band.end.timeIntervalSince(band.start) / span
      let word = fraction * plot >= 56 ? HeatTiles.word(level: band.level) : nil
      return (band, color, word)
    }
  }

  private func lastValue(upTo date: Date? = nil, extractor: (Sample) -> Double?) -> Double? {
    if let date {
      return windowSamples.filter { $0.date <= date }.reversed().lazy.compactMap(extractor).first
    }
    return windowSamples.reversed().lazy.compactMap(extractor).first
  }

  /// "4,480" in tiles, legends and axes alike, whatever the Mac's region.
  private static let numbers = FloatingPointFormatStyle<Double>(
    locale: Locale(identifier: "en_US"))

  private func legendItem(_ name: String, _ col: Color, value: Double? = nil) -> some View {
    HStack(spacing: 4) {
      Circle()
        .fill(col)
        .frame(width: 6, height: 6)
      Text(name)
        .font(f(.caption2))
        .foregroundStyle(.secondary)
      if let value {
        Text(
          unit == "%"
            ? String(format: "%.0f%%", value)
            : value.formatted(
              Self.numbers.precision(.fractionLength(unit == "K tokens" && value < 100 ? 1 : 0)))
        )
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
    if mode != .line {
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
    let currentStackBuckets = mode == .stackedBars ? stackBuckets : []
    let currentYLower = yLower
    let currentDashed = dashedSeries
    let currentBands = mode == .line ? resolvedHeatBands : []
    let domain = plotDomain ?? .distantPast ... .distantFuture
    // Markers inside the axis: the same set that draws, and the only thing
    // that earns the badge room below the plot.
    let currentMarkers = markers.filter {
      domain.lowerBound <= $0.date && $0.date <= domain.upperBound
    }
    let span = domain.upperBound.timeIntervalSince(domain.lowerBound)
    let labelMargin = (span < 300 ? 28.0 : 18.0) * uiScale / max(160, (plotWidth ?? 740) - 34)
    let lastLabelDate = domain.upperBound.addingTimeInterval(-span * labelMargin)
    let chart = Chart {
      ForEach(currentBands, id: \.band.id) { resolved in
        if let word = resolved.word {
          RectangleMark(
            xStart: .value("Band", resolved.band.start),
            xEnd: .value("Band", resolved.band.end)
          )
          .foregroundStyle(resolved.color.opacity(0.13))
          .annotation(position: .overlay, alignment: .topLeading) {
            Text(word)
              .font(f(size: 9, weight: .semibold))
              .foregroundStyle(resolved.color)
              .lineLimit(1)
              .padding(.leading, 4)
              .padding(.top, 2)
          }
        } else {
          RectangleMark(
            xStart: .value("Band", resolved.band.start),
            xEnd: .value("Band", resolved.band.end)
          )
          .foregroundStyle(resolved.color.opacity(0.13))
        }
      }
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
      if mode == .stackedBars {
        ForEach(currentStackBuckets) { bucket in
          if bucket.bottom > 0 {
            BarMark(
              x: .value("Time", bucket.date),
              y: .value(unit, bucket.bottom),
              width: .fixed(currentBarWidth)
            )
            .foregroundStyle(color)
            .cornerRadius(bucket.top > bucket.bottom ? 0 : 1.5)
          }
          if bucket.top > bucket.bottom {
            BarMark(
              x: .value("Time", bucket.date),
              yStart: .value(unit, bucket.bottom),
              yEnd: .value(unit, bucket.top),
              width: .fixed(currentBarWidth)
            )
            .foregroundStyle(stackTopColor)
            .cornerRadius(1.5)
          }
        }
      } else if mode == .bars {
        ForEach(currentPoints) { point in
          if let pv = point.value {
            if extras.isEmpty {
              BarMark(
                x: .value("Time", barDate(for: point)),
                y: .value(unit, pv),
                width: .fixed(currentBarWidth)
              )
              .foregroundStyle(color)
              .cornerRadius(1.5)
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
            .lineStyle(
              StrokeStyle(
                lineWidth: 1.8,
                dash: currentDashed.contains(point.series) ? [4, 3] : []))
          }
        }
      }
      ForEach(currentMarkers) {
        marker in
        if marker.label.hasPrefix(StatsModel.optionsMarkerPrefix) {
          // A changed running option: the change itself beside the line, the
          // generic slider badge below. caption2, one line —
          // a long list must not cover the chart title or the plot. The text
          // stands only in the first chart (`optionText`); the line stays.
          let change = String(marker.label.dropFirst(StatsModel.optionsMarkerPrefix.count))
          // Late in the window the text stands left of the line, clear of the axis numbers.
          let late =
            marker.date.timeIntervalSince(domain.lowerBound)
            > 0.6 * domain.upperBound.timeIntervalSince(domain.lowerBound)
          RuleMark(x: .value("Mark", marker.date))
            .foregroundStyle(Color.secondary.opacity(0.75))
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            .annotation(
              position: .overlay, alignment: late ? .topTrailing : .topLeading,
              overflowResolution: .init(x: .fit(to: .chart), y: .disabled)
            ) {
              if optionText {
                Text(change)
                  .font(f(.caption2))
                  .foregroundStyle(.primary)
                  .lineLimit(1)
                  // The rule is zero wide and would squeeze the text away.
                  .fixedSize()
                  .padding(.horizontal, 4)
              }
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
      // Seconds are mandatory while ticks are less than a minute apart: four
      // ticks formatted hour:minute would all read "23:32".
      AxisMarks(values: .automatic(desiredCount: desiredTicks)) { tick in
        AxisGridLine()
        // A label centred too close to the right edge is cut to "…": leave it out.
        if let date = tick.as(Date.self), date <= lastLabelDate {
          AxisValueLabel(
            format: span < 300 ? .dateTime.hour().minute().second() : .dateTime.hour().minute(),
            anchor: .top)
        }
      }
    }
    .chartYScale(domain: currentYLower...yUpper)
    .chartYAxis { AxisMarks(format: Self.numbers) }
    .chartOverlay { _ in scrubOverlay }
    .padding(.top, 4)
    // Badge room, only while a marker is on the axis. The frame height never
    // moves, so the 22 pt go to the plot area — the axis labels stay put.
    .padding(.bottom, currentMarkers.isEmpty ? 0 : 22)
    .frame(height: 136)
    .onGeometryChange(for: CGFloat.self) {
      $0.size.width
    } action: {
      plotWidth = $0
    }

    if let domain = plotDomain {
      return AnyView(chart.chartXScale(domain: domain))
    }
    return AnyView(chart)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Text(
          // Every legend number already carries its "%": the title leaves it out.
          "\(title) \(unit.isEmpty || unit == "%" ? "" : "(" + unit + ")")\(mode != .line ? " · \(bucketName)" : "")"
        )
        .font(f(.caption, .semibold))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        Spacer(minLength: 0)
        if hoverDate != nil {
          scrubReadout
        } else if mode == .stackedBars {
          // The stacked legend names both parts and the total they add up to.
          let draft = lastValue(extractor: value) ?? 0
          let model = extras.first.flatMap { lastValue(extractor: $0.value) } ?? 0
          HStack(spacing: 8) {
            legendItem(primaryName, color, value: lastValue(extractor: value))
            ForEach(extras, id: \.name) { e in
              legendItem(e.name, e.color, value: lastValue(extractor: e.value))
            }
            Text(String(format: "%.0f total", draft + model))
              .font(f(.caption2, .semibold))
              .monospacedDigit()
              .foregroundStyle(.primary)
          }
          .lineLimit(1)
        } else {
          HStack(spacing: 8) {
            legendItem(primaryName, color, value: lastValue(extractor: value))
            ForEach(extras, id: \.name) { e in
              legendItem(e.name, e.color, value: lastValue(extractor: e.value))
            }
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

// MARK: - Heat bands

/// One stretch of the temperature chart at a constant, elevated heat level.
struct HeatBand: Identifiable, Equatable {
  var id: Date { start }
  let start: Date
  let end: Date
  let level: Int
}

/// The heat-level bands of the temperature chart, as pure rules: neighbouring
/// samples with the same level are one band; a nil or 0 reading, a gap or a
/// level change splits. Level 0 and nil never get a band (DESIGN.md § 2.7).
enum HeatBands {
  static func bands(from samples: ArraySlice<Sample>) -> [HeatBand] {
    var bands: [HeatBand] = []
    var start: Date?
    var end: Date?
    var level: Int?

    func close() {
      if let start, let end, let level {
        bands.append(HeatBand(start: start, end: end, level: level))
      }
      start = nil
      end = nil
      level = nil
    }

    for sample in samples {
      let current = sample.gap ? nil : sample.heatLevel
      if let current, current > 0 {
        if level == current, end != nil {
          end = sample.date
        } else {
          close()
          start = sample.date
          end = sample.date
          level = current
        }
      } else {
        close()
      }
    }
    close()
    return bands
  }
}

// MARK: - Decode stack

/// The two stacked parts of one sample's sustained decode rate: the split when
/// it exists; without one, all of `sustainedTps` counts as "from model"
/// (DESIGN.md § 2.7). No sustained rate: no parts, and the bucket stays empty.
enum DecodeStack {
  static func parts(
    draft: Double?, model: Double?, sustained: Double?
  ) -> (draft: Double?, model: Double?) {
    if let draft, let model { return (draft, model) }
    if let sustained { return (0, sustained) }
    return (nil, nil)
  }
}

/// The GPU limit series is hidden while every visible value is 100 % — a limit
/// that never paces is the absence of pacing (DESIGN.md § 2.7).
func showsGpuLimit(samples: [Sample], window: TimeInterval) -> Bool {
  guard let last = samples.last?.date else { return false }
  let cutoff = last.addingTimeInterval(-window)
  return samples.contains {
    !$0.gap && $0.date >= cutoff && ($0.gpuLimitPercent ?? 100) < 100
  }
}

// MARK: - Model GPU smoothing

/// Trailing mean of `modelGpuPercent` over the last `span` seconds, one entry
/// per sample that has a value: the blue model line, its legend number and the
/// scrub readout all read the same average (DESIGN.md § 2.7).
///
/// A `gap` empties the window — nothing before a gap counts after it. A sample
/// without a value gets no entry, so it stays without a value; it does not
/// reset the window. Pure and O(N) over the visible window: one running sum,
/// called once before the chart is built.
enum ModelGpuSmooth {
  static func trailingMean(
    from samples: ArraySlice<Sample>, span: TimeInterval
  ) -> [Date: Double] {
    var out: [Date: Double] = [:]
    var held: [(date: Date, value: Double)] = []
    var head = 0
    var sum = 0.0
    var count = 0
    for sample in samples {
      if sample.gap {
        held.removeAll(keepingCapacity: true)
        head = 0
        sum = 0
        count = 0
        continue
      }
      guard let value = sample.modelGpuPercent else { continue }
      held.append((sample.date, value))
      sum += value
      count += 1
      let cutoff = sample.date.addingTimeInterval(-span)
      while head < held.count, held[head].date < cutoff {
        sum -= held[head].value
        count -= 1
        head += 1
      }
      // Rounding in the running sum must not turn a real 0 into "-0".
      out[sample.date] = max(0, sum / Double(count))
    }
    return out
  }
}

// MARK: - Metrics charts

/// The Metrics tab's five charts (DESIGN.md § 2.7 order): decode at full
/// width; temperature | GPU and fans; prefill | KV context cache. One scrub
/// instant runs through all of them; the option-change text stands only in
/// decode.
struct MetricsCharts: View {
  let samples: [Sample]
  let markers: [Marker]
  let window: TimeInterval
  /// The enforced context cap (`stats.contextCap`), for the KV ceiling line.
  let contextCap: Int?
  @Binding var hoverDate: Date?
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    // Bands, flags and colours are computed once, before the builders: no
    // O(N) work inside a mark closure.
    // Only the visible window: marks outside the axis are not clipped.
    let cutoff = (samples.last?.date ?? .distantPast).addingTimeInterval(-window)
    let bands = HeatBands.bands(from: samples[StatsModel.lowerBound(cutoff, in: samples)...])
    let limitShown = showsGpuLimit(samples: samples, window: window)
    // The model line's trailing average, computed over the visible window only.
    let gpuMean = ModelGpuSmooth.trailingMean(
      from: samples[StatsModel.lowerBound(cutoff, in: samples)...], span: 10)
    let decodeTop =
      colorScheme == .dark
      ? Color(red: 0xFF / 255, green: 0xE0 / 255, blue: 0xA8 / 255)
      : Color(red: 0xF5 / 255, green: 0xC2 / 255, blue: 0x6B / 255)
    let gpuFansExtras: [SeriesChart.Extra] =
      (limitShown
        ? [
          SeriesChart.Extra(
            name: "limit", color: Color.secondary,
            value: { $0.gpuLimitPercent.map(Double.init) })
        ]
        : [])
      + [SeriesChart.Extra(name: "fans", color: .green, value: { $0.fanPercent })]

    VStack(spacing: 12) {
      SeriesChart(
        title: "Decode throughput", unit: "tok/s",
        samples: samples, markers: markers,
        // The stacked sustained rate: draft acceptance is the visible cause
        // of the throughput spread, so the parts are the story, never a
        // per-batch peak.
        value: {
          DecodeStack.parts(
            draft: $0.decodeDraftTps, model: $0.decodeModelTps, sustained: $0.sustainedTps
          ).draft
        },
        color: .orange, primaryName: "from draft",
        hoverDate: $hoverDate,
        extras: [
          SeriesChart.Extra(
            name: "from model", color: decodeTop,
            value: {
              DecodeStack.parts(
                draft: $0.decodeDraftTps, model: $0.decodeModelTps, sustained: $0.sustainedTps
              ).model
            })
        ],
        yMinFloor: 50.0,
        window: window,
        mode: .stackedBars,
        stackTopColor: decodeTop
      )
      HStack(spacing: 12) {
        SeriesChart(
          title: "Temperature", unit: "°C",
          samples: samples, markers: markers,
          value: { $0.gpuTemperature }, color: .red, primaryName: "GPU",
          hoverDate: $hoverDate,
          extras: [
            SeriesChart.Extra(
              name: "CPU", color: .teal,
              value: { $0.cpuTemperature })
          ],
          yMax: 100,
          yMin: 40,
          desiredTicks: 4,
          window: window,
          heatBands: bands,
          optionText: false
        )
        SeriesChart(
          title: "GPU 10s avg, fans", unit: "%",
          samples: samples, markers: markers,
          value: { gpuMean[$0.date] }, color: .blue, primaryName: "model",
          hoverDate: $hoverDate,
          extras: gpuFansExtras,
          yMax: 100,
          desiredTicks: 3,
          window: window,
          dashedSeries: limitShown ? ["limit"] : [],
          optionText: false
        )
      }
      HStack(spacing: 12) {
        SeriesChart(
          title: "Prefill throughput", unit: "tok/s",
          samples: samples, markers: markers,
          value: { $0.prefillTps }, color: .purple, primaryName: "sustained",
          hoverDate: $hoverDate,
          yMinFloor: 100.0,
          window: window,
          mode: .bars,
          optionText: false,
          bucketScale: 2
        )
        SeriesChart(
          title: "KV context cache", unit: "K tokens",
          samples: samples, markers: markers,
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
          thresholdLines: contextCeilingLines(cap: contextCap),
          scrubSuffix: { val in
            guard let v = val, let cap = contextCap, cap > 0 else { return "" }
            let pct = (v * 1000.0) / Double(cap) * 100.0
            return String(format: " (%.0f%%)", pct)
          },
          optionText: false
        )
      }
    }
  }
}

/// The KV chart's ceiling line at the enforced context cap.
private func contextCeilingLines(cap: Int?) -> [SeriesChart.ThresholdLine] {
  guard let maxTok = cap, maxTok > 0 else { return [] }
  let capK = Double(maxTok) / 1000.0
  let capLabel = String(format: "cap %.0fK", Double(maxTok) / 1024.0)

  return [
    SeriesChart.ThresholdLine(
      value: capK,
      label: capLabel,
      color: Color.secondary.opacity(0.75),
      // Above the line: the active series never passes the cap, so nothing crosses it.
      position: .top,
      alignment: .leading,
      pinsMax: capK <= 280.0
    )
  ]
}
