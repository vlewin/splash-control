import Foundation

/// The texts of the four Metrics heat tiles (DESIGN.md § 2.10) from optional
/// sensor readings only. A missing reading is "–" with "Not available" (or an
/// empty accessory) — never a fabricated 0.
public enum HeatTiles {
  /// One tile's texts: the value, a small suffix on the same line, and the
  /// small secondary detail line below.
  public struct Tile: Equatable {
    public let value: String
    public let suffix: String
    public let detail: String

    public init(value: String, suffix: String = "", detail: String) {
      self.value = value
      self.suffix = suffix
      self.detail = detail
    }
  }

  /// The missing-reading tile: every tile reads this when its source gave
  /// nothing, so "–" never hides behind a zero.
  public static let missing = Tile(value: "–", detail: "Not available")

  /// Thousands separator pinned to en_US, so "4,480" reads the same everywhere.
  private static let grouped: NumberFormatter = {
    let f = NumberFormatter()
    f.locale = Locale(identifier: "en_US")
    f.numberStyle = .decimal
    f.maximumFractionDigits = 0
    return f
  }()

  private static func whole(_ value: Double) -> String {
    grouped.string(from: NSNumber(value: value)) ?? "\(Int(value.rounded()))"
  }

  /// Heat tile: the thermal-pressure word and its rank ("level 1 of 4").
  /// An unknown level reads as missing, like every other unavailable sensor.
  public static func heat(level: Int?) -> Tile {
    guard let level, let word = HeatTiles.word(level: level) else { return missing }
    return Tile(value: word, suffix: "level \(level) of 4", detail: "")
  }

  /// The pressure word for a level 0–4; nil for any other value.
  public static func word(level: Int) -> String? {
    switch level {
    case 0: return "Normal"
    case 1: return "Moderate"
    case 2: return "Heavy"
    case 3: return "Trapping"
    case 4: return "Sleeping"
    default: return nil
    }
  }

  /// Chip temperature tile: the higher of CPU and GPU as the value, both
  /// readings below ("CPU 63 · GPU 65"). Only one present: that one alone.
  public static func chip(cpu: Double?, gpu: Double?) -> Tile {
    var present: [(String, Double)] = []
    if let cpu { present.append(("CPU", cpu)) }
    if let gpu { present.append(("GPU", gpu)) }
    guard let hottest = present.map(\.1).max() else { return missing }
    let detail = present.map { "\($0.0) \(Int($0.1.rounded()))" }.joined(separator: " · ")
    return Tile(value: "\(Int(hottest.rounded())) °C", detail: detail)
  }

  /// Fans tile: every fan's rpm with "rpm" ("4,480 · 4,600 rpm"), the mean
  /// over maximum below ("58% of maximum"). All fans at 0 read "Off" with
  /// "0 rpm" — a real reading, not a missing one. No fans, no answer: missing.
  public static func fans(rpm: [Double], percent: Double?) -> Tile {
    guard !rpm.isEmpty else { return missing }
    if rpm.allSatisfy({ $0 <= 0 }) {
      return Tile(value: "Off", detail: "0 rpm")
    }
    let speeds = rpm.map(whole).joined(separator: " · ")
    let detail = percent.map { "\(Int($0.rounded()))% of maximum" } ?? "–"
    return Tile(value: speeds, suffix: "rpm", detail: detail)
  }

  /// Power tile: system draw in watts, the battery temperature below
  /// ("Battery 35 °C"). No watt reading: missing, battery included.
  public static func power(watts: Double?, batteryC: Double?) -> Tile {
    guard let watts else { return missing }
    let detail = batteryC.map { "Battery \(Int($0.rounded())) °C" } ?? "–"
    return Tile(value: "\(Int(watts.rounded())) W", detail: detail)
  }
}
