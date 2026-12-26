import Foundation

/// Collects what the app sees (polls and known events) and answers the four
/// ready questions of the Ask panel (issue #129) with a sentence and numbers.
/// Pure and Foundation-only: every time comes in as a parameter, the recorder
/// never reads the clock and holds no UI, network or model state.
public struct AskRecorder {
  /// The time the app began to record; the start of the last-hour window.
  public let start: Date

  private var samples: [AskFacts.Sample] = []
  private var minutes: [AskFacts.Minute] = []
  private var events: [AskFacts.Event] = []
  private var known: [(time: Date, event: Known)] = []
  private var lastPoll: Poll?
  private var lastKnownModel: String?
  /// The first poll of the current model; its minutes begin here.
  private var modelSince: Date?

  public init(start: Date) {
    self.start = start
  }

  /// One reading the app took: optional sensors, plus the server's decode
  /// counters (tokens and seconds since the server started).
  public struct Poll: Equatable {
    public let time: Date
    public let serverRunning: Bool
    public let model: String?
    public let decodeTokens: Double?
    public let decodeMs: Double?
    public let hasRequests: Bool?
    public let heatLevel: Int?
    public let memoryPressure: String?
    public let limitBytes: UInt64?
    public let availableBytes: UInt64?
    public let totalBytes: UInt64?
    public let serverBytes: UInt64?
    /// The server's peak memory so far, a separate reading from `serverBytes`.
    public let serverPeakBytes: UInt64?

    public init(
      time: Date, serverRunning: Bool, model: String?, decodeTokens: Double?, decodeMs: Double?,
      hasRequests: Bool?, heatLevel: Int?, memoryPressure: String?, limitBytes: UInt64?,
      availableBytes: UInt64?, totalBytes: UInt64?, serverBytes: UInt64?,
      serverPeakBytes: UInt64? = nil
    ) {
      self.time = time
      self.serverRunning = serverRunning
      self.model = model
      self.decodeTokens = decodeTokens
      self.decodeMs = decodeMs
      self.hasRequests = hasRequests
      self.heatLevel = heatLevel
      self.memoryPressure = memoryPressure
      self.limitBytes = limitBytes
      self.availableBytes = availableBytes
      self.totalBytes = totalBytes
      self.serverBytes = serverBytes
      self.serverPeakBytes = serverPeakBytes
    }
  }

  /// A known event, worded by the recorder.
  public enum Known: Equatable {
    case serverStarted
    case serverStopped
    case serverEndedUnexpectedly
    case cacheCleared(lowMemory: Bool)
    case settingsChanged(String)
  }

  /// One of the four ready questions.
  public enum Question: CaseIterable {
    case slow
    case hot
    case lastHour
    case memory

    public var title: String {
      switch self {
      case .slow: return "Why is it slow?"
      case .hot: return "Why is my Mac hot?"
      case .lastHour: return "What happened in the last hour?"
      case .memory: return "Is my memory setting right?"
      }
    }
  }

  /// A labelled number line of an answer; unknown values are left out by
  /// `answer`, so a line always carries its value.
  public struct Number: Equatable {
    public let label: String
    public let value: String

    public init(label: String, value: String) {
      self.label = label
      self.value = value
    }
  }

  /// A whole answer: the sentence and its number lines.
  public struct Answer: Equatable {
    public let sentence: String
    public let numbers: [Number]

    public init(sentence: String, numbers: [Number]) {
      self.sentence = sentence
      self.numbers = numbers
    }
  }

