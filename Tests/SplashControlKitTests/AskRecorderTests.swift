import Foundation
import SplashControlKit
import Testing

@Suite("Ask recorder")
struct AskRecorderTests {
  private let utc = TimeZone(identifier: "UTC")!
  private let base = Date(timeIntervalSince1970: 35280)  // 09:48:00
  private let gb = 1_073_741_824.0

  private func at(_ offset: Double) -> Date { base.addingTimeInterval(offset) }

  private func poll(
    _ offset: Double, running: Bool = true, model: String? = "m", decodeTokens: Double? = nil,
    decodeMs: Double? = nil, requests: Bool? = nil, heat: Int? = nil, pressure: String? = nil,
    limit: UInt64? = nil, available: UInt64? = nil, total: UInt64? = nil,
    server: UInt64? = nil, peak: UInt64? = nil
  ) -> AskRecorder.Poll {
    AskRecorder.Poll(
      time: at(offset), serverRunning: running, model: model, decodeTokens: decodeTokens,
      decodeMs: decodeMs, hasRequests: requests, heatLevel: heat, memoryPressure: pressure,
      limitBytes: limit, availableBytes: available, totalBytes: total, serverBytes: server,
      serverPeakBytes: peak)
  }

  private func num(_ label: String, _ value: String) -> AskRecorder.Number {
    AskRecorder.Number(label: label, value: value)
  }

  /// A recorder with 4 minutes of decoding at 100 tok/s (09:45–09:48).
  private func runningRecorder() -> AskRecorder {
    var r = AskRecorder(start: at(-7200))
    r.record(poll(0, decodeTokens: 6000, decodeMs: 60_000, requests: true, heat: 2))
    r.record(poll(60, decodeTokens: 12_000, decodeMs: 120_000, requests: true, heat: 2))
    r.record(poll(120, decodeTokens: 18_000, decodeMs: 180_000, requests: true, heat: 2))
    r.record(poll(180, decodeTokens: 24_000, decodeMs: 240_000, requests: true, heat: 2))
    return r
  }

  // MARK: slow

