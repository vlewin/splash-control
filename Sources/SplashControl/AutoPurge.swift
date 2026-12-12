/// Decides when to free the model's weights under macOS memory pressure.
struct AutoPurge {
  /// True when enabled, pressure is "warn"/"critical", nothing is in flight and weights are not already released.
  static func shouldPurge(enabled: Bool, pressure: String?, active: Bool, released: Bool) -> Bool {
    return enabled && !active && !released && (pressure == "warn" || pressure == "critical")
  }
}