  /// Adds a poll. Its decode counters go into the minute bucket of its time
  /// as a difference to the previous poll; a different model deletes all
  /// minutes, because their speed belongs to another model. Everything older
  /// than 3 hours before the poll is dropped.
  public mutating func record(_ poll: Poll) {
    samples.append(
      AskFacts.Sample(
        time: poll.time, heatLevel: poll.heatLevel,
        activeRequests: poll.hasRequests.map { $0 ? 1 : 0 },
        memoryPressure: poll.memoryPressure))

    // A different model deletes all minutes (their speed belongs to another
    // model); the poll that brings the change must not add one either, because
    // its difference to the previous poll crosses the model boundary.
    var modelChanged = false
    if let model = poll.model, model != lastKnownModel {
      lastKnownModel = model
      minutes.removeAll()
      modelChanged = true
      modelSince = poll.time
    }

    if !modelChanged, let prev = lastPoll, poll.serverRunning, prev.serverRunning,
      let tokens = poll.decodeTokens, let prevTokens = prev.decodeTokens,
      let ms = poll.decodeMs, let prevMs = prev.decodeMs
    {
      let seconds = (ms - prevMs) / 1000
      let delta = tokens - prevTokens
      let gap = poll.time.timeIntervalSince(prev.time)
      if delta > 0, seconds > 0, gap <= 60 {
        let minute = bucket(poll.time)
        let same = minutes.last?.time == minute ? minutes.popLast() : nil
        minutes.append(
          AskFacts.Minute(
            time: minute, decodeTokens: delta + (same?.decodeTokens ?? 0),
            decodeSeconds: seconds + (same?.decodeSeconds ?? 0)))
      }
    }
    lastPoll = poll

    let cutoff = poll.time.addingTimeInterval(-3 * 3600)
    samples.removeAll { $0.time < cutoff }
    minutes.removeAll { $0.time < cutoff }
    events.removeAll { $0.time < cutoff }
    known.removeAll { $0.time < poll.time.addingTimeInterval(-Self.knownAge) }
  }

  /// How long the times of known events are kept for `facts`.
  private static let knownAge: TimeInterval = 24 * 3600

  /// Adds a known event with its text. The `Known` value is kept with its
  /// time for `facts`; the event texts are never searched.
  public mutating func add(_ known: Known, at time: Date) {
    events.append(AskFacts.Event(time: time, text: Self.text(known)))
    self.known.append((time, known))
  }

  static func text(_ known: Known) -> String {
    switch known {
    case .serverStarted: return "server started"
    case .serverStopped: return "server stopped"
    case .serverEndedUnexpectedly: return "server ended unexpectedly, reason not recorded"
    case .cacheCleared(let lowMemory):
      return lowMemory
        ? "Splash Control cleared the cache because of low memory" : "cache cleared by the user"
    case .settingsChanged(let text): return "settings changed: " + text
    }
  }

  /// The start of the minute that holds the time.
  private func bucket(_ time: Date) -> Date {
    time.addingTimeInterval(-time.timeIntervalSince1970.truncatingRemainder(dividingBy: 60))
  }

  /// Tokens per second over the last 600 s of measured minutes, nil when
  /// nothing was measured in the window (independent of `usual`).
  static func windowSpeed(_ minutes: [AskFacts.Minute], now: Date) -> Double? {
    let window = minutes.filter {
      $0.time <= now && $0.time > now.addingTimeInterval(-600) && $0.speed != nil
    }
    let seconds = window.reduce(0) { $0 + $1.decodeSeconds }
    guard seconds > 0 else { return nil }
    return window.reduce(0) { $0 + $1.decodeTokens } / seconds
  }

  /// The latest poll as a current reading: at most 30 s older than `now`.
  private func currentPoll(now: Date) -> Poll? {
    lastPoll.flatMap {
      now.timeIntervalSince($0.time) >= 0 && now.timeIntervalSince($0.time) <= 30 ? $0 : nil
    }
  }

