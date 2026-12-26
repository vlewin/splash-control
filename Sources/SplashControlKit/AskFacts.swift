import Foundation

/// Pure calculations for the Ask panel (issue #129): the app compares numbers
/// and orders events, so the model only words them. No UI, no network.
public enum AskFacts {
  /// One sensor sample: optional heat level, in-flight requests and memory
  /// pressure, as reported by the server.
  public struct Sample: Equatable {
    public let time: Date
    public let heatLevel: Int?
    public let activeRequests: Int?
    public let memoryPressure: String?

    public init(time: Date, heatLevel: Int?, activeRequests: Int?, memoryPressure: String?) {
      self.time = time
      self.heatLevel = heatLevel
      self.activeRequests = activeRequests
      self.memoryPressure = memoryPressure
    }
  }

  /// One measured minute of decoding: tokens produced in decodeSeconds.
  public struct Minute: Equatable {
    public let time: Date
    public let decodeTokens: Double
    public let decodeSeconds: Double

    public init(time: Date, decodeTokens: Double, decodeSeconds: Double) {
      self.time = time
      self.decodeTokens = decodeTokens
      self.decodeSeconds = decodeSeconds
    }

    /// Tokens per second; nil when either reading is 0 or less (unmeasured).
    public var speed: Double? {
      guard decodeTokens > 0, decodeSeconds > 0 else { return nil }
      return decodeTokens / decodeSeconds
    }
  }

  /// An ordered timeline entry: a moment and its text.
  public struct Event: Equatable {
    public let time: Date
    public let text: String

    public init(time: Date, text: String) {
      self.time = time
      self.text = text
    }
  }

  /// A span of time, start and end inclusive of the samples inside.
  public struct Period: Equatable {
    public let start: Date
    public let end: Date

    public init(start: Date, end: Date) {
      self.start = start
      self.end = end
    }
  }

  /// The speed picture: what the last 600 s measured, the usual speed, and
  /// whether that is slower than usual (below 90 %).
  public struct Speed: Equatable {
    public let last10MinutesTokens: Double
    public let last10MinutesSeconds: Double
    public let usual: Double
    public let slower: Bool

    public init(
      last10MinutesTokens: Double, last10MinutesSeconds: Double, usual: Double,
      slower: Bool
    ) {
      self.last10MinutesTokens = last10MinutesTokens
      self.last10MinutesSeconds = last10MinutesSeconds
      self.usual = usual
      self.slower = slower
    }

    /// Sum of tokens over sum of seconds across the window.
    public var last10Minutes: Double? {
      guard last10MinutesSeconds > 0 else { return nil }
      return last10MinutesTokens / last10MinutesSeconds
    }
  }

  /// One stretch of slow decoding, possibly joined across brief recoveries.
  public struct SlowStretch: Equatable {
    public let period: Period
    public let lowest: Double
    public let highest: Double
    /// The first later measured minute back at or above the usual floor.
    public let backAt: Date?
    public let backSpeed: Double?

    public init(
      period: Period, lowest: Double, highest: Double, backAt: Date?,
      backSpeed: Double?
    ) {
      self.period = period
      self.lowest = lowest
      self.highest = highest
      self.backAt = backAt
      self.backSpeed = backSpeed
    }
  }

  /// Whether a model limit fits: the limit plus everything else the machine
  /// runs against the total memory.
  public struct Memory: Equatable {
    public let otherGB: Double
    public let fits: Bool
    public let largestLimitGB: Int

    public init(otherGB: Double, fits: Bool, largestLimitGB: Int) {
      self.otherGB = otherGB
      self.fits = fits
      self.largestLimitGB = largestLimitGB
    }
  }

  /// The heat picture: the last known level and the share of hot samples
  /// that actually had in-flight requests.
  public struct Heat: Equatable {
    public let level: Int
    public let hot: Bool
    public let hotSharePercent: Int?
    public let likelyModelWork: Bool