  @Test("slow: normal, slower than usual")
  func slowNormal() {
    let r = runningRecorder()
    #expect(
      r.answer(.slow, usual: 150, now: at(180), timeZone: utc)
        == AskRecorder.Answer(
          sentence:
            "It is slower than usual right now: 100 instead of 150 tokens per second. The reason is not proven.",
          numbers: [num("Last 10 minutes", "100 tok/s"), num("Usual", "150 tok/s")]))
  }

  @Test("slow: server stopped")
  func slowStopped() {
    var r = runningRecorder()
    r.record(poll(200, running: false))
    #expect(
      r.answer(.slow, usual: 150, now: at(200), timeZone: utc)
        == AskRecorder.Answer(
          sentence: "The server is stopped, so there is no speed right now.",
          numbers: [num("Usual", "150 tok/s")]))
  }

  @Test("slow: nothing measured yet, no poll at all")
  func slowNoPoll() {
    let r = AskRecorder(start: at(-7200))
    #expect(
      r.answer(.slow, usual: 150, now: at(0), timeZone: utc)
        == AskRecorder.Answer(
          sentence: "Nothing was measured in the last 10 minutes, so the speed is not known.",
          numbers: [num("Usual", "150 tok/s")]))
  }

  @Test("slow: app just started, one poll, usual nil")
  func slowJustStarted() {
    var r = AskRecorder(start: at(0))
    r.record(poll(0, decodeTokens: 1000, decodeMs: 10_000))
    #expect(
      r.answer(.slow, usual: nil, now: at(0), timeZone: utc)
        == AskRecorder.Answer(
          sentence: "Nothing was measured in the last 10 minutes, so the speed is not known.",
          numbers: []))
  }

  @Test("slow: usual nil with a measured speed")
  func slowNoUsual() {
    let r = runningRecorder()
    #expect(
      r.answer(.slow, usual: nil, now: at(180), timeZone: utc)
        == AskRecorder.Answer(
          sentence:
            "It runs at 100 tokens per second. The usual speed is not known yet, so there is nothing to compare it with.",
          numbers: [num("Last 10 minutes", "100 tok/s")]))
  }

  @Test("slow: last poll older than 30 s, sentence from the measured minutes")
  func slowStale() {
    let r = runningRecorder()
    #expect(
      r.answer(.slow, usual: 150, now: at(240), timeZone: utc)
        == AskRecorder.Answer(
          sentence:
            "It is slower than usual right now: 100 instead of 150 tokens per second. The reason is not proven.",
          numbers: [num("Last 10 minutes", "100 tok/s"), num("Usual", "150 tok/s")]))
  }

  @Test("slow: a slow stretch gets Slow time and Slow speed")
  func slowStretch() {
    var r = AskRecorder(start: at(-7200))
    // Baseline, then five slow minutes 09:43-09:47 at 120 tok/s, then one fast
    // minute 09:47-09:48 at 300 tok/s. Recent over the window = 150 = usual.
    r.record(poll(-360, decodeTokens: 0, decodeMs: 0))
    r.record(poll(-300, decodeTokens: 7200, decodeMs: 60_000))
    r.record(poll(-240, decodeTokens: 14_400, decodeMs: 120_000))
    r.record(poll(-180, decodeTokens: 21_600, decodeMs: 180_000))
    r.record(poll(-120, decodeTokens: 28_800, decodeMs: 240_000))
    r.record(poll(-60, decodeTokens: 36_000, decodeMs: 300_000))
    r.record(poll(0, decodeTokens: 54_000, decodeMs: 360_000))
    #expect(
      r.answer(.slow, usual: 150, now: at(0), timeZone: utc)
        == AskRecorder.Answer(
          sentence:
            "It is not slower than usual right now. It was slower from 09:43 to 09:47, the reason is not proven.",
          numbers: [
            num("Last 10 minutes", "150 tok/s"), num("Usual", "150 tok/s"),
            num("Slow time", "09:43 to 09:47"), num("Slow speed", "120 to 120 tok/s"),
          ]))
  }

  @Test("slow: polls in the same minute count as one minute")
  func pollsJoinInOneMinute() {
    // Every 10 s, in turn 100 and 200 tok/s: each whole minute runs at 150.
    var r = AskRecorder(start: at(-7200))
    var tokens = 0.0
    for i in 0...30 {
      if i > 0 { tokens += i.isMultiple(of: 2) ? 1000 : 2000 }
      r.record(poll(Double(i) * 10, decodeTokens: tokens, decodeMs: Double(i) * 10_000))
    }
    #expect(
      r.answer(.slow, usual: 150, now: at(300), timeZone: utc).sentence
        == "It is not slower than usual right now.")
  }
  @Test("slow: server restart with counters going down gives no false speed")
  func slowRestart() {
    var r = AskRecorder(start: at(-7200))
    r.record(poll(0, decodeTokens: 9000, decodeMs: 90_000))
    r.record(poll(60, decodeTokens: 3000, decodeMs: 30_000))  // restarted: counters down
    #expect(
      r.answer(.slow, usual: 150, now: at(60), timeZone: utc)
        == AskRecorder.Answer(
          sentence: "Nothing was measured in the last 10 minutes, so the speed is not known.",
          numbers: [num("Usual", "150 tok/s")]))
  }

  @Test("slow: after a restart the speed is measured again from the second poll")
  func slowMeasuredAfterRestart() {
    var r = AskRecorder(start: at(-7200))
    r.record(poll(0, decodeTokens: 900_000, decodeMs: 9_000_000))
    r.record(poll(30, decodeTokens: 0, decodeMs: 0))  // restarted, same model
    r.record(poll(60, decodeTokens: 3000, decodeMs: 20_000))
    #expect(
      r.answer(.slow, usual: 150, now: at(60), timeZone: utc).numbers
        == [num("Last 10 minutes", "150 tok/s"), num("Usual", "150 tok/s")])
  }

  @Test("slow: gap over 60 s records no minute")
  func slowGap() {
    var r = AskRecorder(start: at(-7200))
    r.record(poll(0, decodeTokens: 6000, decodeMs: 60_000))
    r.record(poll(120, decodeTokens: 12_000, decodeMs: 120_000))
    #expect(
      r.answer(.slow, usual: 150, now: at(120), timeZone: utc)
        == AskRecorder.Answer(
          sentence: "Nothing was measured in the last 10 minutes, so the speed is not known.",
          numbers: [num("Usual", "150 tok/s")]))
  }

  @Test("slow: a model change deletes the minutes")
  func slowModelChange() {
    var r = runningRecorder()
    r.record(poll(200, model: "m2", decodeTokens: 24_500, decodeMs: 245_000))
    #expect(
      r.answer(.slow, usual: 150, now: at(200), timeZone: utc)
        == AskRecorder.Answer(
          sentence: "Nothing was measured in the last 10 minutes, so the speed is not known.",
          numbers: [num("Usual", "150 tok/s")]))
  }

  @Test("slow: data older than 3 hours is dropped")
  func slowOldDropped() {
    var r = AskRecorder(start: at(-4 * 3600))
    r.record(poll(-3.5 * 3600, decodeTokens: 6000, decodeMs: 60_000))
    r.record(poll(-3.4 * 3600, decodeTokens: 12_000, decodeMs: 120_000))
    r.record(poll(0))  // 3 h later: the old minutes are out of range
    #expect(
      r.answer(.slow, usual: 150, now: at(0), timeZone: utc)
        == AskRecorder.Answer(
          sentence: "Nothing was measured in the last 10 minutes, so the speed is not known.",
          numbers: [num("Usual", "150 tok/s")]))
  }

  // MARK: hot

  @Test("hot: normal, hot with requests")
  func hotNormal() {
    var r = AskRecorder(start: at(-7200))
    r.record(poll(0, requests: true, heat: 2))
    r.record(poll(30, requests: true, heat: 2))
    r.record(poll(60, requests: false, heat: 2))
    r.record(poll(90, requests: true, heat: 2))
    #expect(
      r.answer(.hot, usual: nil, now: at(90), timeZone: utc)
        == AskRecorder.Answer(
          sentence: "Your Mac is hot, level 2 Heavy. The likely reason is model work.",
          numbers: [num("Heat level", "2 of 4, Heavy"), num("Requests running while hot", "75 %")]))
  }

  @Test("hot: hot without requests")
  func hotNoRequests() {
    var r = AskRecorder(start: at(-7200))
    r.record(poll(0, requests: false, heat: 2))
    r.record(poll(30, requests: false, heat: 2))
    r.record(poll(60, heat: 2))
    r.record(poll(90, requests: false, heat: 2))
    #expect(
      r.answer(.hot, usual: nil, now: at(90), timeZone: utc)
        == AskRecorder.Answer(
          sentence: "Your Mac is hot, level 2 Heavy. The reason is not known.",
          numbers: [num("Heat level", "2 of 4, Heavy"), num("Requests running while hot", "0 %")]))
  }

  @Test("hot: nothing measured yet")
  func hotNoPoll() {
    let r = AskRecorder(start: at(-7200))
    #expect(
      r.answer(.hot, usual: nil, now: at(0), timeZone: utc)
        == AskRecorder.Answer(
          sentence: "The heat level is not known right now.", numbers: []))
  }

  @Test("hot: app just started, the poll has no level")
  func hotJustStarted() {
    var r = AskRecorder(start: at(0))
    r.record(poll(0))
    #expect(
      r.answer(.hot, usual: nil, now: at(0), timeZone: utc)
        == AskRecorder.Answer(
          sentence: "The heat level is not known right now.", numbers: []))
  }

  @Test("hot: last poll older than 30 s shows no old level as today's")
  func hotStale() {
    var r = AskRecorder(start: at(-7200))
    r.record(poll(0, requests: true, heat: 2))
    #expect(
      r.answer(.hot, usual: nil, now: at(60), timeZone: utc)
        == AskRecorder.Answer(
          sentence: "The heat level is not known right now.",
          numbers: [num("Requests running while hot", "100 %")]))
  }

  // MARK: lastHour

  @Test("lastHour: normal, one event line")
  func lastHourNormal() {
    var r = AskRecorder(start: at(-7200))
    r.add(.serverStarted, at: at(-600))
    r.record(poll(0))
    #expect(
      r.answer(.lastHour, usual: nil, now: at(0), timeZone: utc)
        == AskRecorder.Answer(
          sentence: "1 event was recorded in the last hour: 09:38 server started.",
          numbers: [num("09:38", "server started")]))
  }

  @Test("lastHour: server stopped")
  func lastHourStopped() {
    var r = AskRecorder(start: at(-7200))
    r.add(.serverStarted, at: at(-600))
    r.add(.serverStopped, at: at(-120))
    r.record(poll(0, running: false))
    #expect(
      r.answer(.lastHour, usual: nil, now: at(0), timeZone: utc)
        == AskRecorder.Answer(
          sentence:
            "2 events were recorded in the last hour, the last one at 09:46: server stopped.",
          numbers: [num("09:38", "server started"), num("09:46", "server stopped")]))
  }

  @Test("lastHour: nothing measured yet")
  func lastHourNoPoll() {
    let r = AskRecorder(start: at(-7200))
    #expect(
      r.answer(.lastHour, usual: nil, now: at(0), timeZone: utc)
        == AskRecorder.Answer(
          sentence: "Nothing special was recorded in the last hour.", numbers: []))
  }

  @Test("lastHour: app just started")
  func lastHourJustStarted() {
    var r = AskRecorder(start: at(0))
    r.add(.serverStarted, at: at(0))
    r.record(poll(0))
    #expect(
      r.answer(.lastHour, usual: nil, now: at(0), timeZone: utc)
        == AskRecorder.Answer(
          sentence: "1 event was recorded since 09:48: 09:48 server started.",
          numbers: [num("09:48", "server started")]))
  }

  @Test("lastHour: last poll older than 30 s does not change the events")
  func lastHourStale() {
    var r = AskRecorder(start: at(-7200))
    r.add(.serverStarted, at: at(-60))
    r.record(poll(-60))
    #expect(
      r.answer(.lastHour, usual: nil, now: at(0), timeZone: utc)
        == AskRecorder.Answer(
          sentence: "1 event was recorded in the last hour: 09:47 server started.",
          numbers: [num("09:47", "server started")]))
  }

  @Test("lastHour: 9 events show the latest 8 and say that 1 is missing")
  func lastHourEight() {
    var r = AskRecorder(start: at(-7200))
    // 9 events, one per minute from 09:40 to 09:48; the last hour keeps all 9
    // in the sentence, but only the latest 8 become lines.
    for i in 0...8 {
      r.add(.serverStopped, at: at(-480.0 + 60.0 * Double(i)))
    }
    #expect(
      r.answer(.lastHour, usual: nil, now: at(0), timeZone: utc)
        == AskRecorder.Answer(
          sentence: "9 events were recorded in the last hour, the last one at 09:48: server stopped.",
          numbers: [num("1 earlier event", "not shown")]
            + (1...8).map {
              num(String(format: "09:%02d", 40 + $0), "server stopped")
            }))
  }

  @Test("lastHour: exactly 8 events hide nothing, 11 events hide 3")
  func lastHourHidden() {
    for (count, first) in [(8, "09:40"), (11, "3 earlier events")] {
      var r = AskRecorder(start: at(-7200))
      for i in 0..<count { r.add(.serverStopped, at: at(-480.0 + 30.0 * Double(i))) }
      let numbers = r.answer(.lastHour, usual: nil, now: at(0), timeZone: utc).numbers
      #expect(numbers.first?.label == first)
      #expect(numbers.count == (count == 8 ? 8 : 9))
    }
  }

  @Test("lastHour: every Known text")
  func lastHourKnownTexts() {
    let knowns: [(AskRecorder.Known, String)] = [
      (.serverStarted, "server started"),
      (.serverStopped, "server stopped"),
      (.serverEndedUnexpectedly, "server ended unexpectedly, reason not recorded"),
      (.cacheCleared(lowMemory: true), "Splash Control cleared the cache because of low memory"),
      (.cacheCleared(lowMemory: false), "cache cleared by the user"),
      (.settingsChanged("port 8001"), "settings changed: port 8001"),
    ]
    for (index, known) in knowns.enumerated() {
      var r = AskRecorder(start: at(-7200))
      // A past time, so the event is inside the last hour.
      r.add(known.0, at: at(-60.0 + 10.0 * Double(index)))
      let answer = r.answer(.lastHour, usual: nil, now: at(0), timeZone: utc)
      #expect(answer.numbers.contains(num("09:47", known.1)))
      #expect(answer.sentence.contains(known.1))
    }
  }

  // MARK: memory

  /// A poll with a made-up 64 GB Mac: `other` is what the rest of the machine
  /// uses, so available = 64 - server - other.
  private func memoryPoll(
    _ offset: Double, limit: Double, server: Double, other: Double, peak: Double? = nil
  )
    -> AskRecorder.Poll
  {
    poll(
      offset, limit: UInt64(limit * gb), available: UInt64((64 - server - other) * gb),
      total: UInt64(64 * gb), server: UInt64(server * gb),
      peak: peak.map { UInt64($0 * gb) })
  }

  @Test("memory: normal, the limit fits and can be raised")
  func memoryNormal() {
    var r = AskRecorder(start: at(-7200))
    r.record(memoryPoll(0, limit: 32, server: 30, other: 20))  // available 14 GB
    #expect(
      r.answer(.memory, usual: nil, now: at(0), timeZone: utc)
        == AskRecorder.Answer(
          sentence:
            "Your memory limit of 32 GB fits. It can be raised to at most 44 GB while the other apps are open.",
          numbers: [
            num("Memory limit", "32 GB"), num("Splash uses now", "30 GB"),
            num("Other apps and macOS", "20 GB"), num("This Mac", "64 GB"),
            num("Largest limit that fits", "44 GB"),
          ]))
  }

  @Test("memory: normal, the limit fits and must not be raised")
  func memoryAtCeiling() {
    var r = AskRecorder(start: at(-7200))
    r.record(memoryPoll(0, limit: 44, server: 30, other: 20))
    #expect(
      r.answer(.memory, usual: nil, now: at(0), timeZone: utc).sentence
        == "Your memory limit of 44 GB fits, but do not raise it while the other apps are open.")
  }

  @Test("memory: the limit is too high")
  func memoryTooHigh() {
    var r = AskRecorder(start: at(-7200))
    r.record(memoryPoll(0, limit: 60, server: 40, other: 10))  // available 14 GB
    #expect(
      r.answer(.memory, usual: nil, now: at(0), timeZone: utc)
        == AskRecorder.Answer(
          sentence:
            "Your memory limit is too high while the other apps are open: lower it from 60 to 54 GB.",
          numbers: [
            num("Memory limit", "60 GB"), num("Splash uses now", "40 GB"),
            num("Other apps and macOS", "10 GB"), num("This Mac", "64 GB"),
            num("Largest limit that fits", "54 GB"),
          ]))
  }

  @Test("memory: server stopped")
  func memoryStopped() {
    var r = AskRecorder(start: at(-7200))
    r.record(poll(0, running: false))
    #expect(
      r.answer(.memory, usual: nil, now: at(0), timeZone: utc)
        == AskRecorder.Answer(
          sentence: "It is not known whether your memory limit fits.", numbers: []))
  }

  @Test("memory: nothing measured yet")
  func memoryNoPoll() {
    let r = AskRecorder(start: at(-7200))
    #expect(
      r.answer(.memory, usual: nil, now: at(0), timeZone: utc)
        == AskRecorder.Answer(
          sentence: "It is not known whether your memory limit fits.", numbers: []))
  }

  @Test("memory: app just started with one poll")
  func memoryJustStarted() {
    var r = AskRecorder(start: at(0))
    r.record(memoryPoll(0, limit: 32, server: 30, other: 20))
    #expect(
      r.answer(.memory, usual: nil, now: at(0), timeZone: utc).sentence
        == "Your memory limit of 32 GB fits. It can be raised to at most 44 GB while the other apps are open.")
  }

  @Test("memory: last poll older than 30 s is not known")
  func memoryStale() {
    var r = AskRecorder(start: at(-7200))
    r.record(memoryPoll(0, limit: 32, server: 30, other: 20))
    #expect(
      r.answer(.memory, usual: nil, now: at(60), timeZone: utc)
        == AskRecorder.Answer(
          sentence: "It is not known whether your memory limit fits.", numbers: []))
  }

  // MARK: facts

  private func lines(_ r: AskRecorder, usual: Double? = nil, openToNetwork: Bool? = nil, hasPassword: Bool? = nil, now: Date? = nil) -> [String: [String]] {
    Dictionary(
      uniqueKeysWithValues: r.facts(
        usual: usual, openToNetwork: openToNetwork, hasPassword: hasPassword,
        now: now ?? at(180), timeZone: utc
      ).map { ($0.name, $0.lines) })
  }

  @Test("facts: the recorded speed and its usual comparison")
  func factsSpeed() {
    let r = runningRecorder()
    #expect(
      lines(r, usual: 150)["speed"]!
        == [
          "speed now: 100 output tokens per second in the last 10 minutes, usual is 150: slower than usual",
          "reason for the slow speed now: not proven. This holds for every possible reason, also heat, low memory and other apps: none is confirmed and none is ruled out",
          "what would make the server faster: not worked out",
        ])
  }

  @Test("facts: measured speed without a usual value")
  func factsSpeedNoUsual() {
    let r = runningRecorder()
    #expect(
      lines(r)["speed"]![0]
        == "speed now: 100 output tokens per second in the last 10 minutes, the usual speed is not known yet: not known whether it is slower"
    )
  }

  @Test("facts: nothing measured gives the frozen no-data line")
  func factsSpeedNothing() {
    let r = AskRecorder(start: at(0))
    #expect(
      lines(r, now: at(0))["speed"]!
        == [
          "speed now: not known, nothing was measured in the last 10 minutes",
          "what would make the server faster: not worked out",
        ])
  }

  @Test("facts: slow stretches need a usual value")
  func factsSlowStretches() {
    var r = AskRecorder(start: at(-7200))
    r.record(poll(-360, decodeTokens: 0, decodeMs: 0))
    // Five slow minutes 09:43–09:47 at 120 tok/s, then one fast minute at 300.
    r.record(poll(-300, decodeTokens: 7200, decodeMs: 60_000))
    r.record(poll(-240, decodeTokens: 14_400, decodeMs: 120_000))
    r.record(poll(-180, decodeTokens: 21_600, decodeMs: 180_000))
    r.record(poll(-120, decodeTokens: 28_800, decodeMs: 240_000))
    r.record(poll(-60, decodeTokens: 36_000, decodeMs: 300_000))
    r.record(poll(0, decodeTokens: 66_000, decodeMs: 360_000))
    #expect(
      lines(r, usual: 150)["speed"]!
        == [
          "speed now: 183 output tokens per second in the last 10 minutes, usual is 150: not slower than usual",
          "earlier slow stretch: 09:43 to 09:47, 120 to 120 output tokens per second, back at 09:48 with 500. Its reason: not proven, no possible reason is confirmed and none is ruled out",
          "speed before that: not below usual before 09:43, in the data since 09:42",
          "what would make the server faster: not worked out",
        ])
    // Without a usual value there are no stretches at all.
    #expect(lines(r)["speed"]!.contains { $0.hasPrefix("earlier slow stretch") } == false)
  }

  @Test("facts: heat from the current poll")
  func factsHeat() {
    var r = AskRecorder(start: at(-7200))
    r.record(poll(0, requests: true, heat: 2))
    #expect(lines(r, now: at(0))["heat"]![0] == "heat now: the Mac is hot, level 2 of 4 Heavy")
    // An old poll: the heat level is no longer today's.
    #expect(lines(r, now: at(60))["heat"]![0] == "heat now: not known")
  }

  @Test("facts: memory lines from the current poll")
  func factsMemory() {
    var r = AskRecorder(start: at(-7200))
    r.record(memoryPoll(0, limit: 32, server: 30, other: 20))
    let m = lines(r, now: at(0))["memory"]!
    #expect(
      m[0]
        == "memory limit: fits. If the server used its full limit: limit 32 GB + other apps and system 20 GB = 52 GB of the 64 GB in this Mac. This is the limit plus the other apps, not the memory used now"
    )
    #expect(m[1] == "lower the limit: not needed, because 32 GB fits")
    // An old poll: nothing about the limit is current.
    #expect(lines(r, now: at(60))["memory"]![0] == "memory limit: not known whether it fits")
  }

  @Test("facts: the peak reading reaches the server memory line")
  func factsPeak() {
    var r = AskRecorder(start: at(-7200))
    r.record(memoryPoll(0, limit: 32, server: 30, other: 20, peak: 40))
    #expect(
      lines(r, now: at(0))["memory"]![3]
        == "server memory: 30 GB now. The highest value so far was 40 GB; it is a separate reading and must not be added to anything"
    )
    // No peak reading: the whole line is unknown.
    var noPeak = AskRecorder(start: at(-7200))
    noPeak.record(memoryPoll(0, limit: 32, server: 30, other: 20))
    #expect(lines(noPeak, now: at(0))["memory"]![3] == "server memory: not known")
  }

  @Test("facts: low memory periods, and unknown without any reading")
  func factsLowMemory() {
    var withPressure = AskRecorder(start: at(-7200))
    withPressure.record(poll(0, pressure: "warning"))
    #expect(
      lines(withPressure, now: at(0))["memory"]![2] == "low memory: macOS reported it 1 times: at 09:48"
    )
     var withoutPressure = AskRecorder(start: at(-7200))
    withoutPressure.record(poll(0, pressure: "normal"))
    #expect(lines(withoutPressure, now: at(0))["memory"]!.last == "low memory: macOS reported none")
     var noReading = AskRecorder(start: at(-7200))
    noReading.record(poll(0))
    #expect(lines(noReading, now: at(0))["memory"]!.last == "low memory: not known")
  }

  @Test("facts: starts, stops and unexpected stops come from the events")
  func factsLifecycle() {
    var r = AskRecorder(start: at(-7200))
    r.add(.serverStarted, at: at(-60))
    r.add(.serverStopped, at: at(-50))
    r.add(.serverEndedUnexpectedly, at: at(-40))
    #expect(
      lines(r)["server start and stop"]!
        == [
          "crash: the server ended unexpectedly 1 time, 09:47. Reason: not recorded",
          "other server stops: 09:47. Reason: not recorded",
          "server starts: 09:47",
          "who or what started or stopped the server: not recorded",
          "app and server are separate: a restart of the app is not a restart of the server",
        ])
  }

  @Test("facts: a restart without a stop is a start, never a crash")
  func factsRestartNotCrash() {
    var r = AskRecorder(start: at(-7200))
    r.add(.serverStarted, at: at(-10))  // the app restarted the server: no stop before it
    #expect(
      lines(r)["server start and stop"]!
        == [
          "crash: none recorded", "server starts: 09:47",
          "who or what started or stopped the server: not recorded",
          "app and server are separate: a restart of the app is not a restart of the server",
        ])
  }

  @Test("facts: dataStart is the start, 3 hours ago, or the model change")
  func factsDataStart() {
    // A stretch at 09:43–09:47 with a model change at 09:47.
    var r = AskRecorder(start: at(-7200))
    r.record(poll(-360, decodeTokens: 0, decodeMs: 0))
    r.record(poll(-300, decodeTokens: 7200, decodeMs: 60_000))
    r.record(poll(-240, decodeTokens: 14_400, decodeMs: 120_000))
    r.record(poll(-180, decodeTokens: 21_600, decodeMs: 180_000))
    r.record(poll(-120, decodeTokens: 28_800, decodeMs: 240_000))
    r.record(poll(-60, decodeTokens: 36_000, decodeMs: 300_000))
    r.record(poll(0, model: "m2"))
    // The model change at 09:48 deletes the minutes: no stretch, no speed.
    #expect(
      lines(r, usual: 150, now: at(0))["speed"]!
        == [
          "speed now: not known, nothing was measured in the last 10 minutes",
          "what would make the server faster: not worked out",
        ])
  }

  /// Slow minutes at 100 tok/s from `first` to `last` (seconds, one per minute).
  private func slowMinutes(_ r: inout AskRecorder, model: String, _ first: Double, _ last: Double) {
    for (i, t) in stride(from: first - 60, through: last, by: 60).enumerated() {
      r.record(
        poll(t, model: model, decodeTokens: Double(i) * 6000, decodeMs: Double(i) * 60_000))
    }
  }

  @Test("facts: the data starts at the first poll of the current model")
  func factsDataStartModel() {
    var r = AskRecorder(start: at(-7200))
    r.record(poll(-1200, decodeTokens: 0, decodeMs: 0))
    r.record(poll(-900, model: "m2"))
    slowMinutes(&r, model: "m2", -300, 0)
    #expect(
      lines(r, usual: 150, now: at(0))["speed"]!.contains(
        "speed before that: not below usual before 09:43, in the data since 09:33"))
  }

  @Test("facts: the data starts at most 3 hours ago")
  func factsDataStartWindow() {
    var r = AskRecorder(start: at(-5 * 3600))
    r.record(poll(-4 * 3600, decodeTokens: 0, decodeMs: 0))
    slowMinutes(&r, model: "m", -300, 0)
    #expect(
      lines(r, usual: 150, now: at(0))["speed"]!.contains(
        "speed before that: not below usual before 09:43, in the data since 06:48"))
  }

  @Test("facts: known events count for 24 hours")
  func factsKnownAge() {
    var r = AskRecorder(start: at(-3 * 86_400))
    r.add(.serverStarted, at: at(-25 * 3600))
    r.add(.cacheCleared(lowMemory: true), at: at(-25 * 3600))
    r.add(.serverStarted, at: at(-23 * 3600))
    r.add(.cacheCleared(lowMemory: false), at: at(-3600))
    #expect(
      lines(r, now: at(0))["server start and stop"]!.contains("server starts: 10:48 yesterday"))
    #expect(
      lines(r, now: at(0))["speed"]!.contains(
        "effect of clearing the cache at 08:48: not proven"))
  }

  @Test("facts: polls in the same clock minute add up in one minute")
  func factsSameMinute() {
    var r = AskRecorder(start: at(-7200))
    r.record(poll(0, decodeTokens: 6000, decodeMs: 60_000))
    r.record(poll(10, decodeTokens: 9000, decodeMs: 70_000))
    r.record(poll(20, decodeTokens: 15_000, decodeMs: 80_000))
    // The first poll only anchors the counters; the two later polls land in
    // the 09:48 minute and add up: 9000 tokens over 20 s of decode = 450 tok/s.
    #expect(
      lines(r, usual: 100, now: at(60))["speed"]![0]
        == "speed now: 450 output tokens per second in the last 10 minutes, usual is 100: not slower than usual"
    )
  }

  @Test("facts: the poll that brings a new model adds no speed difference")
  func factsModelChangeNoSpeed() {
    var r = runningRecorder()
    r.record(poll(200, model: "m2", decodeTokens: 24_500, decodeMs: 245_000))
    #expect(
      lines(r, usual: 150, now: at(200))["speed"]![0]
        == "speed now: not known, nothing was measured in the last 10 minutes")
  }

  @Test("facts: the network parameters pass through")
  func factsNetwork() {
    let r = AskRecorder(start: at(-7200))
    #expect(
      lines(r, openToNetwork: false)["network"]! == ["network access: only this Mac can reach the server"]
    )
    #expect(
      lines(r, openToNetwork: true, hasPassword: true)["network"]!
        == ["network access: open to the network, protected by a password"])
    #expect(
      lines(r, openToNetwork: true, hasPassword: false)["network"]!
        == [
          "network access: open to the network without a password, any device that can reach this Mac can use the server"
        ])
    #expect(lines(r)["network"]! == ["network access: not known"])
  }
}