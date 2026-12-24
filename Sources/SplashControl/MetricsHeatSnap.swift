import SwiftUI

/// The `metrics-heat` snap case: the full Metrics view over invented samples
/// (the approved sketch, `docs/mockups/metrics-heat.html`): ~900 one-second
/// samples across a 15 min window with heat levels 1, 2, 1 and one option
/// marker, then the tile row for the "fans off" and "no sensor values"
/// states. Registered at launch from main.swift.
enum MetricsHeatSnap {
  private static let window: TimeInterval = 15 * 60
  private static let start = Date().addingTimeInterval(-window)

  /// The charts without a marker: the badge room goes to the plots.
  static var unmarked: some View {
    MetricsCharts(
      samples: samples, markers: [], window: window,
      contextCap: 256 * 1024, hoverDate: .constant(nil))
  }

  static var view: some View {
    VStack(alignment: .leading, spacing: 14) {
      HeatTilesView(sample: topRow)
      MetricsCharts(
        samples: samples, markers: markers, window: window,
        contextCap: 256 * 1024, hoverDate: .constant(nil))
      Text("Fans off")
        .font(.caption)
        .foregroundStyle(.secondary)
      HeatTilesView(sample: fansOff)
      Text("This Mac gives no sensor values")
        .font(.caption)
        .foregroundStyle(.secondary)
      HeatTilesView(sample: nil)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    // The snap canvas is transparent; without a surface the dark render's
    // white text would be invisible.
    .background(Color(nsColor: .windowBackgroundColor))
  }

  /// The sketch's live row: Moderate, 65 °C chip, two fans at 58 %, 34 W.
  private static var topRow: Sample {
    Sample(
      date: start.addingTimeInterval(window), heatLevel: 1, cpuTemperature: 63,
      gpuTemperature: 65, batteryTemperature: 35, fanRpm: [4480, 4600], fanPercent: 58,
      systemWatts: 34, gpuLimitPercent: 60)
  }

  private static var fansOff: Sample {
    Sample(
      date: start.addingTimeInterval(window), heatLevel: 0, cpuTemperature: 41,
      gpuTemperature: 39, batteryTemperature: 31, fanRpm: [0, 0], fanPercent: 0,
      systemWatts: 9, gpuLimitPercent: 100)
  }

  private static var samples: [Sample] {
    (0..<900).map { i in
      let t = window * Double(i) / 899
      // The sketch's shape: a load that ramps, drops at the option change
      // (60 % of the window), and a decode rate following it.
      let cooled = i >= 540 ? 1 - exp(-(Double(i) - 540) / 8) : 0
      let load = 93 - 33 * cooled + 1.5 * sin(Double(i) * 0.7)
      var s = Sample(date: start.addingTimeInterval(t))
      s.sustainedTps = i % 17 == 5 ? nil : max(5, (i < 540 ? 92 : 58) + 14 * sin(Double(i) * 1.1))
      s.decodeDraftTps = s.sustainedTps.map { $0 * 0.63 }
      s.decodeModelTps = s.sustainedTps.map { $0 * 0.37 }
      s.prefillTps = i % 9 < 3 ? 900 + 500 * sin(Double(i) * 0.9) : nil
      s.heatLevel = i < 300 ? 1 : (i < 600 ? 2 : 1)
      s.gpuTemperature = 58 + 20 * (1 - exp(-Double(i) / 9)) - 13 * cooled
      s.cpuTemperature = 56 + 18 * (1 - exp(-Double(i) / 9)) - 11 * cooled
      s.batteryTemperature = 33 + 4 * sin(Double(i) * 0.3)
      s.fanRpm = [4200 + 400 * load / 100, 4400 + 400 * load / 100]
      s.fanPercent = 30 + 55 * (1 - exp(-Double(i) / 210)) - 28 * cooled
      s.systemWatts = 12 + 24 * load / 100
      s.gpuLimitPercent = i < 540 ? 95 : 60
      s.modelGpuPercent = load
      s.kvPagesActive = 5600 + i * 4
      s.kvBlockTokens = 32
      s.kvPoolTokens = 1_434_000
      return s
    }
  }

  private static var markers: [Marker] {
    [
      Marker(
        date: start.addingTimeInterval(window * 0.6),
        label: "Options: GPU 95 → 60%", automatic: true, severity: .info)
    ]
  }
}
