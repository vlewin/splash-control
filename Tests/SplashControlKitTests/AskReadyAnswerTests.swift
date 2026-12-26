import Foundation
import SplashControlKit
import Testing

@Suite("Ask ready answers")
struct AskReadyAnswerTests {
  private let utc = TimeZone(identifier: "UTC")!
  private let base = Date(timeIntervalSince1970: 35280)  // 09:48

  /// base + offset seconds, so the times below read as UTC clock times.
  private func at(_ offset: Double) -> Date { base.addingTimeInterval(offset) }

  // MARK: slow

  @Test("slow: stopped server")
  func slowStopped() {
    #expect(
      AskReadyAnswer.slow(
        serverRunning: false, speed: nil, recent: nil, slowStretches: [], timeZone: utc)
        == "The server is stopped, so there is no speed right now.")
  }

  @Test("slow: nothing measured")
  func slowNil() {
    #expect(
      AskReadyAnswer.slow(
        serverRunning: true, speed: nil, recent: nil, slowStretches: [], timeZone: utc)
        == "Nothing was measured in the last 10 minutes, so the speed is not known.")
  }

  @Test("slow: speed without usual")
  func slowRecent() {
    #expect(
      AskReadyAnswer.slow(
        serverRunning: true, speed: nil, recent: 120, slowStretches: [], timeZone: utc)
        == "It runs at 120 tokens per second. The usual speed is not known yet, so there is nothing to compare it with."
    )
  }

  @Test("slow: slower than usual with whole numbers")
  func slowSlower() {
    let speed = AskFacts.Speed(
      last10MinutesTokens: 200, last10MinutesSeconds: 2, usual: 150, slower: true)
    #expect(
      AskReadyAnswer.slow(
        serverRunning: true, speed: speed, recent: nil, slowStretches: [], timeZone: utc)
        == "It is slower than usual right now: 100 instead of 150 tokens per second. The reason is not proven."
    )
  }

  @Test("slow: not slower, alone and with the latest slow stretch")
  func slowNotSlower() {
    let speed = AskFacts.Speed(
      last10MinutesTokens: 160, last10MinutesSeconds: 1, usual: 150, slower: false)
    #expect(
      AskReadyAnswer.slow(
        serverRunning: true, speed: speed, recent: nil, slowStretches: [], timeZone: utc)
        == "It is not slower than usual right now.")
    // Two stretches: only the latest one is named.
    let stretches = [
      AskFacts.SlowStretch(
        period: AskFacts.Period(start: at(0), end: at(60)),  // 09:48-09:49
        lowest: 12, highest: 20, backAt: nil, backSpeed: nil),
      AskFacts.SlowStretch(
        period: AskFacts.Period(start: at(300), end: at(600)),  // 09:53-09:58
        lowest: 12, highest: 20, backAt: nil, backSpeed: nil),
    ]
    #expect(
      AskReadyAnswer.slow(
        serverRunning: true, speed: speed, recent: nil, slowStretches: stretches, timeZone: utc)
        == "It is not slower than usual right now. It was slower from 09:53 to 09:58, the reason is not proven."
    )
  }

  // MARK: hot

  @Test("hot: unknown")
  func hotUnknown() {
    #expect(
      AskReadyAnswer.hot(nil) == "The heat level is not known right now.")
  }

  @Test("hot: hot with model work and without")
  func hotHot() {
    let busy = AskFacts.Heat(
      level: 2, hot: true, hotSharePercent: 84, likelyModelWork: true)
    #expect(
      AskReadyAnswer.hot(busy) == "Your Mac is hot, level 2 Heavy. The likely reason is model work."
    )
    let idle = AskFacts.Heat(
      level: 2, hot: true, hotSharePercent: 30, likelyModelWork: false)
    #expect(
      AskReadyAnswer.hot(idle) == "Your Mac is hot, level 2 Heavy. The reason is not known.")
  }

  @Test("hot: not hot, alone and with an earlier hot time")
  func hotNotHot() {
    let cool = AskFacts.Heat(
      level: 0, hot: false, hotSharePercent: nil, likelyModelWork: false)
    #expect(
      AskReadyAnswer.hot(cool) == "Your Mac is not hot right now.")
    let wasHot = AskFacts.Heat(
      level: 0, hot: false, hotSharePercent: 70, likelyModelWork: true)
    #expect(
      AskReadyAnswer.hot(wasHot)
        == "Your Mac is not hot right now. It was hot earlier, the likely reason was model work."
    )
    let wasHotUnknown = AskFacts.Heat(
      level: 0, hot: false, hotSharePercent: 20, likelyModelWork: false)
    #expect(
      AskReadyAnswer.hot(wasHotUnknown)
        == "Your Mac is not hot right now. It was hot earlier, the reason is not known.")
  }

  // MARK: memory

  @Test("memory: all five texts")
  func memoryTexts() {
    #expect(
      AskReadyAnswer.memory(nil, limitGB: 32)
        == "It is not known whether your memory limit fits.")
    #expect(
      AskReadyAnswer.memory(
        AskFacts.Memory(otherGB: 8, fits: false, largestLimitGB: 40), limitGB: 48)
        == "Your memory limit is too high while the other apps are open: lower it from 48 to 40 GB."
    )
    #expect(
      AskReadyAnswer.memory(
        AskFacts.Memory(otherGB: 8, fits: false, largestLimitGB: 0), limitGB: 32)
        == "No memory limit fits while the other apps are open.")
    #expect(
      AskReadyAnswer.memory(
        AskFacts.Memory(otherGB: 8, fits: true, largestLimitGB: 44), limitGB: 32)
        == "Your memory limit of 32 GB fits. It can be raised to at most 44 GB while the other apps are open."
    )
    #expect(
      AskReadyAnswer.memory(
        AskFacts.Memory(otherGB: 8, fits: true, largestLimitGB: 40), limitGB: 40)
        == "Your memory limit of 40 GB fits, but do not raise it while the other apps are open.")
  }

  // MARK: lastHour

  private func event(_ offset: Double, _ text: String) -> AskFacts.Event {
    AskFacts.Event(time: at(offset), text: text)
  }

  @Test("lastHour: nothing special, in the last hour")
  func lastHourNone() {
    #expect(
      AskReadyAnswer.lastHour(
        events: [], now: at(0), dataStart: at(-7200), timeZone: utc)
        == "Nothing special was recorded in the last hour.")
  }

  @Test("lastHour: one event with its time")
  func lastHourOne() {
    #expect(
      AskReadyAnswer.lastHour(
        events: [event(-480, "cache cleared")],  // 09:40
        now: at(0), dataStart: at(-7200), timeZone: utc)
        == "1 event was recorded in the last hour: 09:40 cache cleared.")
  }

  @Test("lastHour: several events, count and the last one, unsorted input")
  func lastHourSeveral() {
    let events = [
      event(0, "server restarted"),
      event(-480, "cache cleared"),
      event(-120, "model loaded"),
    ]
    #expect(
      AskReadyAnswer.lastHour(
        events: events, now: at(0), dataStart: at(-7200), timeZone: utc)
        == "3 events were recorded in the last hour, the last one at 09:48: server restarted.")
  }

  @Test("lastHour: window edge, 3600 s old is out, now is in")
  func lastHourEdges() {
    let events = [
      event(-3600, "old edge"),  // exactly 3600 s old: out
      event(-3599, "in edge"),
      event(0, "now"),  // exactly now: in
    ]
    #expect(
      AskReadyAnswer.lastHour(
        events: events, now: at(0), dataStart: at(-7200), timeZone: utc)
        == "2 events were recorded in the last hour, the last one at 09:48: now.")
  }

  @Test("lastHour: period is since dataStart when it starts inside the hour")
  func lastHourDataStart() {
    #expect(
      AskReadyAnswer.lastHour(
        events: [event(-1200, "model loaded")],  // 09:28
        now: at(0), dataStart: at(-1200),  // data starts at 09:28, inside the hour
        timeZone: utc)
        == "1 event was recorded since 09:28: 09:28 model loaded.")
  }
}
