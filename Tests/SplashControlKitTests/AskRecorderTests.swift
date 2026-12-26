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
    server: UInt64? = nil
  ) -> AskRecorder.Poll {
    AskRecorder.Poll(
      time: at(offset), serverRunning: running, model: model, decodeTokens: decodeTokens,
      decodeMs: decodeMs, hasRequests: requests, heatLevel: heat, memoryPressure: pressure,
      limitBytes: limit, availableBytes: available, totalBytes: total, serverBytes: server)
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
          numbers: []))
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

  @Test("lastHour: 9 events show only the latest 8")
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
          numbers: (1...8).map {
            num(String(format: "09:%02d", 40 + $0), "server stopped")
          }))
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
  private func memoryPoll(_ offset: Double, limit: Double, server: Double, other: Double)
    -> AskRecorder.Poll
  {
    poll(
      offset, limit: UInt64(limit * gb), available: UInt64((64 - server - other) * gb),
      total: UInt64(64 * gb), server: UInt64(server * gb))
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
}