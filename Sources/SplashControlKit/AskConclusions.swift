import Foundation

/// The finished conclusions for the Ask panel (issue #129): complete, exact
/// texts the model may later state verbatim. No UI, no network, no model call.
public enum AskConclusions {
  /// A GB value: whole numbers without ".0", one decimal otherwise
  /// ("40", "40.4").
  static func gb(_ value: Double) -> String {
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
    unexpectedStops: Int?,
    cacheClearedAt: Date?, timeZone: TimeZone
  ) -> [String] {
    var lines: [String] = []

    // Speed now.
    if let speed {
      lines.append(
        speed.slower ? "speed now: slower than usual" : "speed now: not slower than usual")
    } else {
      lines.append("speed now: not known, nothing was measured in the last 10 minutes")
    }

    // Slow now and slow earlier are two topics: a stretch that is not back yet
    // belongs to "now".
    let slowNow = speed?.slower == true
    if slowNow { lines.append("reason for the slow speed now: not proven") }
    if slowStretches.contains(where: { $0.backAt != nil || !slowNow }) {
      lines.append("reason for the earlier slow stretch: not proven")
    }

    // Whether clearing the cache brought the speed back: only the last stretch
    // that started before the clear counts.
    if let cacheClearedAt {
      let candidates = slowStretches.filter { $0.period.start < cacheClearedAt }
      let clear = AskFacts.hhmm(cacheClearedAt, timeZone: timeZone)
      if let stretch = candidates.last,
        let backAt = stretch.backAt, backAt < cacheClearedAt
      {
        let back = AskFacts.hhmm(backAt, timeZone: timeZone)
        lines.append(
          "effect of clearing the cache: it did not bring the speed back, the speed was back at \(back) and the cache was cleared at \(clear)"
        )
      } else {
        lines.append("effect of clearing the cache: not proven")
      }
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
      "another app as a reason for the heat: not known, other apps were not measured"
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