    public init(level: Int, hot: Bool, hotSharePercent: Int?, likelyModelWork: Bool) {
      self.level = level
      self.hot = hot
      self.hotSharePercent = hotSharePercent
      self.likelyModelWork = likelyModelWork
    }
  }

  private static func hhmm(_ time: Date, timeZone: TimeZone) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "HH:mm"
    f.timeZone = timeZone
    return f.string(from: time)
  }

  private static func whole(_ value: Double) -> Int {
    Int(value.rounded())
  }

  /// The speed picture over the last 600 s before `now`. Nil when nothing was
  /// measured in the window or `usual` is 0 or less.
  public static func speed(minutes: [Minute], now: Date, usual: Double) -> Speed? {
    let sorted = minutes.sorted { $0.time < $1.time }
    let window = sorted.filter {
      $0.time <= now && $0.time > now.addingTimeInterval(-600) && $0.speed != nil
    }
    let tokens = window.reduce(0) { $0 + $1.decodeTokens }
    let seconds = window.reduce(0) { $0 + $1.decodeSeconds }
    guard seconds > 0, usual > 0 else { return nil }
    let recent = tokens / seconds
    return Speed(
      last10MinutesTokens: tokens, last10MinutesSeconds: seconds, usual: usual,
      slower: recent < 0.9 * usual)
  }

  /// Minutes below 0.9 × usual, joined across gaps of 60 s or less, kept only
  /// when the stretch spans 180 s or more. `backAt`/`backSpeed`: the first
  /// later measured minute at or above the floor; an unmeasured minute is
  /// never "speed back".
  public static func slowStretches(minutes: [Minute], usual: Double) -> [SlowStretch] {
    let measured = minutes.compactMap { minute -> (minute: Minute, speed: Double)? in
      guard let speed = minute.speed else { return nil }
      return (minute, speed)
    }.sorted { $0.minute.time < $1.minute.time }
    let floor = 0.9 * usual
    let slow = measured.filter { $0.speed < floor }
    guard !slow.isEmpty else { return [] }

    // Group slow minutes; a gap of more than 60 s starts a new group.
    var groups: [[(minute: Minute, speed: Double)]] = []
    for item in slow {
      if let lastEnd = groups.last?.last?.minute.time,
        item.minute.time.timeIntervalSince(lastEnd) <= 60
      {
        groups[groups.count - 1].append(item)
      } else {
        groups.append([item])
      }
    }

    return groups.compactMap { group in
      guard let first = group.first, let last = group.last else { return nil }
      let span = last.minute.time.timeIntervalSince(first.minute.time)
      guard span >= 180 else { return nil }
      let speeds = group.map(\.speed)
      let back = measured.first {
        $0.minute.time > last.minute.time && $0.speed >= floor
      }
      return SlowStretch(
        period: Period(start: first.minute.time, end: last.minute.time),
        lowest: speeds.min() ?? 0,
        highest: speeds.max() ?? 0,
        backAt: back?.minute.time,
        backSpeed: back?.speed
      )
    }
  }

  /// Samples whose memoryPressure is neither nil nor "normal", joined when
  /// 180 s apart or less.
  public static func lowMemoryPeriods(samples: [Sample]) -> [Period] {
    let flagged =
      samples
      .filter { $0.memoryPressure != nil && $0.memoryPressure != "normal" }
      .sorted { $0.time < $1.time }
    guard !flagged.isEmpty else { return [] }

    var periods: [Period] = []
    var start = flagged[0].time
    var end = flagged[0].time
    for sample in flagged.dropFirst() {
      if sample.time.timeIntervalSince(end) <= 180 {
        end = sample.time
      } else {
        periods.append(Period(start: start, end: end))
        start = sample.time
        end = sample.time
      }
    }
    periods.append(Period(start: start, end: end))
    return periods
  }

  /// The last known heat level and the share of hot samples (level ≥ 1) that
  /// had in-flight requests. Unknown level or unknown requests leave a sample
  /// out of the share. Nil when no level is known.
  public static func heat(samples: [Sample]) -> Heat? {
    let sorted = samples.sorted { $0.time < $1.time }
    guard let level = sorted.last(where: { $0.heatLevel != nil })?.heatLevel else { return nil }
    let hotSamples = sorted.filter { ($0.heatLevel ?? 0) >= 1 }
    let scored = hotSamples.filter { $0.activeRequests != nil }
    let withRequests = scored.filter { ($0.activeRequests ?? 0) > 0 }
    let share = scored.isEmpty ? nil : Double(withRequests.count) / Double(scored.count)
    return Heat(
      level: level,
      hot: level >= 1,
      hotSharePercent: share.map { whole($0 * 100) },
      likelyModelWork: (share ?? 0) >= 0.6
    )
  }

  /// The memory picture for a model limit: what else the machine runs,
  /// whether the limit fits, and the largest limit that would.
  public static func memory(
    limitGB: Double, serverUsesGB: Double, totalGB: Double,
    availableGB: Double
  ) -> Memory {
    let other = max(0, totalGB - availableGB - serverUsesGB)
    let largest = max(0, Int(floor(totalGB - other)))
    return Memory(otherGB: other, fits: limitGB + other <= totalGB, largestLimitGB: largest)
  }

  /// The known events (the caller's own texts) plus the calculated heat, low
  /// memory and speed events, sorted by time; equal times keep known events
  /// first. No text states or suggests a cause.
  public static func events(
    samples: [Sample], minutes: [Minute], usual: Double,
    known: [Event], timeZone: TimeZone
  ) -> [Event] {
    var all = known
    let heatSorted = samples.sorted { $0.time < $1.time }

    // Heat: a line each time the level first passes above the highest so far.
    var highest = 0
    for sample in heatSorted {
      guard let level = sample.heatLevel, level > highest else { continue }
      if let word = HeatTiles.word(level: level) {
        all.append(
          Event(
            time: sample.time,
            text: "heat first reached level \(level) \(word)"))
      }
      highest = level
    }

    // Low memory: one line per joined period, "on and off" when it lasted.
    for period in lowMemoryPeriods(samples: samples) {
      let startText = AskFacts.hhmm(period.start, timeZone: timeZone)
      let endText = AskFacts.hhmm(period.end, timeZone: timeZone)
      if startText == endText {
        all.append(Event(time: period.start, text: "macOS reported low memory"))
      } else {
        all.append(
          Event(
            time: period.start, text: "macOS reported low memory, on and off until \(endText)"
          ))
      }
    }

    // Speed: the slow stretch and, when it ended, its own "speed back" line.
    // Two stretches with only idle time between them share one "speed back".
    let stretches = slowStretches(minutes: minutes, usual: usual)
    for (index, stretch) in stretches.enumerated() {
      let low = whole(stretch.lowest)
      let high = whole(stretch.highest)
      if let backAt = stretch.backAt {
        let endText = AskFacts.hhmm(stretch.period.end, timeZone: timeZone)
        all.append(
          Event(
            time: stretch.period.start,
            text: "speed fell below usual until \(endText): \(low) to \(high) tokens per second"
          ))
        if index + 1 < stretches.count, stretches[index + 1].backAt == backAt { continue }
        all.append(
          Event(
            time: backAt,
            text: "speed back to \(whole(stretch.backSpeed ?? 0)) tokens per second"))
      } else {
        all.append(
          Event(
            time: stretch.period.start,
            text: "speed fell below usual and is not back yet: \(low) to \(high) tokens per second"
          ))
      }
    }

    // Stable sort: equal times keep known events (already first) in input order.
    return all.sorted { $0.time < $1.time }
  }

  /// The events as numbered lines: "1. 09:28 server started".
  public static func numbered(_ events: [Event], timeZone: TimeZone) -> [String] {
    events.enumerated().map { index, event in
      "\(index + 1). \(AskFacts.hhmm(event.time, timeZone: timeZone)) \(event.text)"
    }
  }
}
