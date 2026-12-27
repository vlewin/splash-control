import Foundation

/// The main sentence for each of the four ready questions of the Ask panel
/// (issue #129): exact texts the model may state verbatim. Pure functions, no
/// UI, no network, no model call.
public enum AskReadyAnswer {
  /// Why the speed is what it is: a stopped server, no measurement, slower
  /// than usual, or not slower (with its earlier slow stretch, if any).
  public static func slow(
    serverRunning: Bool, speed: AskFacts.Speed?, recent: Double?,
    slowStretches: [AskFacts.SlowStretch],
    timeZone: TimeZone
  ) -> String {
    if !serverRunning {
      return "The server is stopped, so there is no speed right now."
    }
    if speed == nil, let recent {
      return
        "It runs at \(AskFacts.whole(recent)) tokens per second. The usual speed is not known yet, so there is nothing to compare it with."
    }
    guard let speed else {
      return "Nothing was measured in the last 10 minutes, so the speed is not known."
    }
    if speed.slower {
      let recent = AskFacts.whole(speed.last10Minutes ?? 0)
      let usual = AskFacts.whole(speed.usual)
      return
        "It is slower than usual right now: \(recent) instead of \(usual) tokens per second. The reason is not proven."
    }
    var text = "It is not slower than usual right now."
    if let stretch = slowStretches.last {
      let start = AskFacts.hhmm(stretch.period.start, timeZone: timeZone)
      let end = AskFacts.hhmm(stretch.period.end, timeZone: timeZone)
      text += " It was slower from \(start) to \(end), the reason is not proven."
    }
    return text
  }

  /// The heat picture: hot with its reason, not hot (with the earlier hot
  /// time when one is known), or unknown.
  public static func hot(_ heat: AskFacts.Heat?) -> String {
    guard let heat else { return "The heat level is not known right now." }
    if heat.hot {
      let word = HeatTiles.word(level: heat.level).map { ", level \(heat.level) \($0)" } ?? ""
      if heat.likelyModelWork {
        return "Your Mac is hot\(word). The likely reason is model work."
      }
      return "Your Mac is hot\(word). The reason is not known."
    }
    var text = "Your Mac is not hot right now."
    if heat.hotSharePercent != nil {
      if heat.likelyModelWork {
        text += " It was hot earlier, the likely reason was model work."
      } else {
        text += " It was hot earlier, the reason is not known."
      }
    }
    return text
  }

  /// Whether the model memory limit fits: lower it, nothing fits, it fits and
  /// can be raised, it fits but must not be raised, or unknown.
  public static func memory(_ memory: AskFacts.Memory?, limitGB: Double) -> String {
    guard let memory else { return "It is not known whether your memory limit fits." }
    if !memory.fits {
      if memory.largestLimitGB >= 1 {
        return
          "Your memory limit is too high while the other apps are open: lower it from \(AskConclusions.gb(limitGB)) to \(memory.largestLimitGB) GB."
      }
      return "No memory limit fits while the other apps are open."
    }
    if memory.largestLimitGB > Int(limitGB) {
      return
        "Your memory limit of \(AskConclusions.gb(limitGB)) GB fits. It can be raised to at most \(memory.largestLimitGB) GB while the other apps are open."
    }
    return
      "Your memory limit of \(AskConclusions.gb(limitGB)) GB fits, but do not raise it while the other apps are open."
  }

  /// The recorded events of the last hour: none, one with its time and text,
  /// or a count with the last one.
  public static func lastHour(
    events: [AskFacts.Event], now: Date, dataStart: Date, timeZone: TimeZone
  ) -> String {
    let window =
      events
      .filter { $0.time > now.addingTimeInterval(-3600) && $0.time <= now }
      .sorted { $0.time < $1.time }
    let period =
      dataStart > now.addingTimeInterval(-3600)
      ? "since \(AskFacts.hhmm(dataStart, timeZone: timeZone))" : "in the last hour"
    guard let last = window.last else {
      return "Nothing special was recorded \(period)."
    }
    if window.count == 1 {
      let time = AskFacts.hhmm(last.time, timeZone: timeZone)
      return "1 event was recorded \(period): \(time) \(last.text)."
    }
    let time = AskFacts.hhmm(last.time, timeZone: timeZone)
    return "\(window.count) events were recorded \(period), the last one at \(time): \(last.text)."
  }
}
