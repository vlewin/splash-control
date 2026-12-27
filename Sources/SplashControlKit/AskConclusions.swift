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

  /// One subject of the conclusions with its finished lines.
  public struct Group: Equatable {
    public let name: String
    public let lines: [String]

    public init(name: String, lines: [String]) {
      self.name = name
      self.lines = lines
    }
  }

  /// The shared "not confirmed nor ruled out" wording.
  public static let open = "not known, neither confirmed nor ruled out"

  /// Every fact as finished lines, one group per subject. Every value the app
  /// may lack is optional on its own; an unknown value never becomes 0 or
  /// false, it becomes its own "not known" line.
  public static func groups(
    speed: AskFacts.Speed?, recent: Double?, usual: Double?,
    slowStretches: [AskFacts.SlowStretch], heat: AskFacts.Heat?,
    memory: AskFacts.Memory?, limitGB: Double?, usesGB: Double?, peakGB: Double?,
    totalGB: Double?, lowMemory: [AskFacts.Period]?, starts: [Date], stops: [Date],
    unexpectedStops: [Date], openToNetwork: Bool?, hasPassword: Bool?,
    cacheClearedAt: Date?, dataStart: Date, now: Date, timeZone: TimeZone
  ) -> [Group] {
    let gb = AskConclusions.gb
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = timeZone
    func at(_ d: Date) -> String {
      AskFacts.hhmm(d, timeZone: timeZone) + (cal.isDate(d, inSameDayAs: now) ? "" : " yesterday")
    }
    func span(_ p: AskFacts.Period) -> String {
      at(p.start) == at(p.end) ? "at \(at(p.start))" : "\(at(p.start)) to \(at(p.end))"
    }
    func list(_ d: [Date]) -> String { d.sorted().map(at).joined(separator: ", then ") }

    var s: [String] = []
    let current = speed?.slower == true ? slowStretches.last { $0.backAt == nil } : nil
    if let speed, let recent = speed.last10Minutes, let usual {
      let since = current.map { " since \(at($0.period.start))" } ?? ""
      s.append(
        "speed now: \(AskFacts.whole(recent)) output tokens per second in the last 10 minutes, usual is \(AskFacts.whole(speed.usual)): \(speed.slower ? "slower than usual\(since)" : "not slower than usual")"
      )
      if speed.slower {
        s.append(
          "reason for the slow speed now: not proven. This holds for every possible reason, also heat, low memory and other apps: none is confirmed and none is ruled out"
        )
      }
    } else if let recent {
      s.append(
        "speed now: \(AskFacts.whole(recent)) output tokens per second in the last 10 minutes, the usual speed is not known yet: not known whether it is slower"
      )
    } else {
      s.append("speed now: not known, nothing was measured in the last 10 minutes")
    }
    for x in slowStretches where x.period != current?.period {
      let back =
        x.backAt.map { ", back at \(at($0)) with \(AskFacts.whole(x.backSpeed ?? 0))" } ?? ""
      s.append(
        "earlier slow stretch: \(span(x.period)), \(AskFacts.whole(x.lowest)) to \(AskFacts.whole(x.highest)) output tokens per second\(back). Its reason: not proven, no possible reason is confirmed and none is ruled out"
      )
    }
    if let first = slowStretches.first?.period.start, dataStart < first {
      s.append(
        "speed before that: not below usual before \(at(first)), in the data since \(at(dataStart))"
      )
    }
    if let c = cacheClearedAt {
      if let b = slowStretches.last(where: { $0.period.start < c })?.backAt, b < c {
        s.append(
          "effect of clearing the cache: it did not bring the speed back, the speed was back at \(at(b)) and the cache was cleared later, at \(at(c))"
        )
      } else {
        s.append("effect of clearing the cache at \(at(c)): not proven")
      }
    }
    s.append("what would make the server faster: not worked out")

    var m: [String] = []
    if let memory, let limitGB, let totalGB {
      let sum =
        "If the server used its full limit: limit \(gb(limitGB)) GB + other apps and system \(gb(memory.otherGB)) GB = \(gb(limitGB + memory.otherGB)) GB of the \(gb(totalGB)) GB in this Mac. This is the limit plus the other apps, not the memory used now"
      if memory.fits {
        m.append("memory limit: fits. \(sum)")
        m.append("lower the limit: not needed, because \(gb(limitGB)) GB fits")
        m.append(
          memory.largestLimitGB > Int(limitGB)
            ? "raise the limit: possible, to at most \(memory.largestLimitGB) GB while the other apps are open"
            : "raise the limit: no, \(gb(limitGB)) GB is already the largest limit that fits while the other apps are open"
        )
      } else {
        m.append("memory limit: too high while the other apps are open. \(sum)")
        if memory.largestLimitGB >= 1 {
          m.append(
            "lower the limit: yes, from \(gb(limitGB)) to \(memory.largestLimitGB) GB, the largest limit that fits while the other apps are open"
          )
        } else {
          m.append("lower the limit: does not help, no limit fits while the other apps are open")
        }
        m.append("raise the limit: no, it is already too high")
      }
    } else {
      m.append("memory limit: not known whether it fits")
    }
    if let usesGB, let peakGB {
      m.append(
        "server memory: \(gb(usesGB)) GB now. The highest value so far was \(gb(peakGB)) GB; it is a separate reading and must not be added to anything"
      )
    } else {
      m.append("server memory: not known")
    }
    if let lowMemory {
      if lowMemory.isEmpty {
        m.append("low memory: macOS reported none")
      } else {
        m.append(
          "low memory: macOS reported it \(lowMemory.count) times: "
            + lowMemory.map { p in
              guard let x = slowStretches.last else { return span(p) }
              let place =
                p.end < x.period.start
                ? "before the slow stretch"
                : p.start > x.period.end
                  ? "after the slow stretch" : "partly at the same time as the slow stretch"
              return "\(span(p)) (\(place))"
            }.joined(separator: "; ")
        )
        m.append(
          "reason for the low memory: not proven, no possible reason is confirmed and none is ruled out"
        )
        if !slowStretches.isEmpty {
          m.append("low memory as a reason for slow speed: \(open)")
        }
      }
    } else {
      m.append("low memory: not known")
    }

    var h: [String] = []
    if let heat {
      let word = HeatTiles.word(level: heat.level).map { " \($0)" } ?? ""
      h.append(
        "heat now: the Mac is \(heat.hot ? "hot" : "not hot"), level \(heat.level) of 4\(word)")
      if heat.likelyModelWork, let share = heat.hotSharePercent {
        h.append(
          "likely reason for the heat: model work, requests were running for \(share) percent of the hot time"
        )
      } else if heat.hot || heat.hotSharePercent != nil {
        h.append("reason for the heat: not known")
      }
    } else {
      h.append("heat now: not known")
    }
    h.append("heat as a reason for slow speed: \(open)")
    h.append("what would cool the Mac: not worked out")

    var r: [String] = []
    r.append(
      unexpectedStops.isEmpty
        ? "crash: none recorded"
        : "crash: the server ended unexpectedly \(unexpectedStops.count == 1 ? "1 time" : "\(unexpectedStops.count) times"), \(list(unexpectedStops)). Reason: not recorded"
    )
    if !stops.isEmpty { r.append("other server stops: \(list(stops)). Reason: not recorded") }
    if !starts.isEmpty { r.append("server starts: \(list(starts))") }
    if !(starts + stops + unexpectedStops).isEmpty {
      r.append("who or what started or stopped the server: not recorded")
    }
    r.append("app and server are separate: a restart of the app is not a restart of the server")

    let n =
      openToNetwork == false
      ? "network access: only this Mac can reach the server"
      : (openToNetwork == true && hasPassword == true)
        ? "network access: open to the network, protected by a password"
        : (openToNetwork == true && hasPassword == false)
          ? "network access: open to the network without a password, any device that can reach this Mac can use the server"
          : "network access: not known"
    return [
      .init(name: "speed", lines: s), .init(name: "memory", lines: m),
      .init(name: "heat", lines: h),
      .init(name: "server start and stop", lines: r), .init(name: "network", lines: [n]),
      .init(
        name: "other apps",
        lines: [
          "what single other apps do: not measured",
          "another app as a reason for the heat or the slow speed: \(open)",
        ]),
      .init(
        name: "other settings",
        lines: [
          "effect of the context limit, the requests at once and the GPU limit on speed, heat or memory: not worked out"
        ]),
    ]
  }
}
