import Foundation

/// The finished conclusions for the Ask panel (issue #129): complete, exact
/// texts the model may later state verbatim. No UI, no network, no model call.
public enum AskConclusions {
  /// A GB value: whole numbers without ".0", one decimal otherwise
  /// ("40", "40.4").
  private static func gb(_ value: Double) -> String {
    let rounded = (value * 10).rounded() / 10
    return rounded == rounded.rounded() ? "\(Int(rounded))" : String(format: "%.1f", rounded)
  }

  /// The fixed conclusion list, always in this order. Each line is
  /// "topic: text"; a topic whose data is unknown still gets its line
  /// ("not known"), except the slow-stretch reason and the heat-reason line,
  /// which are left out when they cannot be said.
  public static func list(
    speed: AskFacts.Speed?, slowStretches: [AskFacts.SlowStretch], heat: AskFacts.Heat?,
    memory: AskFacts.Memory?, limitGB: Double, openToNetwork: Bool, hasPassword: Bool,
    unexpectedStops: Int?
  ) -> [String] {
    var lines: [String] = []

    // Speed now.
    if let speed {
      lines.append(
        speed.slower ? "speed now: slower than usual" : "speed now: not slower than usual")
    } else {
      lines.append("speed now: not known, nothing was measured in the last 10 minutes")
    }

    // The earlier slow stretch has no proven reason.
    if !slowStretches.isEmpty {
      lines.append("reason for the earlier slow stretch: not proven")
    }

    // Heat now.
    if let heat {
      if heat.hot {
        if let word = HeatTiles.word(level: heat.level) {
          lines.append("heat now: the Mac is hot, level \(heat.level) \(word)")
        } else {
          lines.append("heat now: the Mac is hot, level \(heat.level)")
        }
      } else {
        lines.append("heat now: the Mac is not hot")
      }
      // The likely reason for the heat.
      if heat.likelyModelWork, let share = heat.hotSharePercent {
        lines.append(
          "likely reason for the heat: model work, requests were running for \(share) percent of the hot time"
        )
      } else if heat.hot || heat.hotSharePercent != nil {
        lines.append("reason for the heat: not known")
      }
    } else {
      lines.append("heat now: not known")
    }

    // Heat from other apps and room temperature is never measured.
    lines.append(
      "heat from other apps and room temperature: not measured, so the app cannot say whether they add heat"
    )

    // Memory limit.
    if let memory {
      if !memory.fits {
        if memory.largestLimitGB >= 1 {
          lines.append(
            "memory limit: too high while the other apps are open, lower it from \(gb(limitGB)) to \(memory.largestLimitGB) GB"
          )
        } else {
          lines.append("memory limit: no limit fits while the other apps are open")
        }
      } else if memory.largestLimitGB > Int(limitGB) {
        lines.append(
          "memory limit: \(gb(limitGB)) GB fits, it can be raised to at most \(memory.largestLimitGB) GB while the other apps are open"
        )
      } else {
        lines.append(
          "memory limit: \(gb(limitGB)) GB fits and must not be raised while the other apps are open"
        )
      }
    } else {
      lines.append("memory limit: not known")
    }

    // Network access.
    if !openToNetwork {
      lines.append("network access: only this Mac can reach the server")
    } else if hasPassword {
      lines.append("network access: open to the network, protected by a password")
    } else {
      lines.append(
        "network access: open to the network without a password, any device that can reach this Mac can use the server"
      )
    }

    // Crashes.
    if let unexpectedStops {
      if unexpectedStops == 0 {
        lines.append("crash: none recorded")
      } else if unexpectedStops == 1 {
        lines.append("crash: the server ended unexpectedly 1 time")
      } else {
        lines.append("crash: the server ended unexpectedly \(unexpectedStops) times")
      }
    } else {
      lines.append("crash: not known")
    }

    return lines
  }
}
