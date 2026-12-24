import SplashControlKit
import SwiftUI

/// The Metrics header's option chips (DESIGN.md § 2.4 "Metrics header"): one
/// row when they fit, else two rows split before GPU (before Power at 100 % GPU). Shared by the
/// dashboard and the `metrics-header` snap case, so the snap renders the real
/// wrapping and not a copy of it.
struct MetricsOptionChips: View {
  let chips: [HeaderChip]
  /// Help texts handed to `HeaderChips`, matched by label.
  var gpuHelp: String?
  var heatHelp: String?
  var adapterHelp: String?

  @Environment(\.uiScale) private var uiScale

  var body: some View {
    let split = chips.firstIndex { ["GPU", "Power", "Heat"].contains($0.label) } ?? chips.count
    ViewThatFits(in: .horizontal) {
      // Measured at its ideal width: a window too narrow for the row falls
      // through to two rows instead of clipping the adapter's name.
      row(chips).fixedSize()
      VStack(alignment: .leading, spacing: 4 * uiScale) {
        row(Array(chips.prefix(split)))
        row(Array(chips.suffix(chips.count - split)))
      }
    }
  }

  private func row(_ chips: [HeaderChip]) -> some View {
    HeaderChips(
      chips: chips, gpuHelp: gpuHelp, heatHelp: heatHelp, adapterHelp: adapterHelp)
  }
}

/// The `metrics-header` snap case: the three states of the option row at the
/// Metrics tab's 760 pt minimum width. Registered at launch from main.swift —
/// SnapView.swift compiles standalone in check_core.sh.
enum MetricsHeaderSnap {
  private static func args(adapter: String? = nil, kvFormat: String? = nil) -> [String] {
    var args = [
      "serve", "--model", "/Volumes/Models/Qwen4-35B-A3B-GGUF:UD-Q4_K_M",
      "--max-context", "256K", "--max-concurrent-requests", "3", "--gpu-share", "95",
    ]
    if let adapter { args += ["--lora", adapter] }
    if let kvFormat { args += ["--kv-format", kvFormat] }
    return args
  }

  static var view: some View {
    VStack(alignment: .leading, spacing: 14) {
      row(
        "Every option set",
        RunningOptions(
          args: args(adapter: "/opt/adapters/qwen4-pi", kvFormat: "nvfp4")), thermal: "nominal")
      row("No adapter", RunningOptions(args: args()), thermal: "nominal")
      row(
        "Hot, with a long adapter name: the row splits before GPU",
        RunningOptions(args: args(adapter: "/opt/adapters/qwen4-pi-long-context-experiment")),
        thermal: "serious")
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    // The snap canvas is transparent; without a surface the dark render's white
    // text would be invisible.
    .background(Color(nsColor: .windowBackgroundColor))
  }

  private static func row(
    _ caption: String, _ options: RunningOptions?, thermal: String
  ) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(caption)
        .font(.caption)
        .foregroundStyle(.secondary)
      if let options {
        MetricsOptionChips(
          chips: options.chips(powerName: "Auto", thermal: thermal),
          gpuHelp: "GPU share 95 % · --gpu-share 95 (splash 1.8.1+)",
          heatHelp: "Thermal state: \(thermal.capitalized). GPU/CPU throttling may occur.")
      }
    }
  }
}

/// The `metrics-marker` snap case: an option-change line in a full-width chart
/// and in the two half-width charts, the third chart also carrying one near its
/// right edge — the case `overflowResolution` has to pull back inside.
enum MetricsMarkerSnap {
  static var view: some View {
    VStack(spacing: 12) {
      MarkerSnapChart(title: "Decode throughput", unit: "tok/s", fractions: [0.5, 0.92])
      HStack(spacing: 12) {
        MarkerSnapChart(title: "Hardware load", unit: "%", fractions: [0.5])
        MarkerSnapChart(title: "KV context cache", unit: "K tokens", fractions: [0.5])
      }
    }
    .padding(16)
    .background(Color(nsColor: .windowBackgroundColor))
  }
}

/// One chart of invented samples: 40 points over a 15 min window, no server.
private struct MarkerSnapChart: View {
  let title: String
  let unit: String
  let fractions: [Double]

  @State private var hover: Date?
  private static let window: TimeInterval = 15 * 60
  private static let start = Date().addingTimeInterval(-15 * 60)

  var body: some View {
    SeriesChart(
      title: title, unit: unit, samples: samples, markers: markers,
      value: { $0.sustainedTps }, color: .blue, hoverDate: $hover,
      yMinFloor: 50, window: Self.window
    )
  }

  private var samples: [Sample] {
    (0..<40).map { i in
      let t = Self.window * Double(i) / 39
      return Sample(
        date: Self.start.addingTimeInterval(t),
        sustainedTps: 62 + 14 * sin(Double(i) * 1.7) + 8 * cos(Double(i) * 0.9))
    }
  }

  private var markers: [Marker] {
    fractions.map { fraction in
      Marker(
        date: Self.start.addingTimeInterval(Self.window * fraction),
        label: "Options: Adapter None → qwen4-pi", automatic: true, severity: .info)
    }
  }
}
