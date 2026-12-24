import Foundation

/// One labelled chip on the Live header's second line (DESIGN.md § 2.4
/// "Live header"): a neutral `label value` pair. `needsAttention` renders the
/// whole chip in the warning colour — a saved adapter that differs from the
/// running one, elevated heat, timed-out requests; `isMuted` renders the
/// value in secondary ink — the adapter "None".
public struct HeaderChip: Equatable {
  public let label: String
  public let value: String
  public let needsAttention: Bool
  public let isMuted: Bool

  // Explicit: the synthesized memberwise init is internal, so cross-module
  // callers need this one.
  public init(label: String, value: String, needsAttention: Bool = false, isMuted: Bool = false) {
    self.label = label
    self.value = value
    self.needsAttention = needsAttention
    self.isMuted = isMuted
  }
}

/// The Live header's chip list from plain values only: the app maps its
/// process, config and `/status` state onto the parameters, so the ordering
/// and the show/hide rules are testable off macOS.
extension HeaderChip {
  /// Adapter, GPU, Power, Heat, Chip, Requests — the § 2.4 order. A stopped
  /// server shows only Adapter (the saved one, never pending) and GPU, with
  /// the values the next start will use.
  nonisolated public static func chips(
    isRunning: Bool,
    runningAdapter: String?,
    savedAdapter: String?,
    gpuShare: Int,
    powerName: String?,
    thermal: String?,
    deviceName: String?,
    completed: UInt64?,
    timedOut: UInt64?
  ) -> [HeaderChip] {
    var chips: [HeaderChip] = []

    // Adapter: always shown. While running, a saved adapter that differs from
    // the running one is the "restart pending" warning, in both None
    // directions. Paths are compared standardized, so a trailing slash is
    // not a difference.
    if isRunning {
      let running = standardizedPath(runningAdapter)
      let saved = standardizedPath(savedAdapter)
      if let running, running == saved {
        chips.append(HeaderChip(label: "Adapter", value: adapterName(running)))
      } else if running == nil, saved == nil {
        chips.append(HeaderChip(label: "Adapter", value: "None", isMuted: true))
      } else {
        chips.append(
          HeaderChip(
            label: "Adapter",
            value: "\(adapterName(running)) → \(adapterName(saved)) after restart",
            needsAttention: true))
      }
    } else if let saved = standardizedPath(savedAdapter) {
      chips.append(HeaderChip(label: "Adapter", value: adapterName(saved)))
    } else {
      chips.append(HeaderChip(label: "Adapter", value: "None", isMuted: true))
    }

    // GPU shows below 100 %: 100 is the absence of a pacing setting, not a
    // state worth a chip.
    if gpuShare < 100 {
      chips.append(HeaderChip(label: "GPU", value: "\(gpuShare)%"))
    }

    // Not running: only the two chips above, with the next start's values.
    guard isRunning else { return chips }

    if let powerName, !powerName.isEmpty {
      chips.append(HeaderChip(label: "Power", value: powerName))
    }

    // Heat only when elevated; `nominal` and friends stay hidden.
    if let thermal {
      switch thermal.lowercased() {
      case "fair", "serious", "critical":
        chips.append(
          HeaderChip(label: "Heat", value: thermal.capitalized, needsAttention: true))
      default:
        break
      }
    }

    if let deviceName, !deviceName.isEmpty {
      chips.append(HeaderChip(label: "Chip", value: deviceName))
    }

    if let completed {
      if let timedOut, timedOut > 0 {
        chips.append(
          HeaderChip(
            label: "Requests", value: "\(completed) · \(timedOut) timed out",
            needsAttention: true))
      } else {
        chips.append(HeaderChip(label: "Requests", value: "\(completed)"))
      }
    }

    return chips
  }

  /// nil and blank are both "no adapter"; the rest is standardized so a
  /// trailing slash does not read as a different path.
  private static func standardizedPath(_ path: String?) -> String? {
    guard let path else { return nil }
    let trimmed = path.trimmingCharacters(in: .whitespaces)
    guard !trimmed.isEmpty else { return nil }
    return (trimmed as NSString).standardizingPath
  }

  /// The chip shows the adapter's name, never its path; the view's help
  /// carries the full path.
  private static func adapterName(_ standardizedPath: String?) -> String {
    guard let standardizedPath else { return "None" }
    return (standardizedPath as NSString).lastPathComponent
  }
}