  /// The answer to one question. `usual` is the usual tokens per second, nil
  /// when not known. The latest poll counts as current only when it is at most
  /// 30 s older than `now`.
  public func answer(_ question: Question, usual: Double?, now: Date, timeZone: TimeZone)
    -> Answer
  {
    let current = currentPoll(now: now)
    let running = current?.serverRunning ?? true
    let recentSpeed = Self.windowSpeed(minutes, now: now)

    switch question {
    case .slow:
      let speed = AskFacts.speed(minutes: minutes, now: now, usual: usual ?? 0)
      let stretches = usual == nil ? [] : AskFacts.slowStretches(minutes: minutes, usual: usual!)
      var numbers: [Number] = []
      if let recentSpeed, running {
        numbers.append(
          Number(label: "Last 10 minutes", value: "\(AskFacts.whole(recentSpeed)) tok/s"))
      }
      if let usual, usual > 0 {
        numbers.append(Number(label: "Usual", value: "\(AskFacts.whole(usual)) tok/s"))
      }
      if running, let stretch = stretches.last {
        numbers.append(
          Number(
            label: "Slow time",
            value:
              "\(AskFacts.hhmm(stretch.period.start, timeZone: timeZone)) to \(AskFacts.hhmm(stretch.period.end, timeZone: timeZone))"
          ))
        numbers.append(
          Number(
            label: "Slow speed",
            value:
              "\(AskFacts.whole(stretch.lowest)) to \(AskFacts.whole(stretch.highest)) tok/s"))
      }
      return Answer(
        sentence: AskReadyAnswer.slow(
          serverRunning: running, speed: speed, recent: recentSpeed,
          slowStretches: stretches, timeZone: timeZone),
        numbers: numbers)

    case .hot:
      let heat = AskFacts.heat(samples: samples)
      let level = current?.heatLevel
      var numbers: [Number] = []
      if let level {
        let word = HeatTiles.word(level: level)
        numbers.append(
          Number(
            label: "Heat level",
            value: word.map { "\(level) of 4, \($0)" } ?? "\(level) of 4"))
      }
      if let share = heat?.hotSharePercent {
        numbers.append(Number(label: "Requests running while hot", value: "\(share) %"))
      }
      return Answer(sentence: AskReadyAnswer.hot(level == nil ? nil : heat), numbers: numbers)

    case .lastHour:
      let all = AskFacts.events(
        samples: samples, minutes: minutes, usual: usual ?? 0, known: events,
        timeZone: timeZone)
      let window = all.filter { $0.time > now.addingTimeInterval(-3600) && $0.time <= now }
        .sorted { $0.time < $1.time }
      let shown = window.suffix(8)
      let hidden = window.count - shown.count
      // The sentence counts every event, so the list says what it leaves out.
      let earlier =
        hidden > 0
        ? [Number(label: "\(hidden) earlier event\(hidden == 1 ? "" : "s")", value: "not shown")]
        : []
      return Answer(
        sentence: AskReadyAnswer.lastHour(
          events: all, now: now, dataStart: start, timeZone: timeZone),
        numbers: earlier
          + shown.map {
            Number(label: AskFacts.hhmm($0.time, timeZone: timeZone), value: $0.text)
          })

    case .memory:
      let gb = 1_073_741_824.0
      let bytes =
        current.flatMap {
          poll -> (limit: UInt64, available: UInt64, total: UInt64, server: UInt64)? in
          guard poll.serverRunning, let limit = poll.limitBytes,
            let available = poll.availableBytes,
            let total = poll.totalBytes, let server = poll.serverBytes
          else { return nil }
          return (limit, available, total, server)
        }
      let memory: AskFacts.Memory?
      var numbers: [Number] = []
      if let bytes {
        let limitGB = Double(bytes.limit) / gb
        let serverGB = Double(bytes.server) / gb
        let totalGB = Double(bytes.total) / gb
        memory = AskFacts.memory(
          limitGB: limitGB, serverUsesGB: serverGB, totalGB: totalGB,
          availableGB: Double(bytes.available) / gb)
        numbers.append(Number(label: "Memory limit", value: "\(AskConclusions.gb(limitGB)) GB"))
        numbers.append(Number(label: "Splash uses now", value: "\(AskConclusions.gb(serverGB)) GB"))
        numbers.append(
          Number(
            label: "Other apps and macOS",
            value:
              "\(AskConclusions.gb(max(0, totalGB - Double(bytes.available) / gb - serverGB))) GB"))
        numbers.append(Number(label: "This Mac", value: "\(AskConclusions.gb(totalGB)) GB"))
        if let memory, memory.largestLimitGB >= 1 {
          numbers.append(
            Number(label: "Largest limit that fits", value: "\(memory.largestLimitGB) GB"))
        }
      } else {
        memory = nil
      }
      let limitGB = current?.limitBytes.flatMap { Double($0) / gb } ?? 0
      return Answer(
        sentence: AskReadyAnswer.memory(memory, limitGB: limitGB), numbers: numbers)
    }
  }

