import SplashControlKit
import SwiftUI

/// The four heat tiles (DESIGN.md § 2.10), from the newest sample: Heat,
/// Chip temperature, Fans, Power use, in 1.25 : 1 : 1.25 : 1 columns. A stale
/// sample (`gap`) reads like missing sensors — its readings are older than
/// the poll it would stand for.
struct HeatTilesView: View {
  let sample: Sample?

  @Environment(\.uiScale) private var uiScale
  @Environment(\.colorScheme) private var colorScheme
  private var f: ScaledFont { ScaledFont(s: uiScale) }

  var body: some View {
    let live = sample.flatMap { $0.gap ? nil : $0 }
    GeometryReader { geo in
      // 1.25 : 1 : 1.25 : 1 across the row, three 10 pt gaps.
      let unit = (geo.size.width - 30) / 4.5
      HStack(spacing: 10) {
        heatTile(live: live).frame(width: unit * 1.25)
        tileCard(
          "Chip temperature", HeatTiles.chip(cpu: live?.cpuTemperature, gpu: live?.gpuTemperature)
        )
        .frame(width: unit)
        tileCard(
          "Fans",
          HeatTiles.fans(rpm: live?.fanRpm ?? [], percent: live?.fanPercent)
        ).frame(width: unit * 1.25)
        tileCard(
          "Power use",
          HeatTiles.power(watts: live?.systemWatts, batteryC: live?.batteryTemperature)
        )
        .frame(width: unit)
      }
    }
    // The card's own height: title, value and detail lines, plus the heat
    // tile's step bar — content-sized so the row never clips the value.
    .frame(height: 76 * uiScale)
  }

  /// Heat: the coloured word, "level N of 4" and the four-step bar. Missing:
  /// "–" and an empty bar.
  private func heatTile(live: Sample?) -> some View {
    let level = live?.heatLevel
    let tile = HeatTiles.heat(level: level)
    // The step bar stands in for the detail line: missing reads "–" with an
    // empty bar, never "Not available" under it.
    let shown = HeatTiles.Tile(value: tile.value, suffix: tile.suffix, detail: "")
    let ink: Color = {
      switch level {
      case 0: return .green
      case 1: return HeatPalette.moderate(colorScheme)
      case 2: return .orange
      case 3, 4: return .red
      default: return .primary
      }
    }()
    return tileCard("Heat", shown, valueInk: level == nil ? nil : ink) {
      HStack(spacing: 3) {
        ForEach(0..<4) { step in
          Capsule()
            .fill(
              level.map { $0 > step } == true ? ink : Color.primary.opacity(0.12)
            )
            .frame(height: 5)
        }
      }
      .padding(.top, 4)
    }
  }

  /// One tile card: small secondary title, 17 pt semibold value, small
  /// secondary detail line, optional accessory under it.
  private func tileCard<Accessory: View>(
    _ title: String, _ tile: HeatTiles.Tile, valueInk: Color? = nil,
    @ViewBuilder accessory: () -> Accessory = { EmptyView() }
  ) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(title)
        .font(f(.caption2))
        .foregroundStyle(.secondary)
        .lineLimit(1)
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Text(tile.value)
          .font(f(size: 17, weight: .semibold))
          .monospacedDigit()
          .foregroundStyle(valueInk ?? .primary)
        if !tile.suffix.isEmpty {
          Text(tile.suffix)
            .font(f(.caption2))
            .foregroundStyle(.secondary)
        }
      }
      .lineLimit(1)
      .minimumScaleFactor(0.5)
      if !tile.detail.isEmpty {
        Text(tile.detail)
          .font(f(.caption2))
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
      accessory()
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 11)
    .padding(.vertical, 9)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(.surfaceCard, in: RoundedRectangle(cornerRadius: 12))
    .overlay(
      RoundedRectangle(cornerRadius: 12)
        .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
    )
  }
}
