import Foundation

/// Pure decoding and aggregation rules for the Mac heat sensors (SMC keys and
/// the thermal-pressure notify level). Kept free of IOKit so it builds and is
/// tested on Linux.
///
/// The AppleSMC keys used here (`Tp*`, `Tg*`, `TB*`, `F<i>Ac`, `F<i>Mx`,
/// `FNum`, `PSTR`) are undocumented and differ per Mac model: a key may be
/// absent, carry an unexpected size or type, or mean something else entirely.
/// Every rule below therefore treats unknown shapes as "no value" (nil),
/// never as a fabricated number.
public enum HeatReading {
  /// Thermal pressure level from `notify_get_state`
  /// ("com.apple.system.thermalpressurelevel"): 0 Nominal, 1 Moderate,
  /// 2 Heavy, 3 Trapping, 4 Sleeping. Any other value means "not available".
  public static func thermalPressureLevel(_ raw: Int?) -> Int? {
    guard let raw, (0...4).contains(raw) else { return nil }
    return raw
  }

  /// Decode raw SMC bytes by data type (`flt ` float, `ui8 `…`ui128 ` big-endian
  /// unsigned). Any other type or a size that does not match the type is nil:
  /// never crash on an unknown shape.
  public static func decode(_ bytes: [UInt8], type: String) -> Double? {
    if type == "flt ", bytes.count == 4 {
      return Double(bytes.withUnsafeBytes { $0.loadUnaligned(as: Float.self) })
    }
    if type.hasPrefix("ui") {
      // Real SMC types carry a padding space ("ui16 "); trim before parsing.
      let width = Int(type.dropFirst(2).trimmingCharacters(in: .whitespaces))
      guard let width, width > 0, width <= 64, bytes.count == (width + 7) / 8 else { return nil }
      var value: UInt64 = 0
      for byte in bytes {
        value = value << 8 | UInt64(byte)
      }
      return Double(value)
    }
    return nil
  }

  /// A temperature reading is valid above 10 °C and below 130 °C; anything
  /// outside (or NaN) is dropped.
  public static func isValidTemperature(_ value: Double) -> Bool {
    value > 10 && value < 130
  }

  /// Mean of the valid readings; nil when none survive.
  public static func meanTemperature(_ values: [Double]) -> Double? {
    let valid = values.filter(isValidTemperature)
    guard !valid.isEmpty else { return nil }
    return valid.reduce(0, +) / Double(valid.count)
  }

  /// Fan speed percent of one fan: actual over its maximum, clamped to
  /// 0…100. A maximum of 0 (or a missing one) is "no answer": nil.
  /// 0 rpm is a real value ("Off"), not nil.
  public static func fanPercent(actual: Double?, max: Double?) -> Double? {
    guard let actual, let max, max > 0 else { return nil }
    return Swift.min(100, Swift.max(0, actual / max * 100))
  }

  /// The key with a fan's maximum speed, from the key with its actual speed:
  /// `F0Ac` gives `F0Mx`. Nil for any other key.
  public static func fanMaximumKey(forActual key: String) -> String? {
    guard key.count == 4, key.hasPrefix("F"), key.hasSuffix("Ac") else { return nil }
    return String(key.prefix(2)) + "Mx"
  }

  /// Mean fan percent over all fans with an answer; nil when there are none.
  public static func fanPercent(actuals: [Double], maxes: [Double]) -> Double? {
    let percents = (0..<min(actuals.count, maxes.count)).compactMap { index in
      fanPercent(actual: actuals[index], max: maxes[index])
    }
    guard !percents.isEmpty else { return nil }
    return percents.reduce(0, +) / Double(percents.count)
  }

  /// GPU share of the model over the poll interval, 0–100: growth of the
  /// `model_timing` prefill + decode `total_gpu_ms` counters divided by the
  /// wall time between the polls. Nil on the first poll (no `previous`), on a
  /// counter that went back (server restart) or on a non-positive gap; no
  /// growth is 0.
  public static func modelGpuPercent(
    prefillMs: Double?, decodeMs: Double?, previous: (prefill: Double?, decode: Double?)?,
    intervalSeconds: Double
  ) -> Double? {
    guard let previous, intervalSeconds > 0, intervalSeconds <= 30,
      let prefillMs, let decodeMs,
      let prevPrefill = previous.prefill, let prevDecode = previous.decode,
      prefillMs >= prevPrefill, decodeMs >= prevDecode
    else { return nil }
    let growth = (prefillMs - prevPrefill) + (decodeMs - prevDecode)
    return min(100, max(0, growth / (intervalSeconds * 1000) * 100))
  }

  /// Split `sustainedTps` by the growth of `accepted_draft_tokens` against the
  /// growth of `decode_output_tokens`; the two parts add up to `sustainedTps`.
  /// Nil when `sustainedTps` is nil, a growth is missing or went back, or
  /// accepted grew more than output (impossible: every accepted draft token
  /// is also an output token).
  public static func decodeSplit(
    sustainedTps: Double?, draftDelta: Double?, outputDelta: Double?
  ) -> (draft: Double, model: Double)? {
    guard let sustainedTps, let draftDelta, let outputDelta, outputDelta > 0,
      draftDelta >= 0, outputDelta >= draftDelta
    else { return nil }
    let accepted = draftDelta / outputDelta
    return (sustainedTps * accepted, sustainedTps * (1 - accepted))
  }
}