  /// The fact lines for the Ask panel from the recorded data. `usual` and the
  /// network values come in as parameters; every value the app may lack stays
  /// nil. `dataStart` is the latest of the recorder start, 3 hours before
  /// `now`, and the first poll of the current model. Known events count for
  /// 24 hours, because the lines name a day only as today or "yesterday".
  public func facts(
    usual: Double?, openToNetwork: Bool?, hasPassword: Bool?, now: Date, timeZone: TimeZone
  ) -> [AskConclusions.Group] {
    let gb = 1_073_741_824.0
    let current = currentPoll(now: now)
    let stretches = usual == nil ? [] : AskFacts.slowStretches(minutes: minutes, usual: usual!)

    // Heat follows `answer(.hot)`: unknown when the current poll has no level.
    let heat = current?.heatLevel == nil ? nil : AskFacts.heat(samples: samples)

    // Memory follows `answer(.memory)`: the current poll with all four byte
    // readings of a running server.
    let memoryPoll =
      current.flatMap {
        poll -> (limit: UInt64, available: UInt64, total: UInt64, server: UInt64)? in
        guard poll.serverRunning, let limit = poll.limitBytes,
          let available = poll.availableBytes,
          let total = poll.totalBytes, let server = poll.serverBytes
        else { return nil }
        return (limit, available, total, server)
      }
    var memory: AskFacts.Memory?
    var limitGB: Double?
    var usesGB: Double?
    var totalGB: Double?
    if let memoryPoll {
      let limitGBValue = Double(memoryPoll.limit) / gb
      let serverGB = Double(memoryPoll.server) / gb
      let totalGBValue = Double(memoryPoll.total) / gb
      memory = AskFacts.memory(
        limitGB: limitGBValue, serverUsesGB: serverGB, totalGB: totalGBValue,
        availableGB: Double(memoryPoll.available) / gb)
      limitGB = limitGBValue
      usesGB = serverGB
      totalGB = totalGBValue
    }

    let dataStart = Swift.max(
      Swift.max(start, now.addingTimeInterval(-3 * 3600)), modelSince ?? start)
    let recent = known.filter { $0.time > now.addingTimeInterval(-Self.knownAge) }
    func times(_ event: Known) -> [Date] { recent.filter { $0.event == event }.map(\.time) }
    let clears = times(.cacheCleared(lowMemory: true)) + times(.cacheCleared(lowMemory: false))
    return AskConclusions.groups(
      speed: AskFacts.speed(minutes: minutes, now: now, usual: usual ?? 0),
      recent: Self.windowSpeed(minutes, now: now), usual: usual,
      slowStretches: stretches, heat: heat,
      memory: memory, limitGB: limitGB, usesGB: usesGB,
      peakGB: lastPoll?.serverPeakBytes.map { Double($0) / gb }, totalGB: totalGB,
      lowMemory: samples.contains { $0.memoryPressure != nil }
        ? AskFacts.lowMemoryPeriods(samples: samples) : nil,
      starts: times(.serverStarted), stops: times(.serverStopped),
      unexpectedStops: times(.serverEndedUnexpectedly),
      openToNetwork: openToNetwork, hasPassword: hasPassword,
      cacheClearedAt: clears.max(), dataStart: dataStart, now: now, timeZone: timeZone)
  }
}
