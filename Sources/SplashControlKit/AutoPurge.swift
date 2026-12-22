import Foundation

/// Decides when to free the model's weights under macOS memory pressure.
public struct AutoPurge {
  /// How long a "warning" must persist before it counts. macOS can sit at
  /// warning for hours with RAM to spare; critical acts at once.
  public static let warningHold: TimeInterval = 60

  public static func isWarning(_ p: String?) -> Bool { p == "warning" || p == "warn" }

  /// True when enabled, nothing is in flight, weights are not already
  /// released, and pressure qualifies: "critical" acts at once, "warning"
  /// only after it has lasted `warningHold` seconds uninterrupted.
  public static func shouldPurge(
    enabled: Bool, pressure: String?, warningSince: Date?, now: Date,
    active: Bool, released: Bool
  ) -> Bool {
    guard enabled, !active, !released else { return false }
    if pressure == "critical" { return true }
    guard isWarning(pressure), let since = warningSince else { return false }
    return now.timeIntervalSince(since) >= warningHold
  }
}
