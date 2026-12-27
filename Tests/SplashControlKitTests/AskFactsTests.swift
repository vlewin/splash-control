import Foundation
import SplashControlKit
import Testing

@Suite("Ask facts")
struct AskFactsTests {
  private let utc = TimeZone(secondsFromGMT: 0)!

  private func at(_ h: Int, _ m: Int, _ s: Int = 0, day: Int = 15) -> Date {
    var c = DateComponents()
    c.year = 2026
    c.month = 1
    c.day = day
    c.hour = h
    c.minute = m
    c.second = s
    c.timeZone = utc
    return Calendar(identifier: .gregorian).date(from: c)!
  }

  /// A measured slow minute (usual 50, floor 45): tokens 24 over 2 s = 12/s.
  private func slow(_ time: Date, tokens: Double = 24) -> AskFacts.Minute {
    AskFacts.Minute(time: time, decodeTokens: tokens, decodeSeconds: 2)
  }

  /// A measured fast minute: 96 tokens over 2 s = 48/s, at or above the floor.
  private func fast(_ time: Date) -> AskFacts.Minute {
    AskFacts.Minute(time: time, decodeTokens: 96, decodeSeconds: 2)
  }

  @Test("minute speed is tokens over seconds, nil when either is 0 or less")
  func minuteSpeed() {
    #expect(AskFacts.Minute(time: at(9, 0), decodeTokens: 24, decodeSeconds: 2).speed == 12)
    #expect(AskFacts.Minute(time: at(9, 0), decodeTokens: 0, decodeSeconds: 2).speed == nil)
    #expect(AskFacts.Minute(time: at(9, 0), decodeTokens: 24, decodeSeconds: 0).speed == nil)
    #expect(AskFacts.Minute(time: at(9, 0), decodeTokens: -1, decodeSeconds: 2).speed == nil)
  }

  @Test("speed picture: window, nil cases, slower only below 90 %")
  func speedPicture() {
    let now = at(10, 0)
    // Empty input and non-positive usual: no answer.
    #expect(AskFacts.speed(minutes: [], now: now, usual: 50) == nil)
    #expect(AskFacts.speed(minutes: [slow(at(9, 55))], now: now, usual: 0) == nil)
    #expect(AskFacts.speed(minutes: [slow(at(9, 55))], now: now, usual: -1) == nil)
    // 9:51 is 540 s before 10:00, inside the 600 s window; 9:49 is 660 s
    // back and outside it.
    let inWindow = AskFacts.speed(minutes: [slow(at(9, 51))], now: now, usual: 40)
    let outOfWindow = AskFacts.speed(minutes: [slow(at(9, 49))], now: now, usual: 40)
    #expect(outOfWindow == nil)
    #expect(inWindow?.slower == true)
    #expect(inWindow?.last10MinutesTokens == 24)
    // Exactly 90 % is not slower.
    let exact = AskFacts.speed(
      minutes: [AskFacts.Minute(time: at(9, 55), decodeTokens: 45, decodeSeconds: 1)],
      now: now, usual: 50)
    #expect(exact?.slower == false)
    // Unsorted input is fine: the window picks by time, not order.
    let unsorted = AskFacts.speed(
      minutes: [slow(at(9, 56)), slow(at(9, 51))], now: now, usual: 40)
    #expect(unsorted?.last10MinutesTokens == 48)
    #expect(unsorted?.last10MinutesSeconds == 4)
  }

  @Test("slow stretches: 180 s counts, 120 s does not, exactly 90 % is not slow")
  func stretchLength() {
    #expect(AskFacts.slowStretches(minutes: [], usual: 50) == [])
    // Exactly 90 % of usual: not below the floor, no stretch at all.
    let exact90 = AskFacts.Minute(time: at(9, 30), decodeTokens: 90, decodeSeconds: 2)
    #expect(AskFacts.slowStretches(minutes: [exact90], usual: 50) == [])
    // 180 s span counts.
    let kept = AskFacts.slowStretches(
      minutes: [slow(at(9, 30)), slow(at(9, 31)), slow(at(9, 32)), slow(at(9, 33))],
      usual: 50)
    #expect(kept.count == 1)
    #expect(kept[0].period == AskFacts.Period(start: at(9, 30), end: at(9, 33)))
    // 120 s span does not.
    let dropped = AskFacts.slowStretches(
      minutes: [slow(at(9, 30)), slow(at(9, 31)), slow(at(9, 32))], usual: 50)
    #expect(dropped == [])
  }

  @Test("slow stretches: gaps of 60 s join, more splits; unmeasured minute is not a return")
  func stretchJoining() {
    // Gap of exactly 60 s between slow minutes joins into one 180 s stretch.
    let joined = AskFacts.slowStretches(
      minutes: [slow(at(9, 30)), slow(at(9, 31)), slow(at(9, 32)), slow(at(9, 33))],
      usual: 50)
    #expect(joined.count == 1)
    // A 120 s gap splits; both halves are under 180 s, so nothing is kept.
    let split = AskFacts.slowStretches(
      minutes: [slow(at(9, 30)), slow(at(9, 31)), slow(at(9, 34)), slow(at(9, 35))],
      usual: 50)
    #expect(split == [])
    // Two full halves separated by a 120 s gap stay two stretches.
    let twoHalves = AskFacts.slowStretches(
      minutes: [
        slow(at(9, 30)), slow(at(9, 31)), slow(at(9, 32)), slow(at(9, 33)),
        slow(at(9, 36)), slow(at(9, 37)), slow(at(9, 38)), slow(at(9, 39)),
      ],
      usual: 50)
    #expect(twoHalves.count == 2)
    #expect(twoHalves[0].period.start == at(9, 30))
    #expect(twoHalves[0].period.end == at(9, 33))
    #expect(twoHalves[1].period.start == at(9, 36))
    // backAt: an idle (unmeasured) minute is never "speed back"; the first
    // later measured minute at or above the floor is.
    let withBack = AskFacts.slowStretches(
      minutes: [slow(at(9, 30)), slow(at(9, 31)), slow(at(9, 32)), slow(at(9, 33)),
        AskFacts.Minute(time: at(9, 34), decodeTokens: 0, decodeSeconds: 2),
        fast(at(9, 35))],
      usual: 50)
    #expect(withBack.count == 1)
    #expect(withBack[0].backAt == at(9, 35))
    #expect(withBack[0].backSpeed == 48)
    // No return measured: backAt and backSpeed stay nil.
    #expect(withBack.first?.period.end == at(9, 33))
    let noBack = AskFacts.slowStretches(
      minutes: [slow(at(9, 30)), slow(at(9, 31)), slow(at(9, 32)), slow(at(9, 33))],
      usual: 50)
    #expect(noBack[0].backAt == nil)
    #expect(noBack[0].backSpeed == nil)
    #expect(noBack[0].lowest == 12)
    #expect(noBack[0].highest == 12)
  }

  @Test("low memory periods: nil and normal are out, 180 s joins, 181 s splits")
  func lowMemory() {
    #expect(AskFacts.lowMemoryPeriods(samples: []) == [])
    #expect(
      AskFacts.lowMemoryPeriods(
        samples: [
          AskFacts.Sample(time: at(9, 0), heatLevel: nil, activeRequests: nil,
            memoryPressure: nil),
          AskFacts.Sample(time: at(9, 1), heatLevel: nil, activeRequests: nil,
            memoryPressure: "normal"),
        ]) == [])
    func pressured(_ t: Date) -> AskFacts.Sample {
      AskFacts.Sample(time: t, heatLevel: nil, activeRequests: nil, memoryPressure: "warning")
    }
    // Exactly 180 s apart joins.
    let joined = AskFacts.lowMemoryPeriods(samples: [pressured(at(9, 0)), pressured(at(9, 3))])
    #expect(joined == [AskFacts.Period(start: at(9, 0), end: at(9, 3))])
    // 181 s apart splits.
    let split = AskFacts.lowMemoryPeriods(
      samples: [pressured(at(9, 0)), pressured(at(9, 3, 1))])
    #expect(split == [
      AskFacts.Period(start: at(9, 0), end: at(9, 0)),
      AskFacts.Period(start: at(9, 3, 1), end: at(9, 3, 1)),
    ])
    // Unsorted input gives the same periods.
    #expect(
      AskFacts.lowMemoryPeriods(samples: [pressured(at(9, 3)), pressured(at(9, 0))])
        == [AskFacts.Period(start: at(9, 0), end: at(9, 3))])
  }

  @Test("heat: nil without a known level, share counts only known readings")
  func heatFacts() {
    #expect(
      AskFacts.heat(samples: [
        AskFacts.Sample(time: at(9, 0), heatLevel: nil, activeRequests: 3,
          memoryPressure: nil),
      ]) == nil)
    func sample(_ t: Date, _ level: Int?, _ requests: Int?) -> AskFacts.Sample {
      AskFacts.Sample(time: t, heatLevel: level, activeRequests: requests,
        memoryPressure: nil)
    }
    // All cool: not hot, no share.
    let cool = AskFacts.heat(samples: [sample(at(9, 0), 0, 5), sample(at(9, 1), nil, 2)])
    #expect(cool == AskFacts.Heat(level: 0, hot: false, hotSharePercent: nil,
      likelyModelWork: false))
    // Hot but no requests reading at all: no share, not model work.
    let noReadings = AskFacts.heat(samples: [sample(at(9, 0), 2, nil)])
    #expect(noReadings == AskFacts.Heat(level: 2, hot: true, hotSharePercent: nil,
      likelyModelWork: false))
    // Hot samples with unknown requests leave the sample out of the share:
    // five hot, four scored, three busy -> 75 %.
    let mixed = AskFacts.heat(samples: [
      sample(at(9, 0), 1, 4), sample(at(9, 1), 2, 0), sample(at(9, 2), 1, 2),
      sample(at(9, 3), 2, nil), sample(at(9, 4), 3, 1),
    ])
    #expect(mixed == AskFacts.Heat(level: 3, hot: true, hotSharePercent: 75,
      likelyModelWork: true))
    // One of three busy: 33 %, not model work.
    let third = AskFacts.heat(samples: [
      sample(at(9, 0), 1, 3), sample(at(9, 1), 2, 0), sample(at(9, 2), 1, 0),
    ])
    #expect(third == AskFacts.Heat(level: 1, hot: true, hotSharePercent: 33,
      likelyModelWork: false))
    // Rounding: 2 of 3 = 66.67 % reads 67.
    let rounding = AskFacts.heat(samples: [
      sample(at(9, 0), 1, 1), sample(at(9, 1), 2, 2), sample(at(9, 2), 1, 0),
    ])
    #expect(rounding?.hotSharePercent == 67)
    // The level is the last known one, even from unsorted input.
    let lastKnown = AskFacts.heat(samples: [
      sample(at(9, 5), 3, 1), sample(at(9, 0), 1, 1),
    ])
    #expect(lastKnown?.level == 3)
    // 60 % exactly: 3 of 5 scored.
    let exactlySixty = AskFacts.heat(samples: [
      sample(at(9, 0), 1, 1), sample(at(9, 1), 1, 1), sample(at(9, 2), 2, 1),
      sample(at(9, 3), 2, 0), sample(at(9, 4), 3, 0),
    ])
    #expect(exactlySixty == AskFacts.Heat(level: 3, hot: true, hotSharePercent: 60,
      likelyModelWork: true))
  }

  @Test("memory: other never below 0, limit plus other equals total fits")
  func memoryFit() {
    // 16 GB total, server 4, available 8: other = 4; limit 12 fits exactly.
    let fits = AskFacts.memory(limitGB: 12, serverUsesGB: 4, totalGB: 16, availableGB: 8)
    #expect(fits == AskFacts.Memory(otherGB: 4, fits: true, largestLimitGB: 12))
    let tooBig = AskFacts.memory(limitGB: 13, serverUsesGB: 4, totalGB: 16, availableGB: 8)
    #expect(tooBig == AskFacts.Memory(otherGB: 4, fits: false, largestLimitGB: 12))
    // Available above total: other clamps to 0, largest is the total.
    let clamped = AskFacts.memory(limitGB: 16, serverUsesGB: 4, totalGB: 16, availableGB: 20)
    #expect(clamped == AskFacts.Memory(otherGB: 0, fits: true, largestLimitGB: 16))
    // Largest limit floors, never below 0.
    let floored = AskFacts.memory(limitGB: 20, serverUsesGB: 0, totalGB: 15.5, availableGB: 15.5)
    #expect(floored.largestLimitGB == 15)
    #expect(floored.otherGB == 0)
    let negative = AskFacts.memory(limitGB: 8, serverUsesGB: 20, totalGB: 16, availableGB: 4)
    #expect(negative.otherGB == 0)
    #expect(negative.largestLimitGB == 16)
  }

  @Test("events: one full list, known events sorted among the calculated ones")
  func fullEventList() {
    let samples = [
      // Heat rises at 09:15.
      AskFacts.Sample(time: at(9, 15), heatLevel: 2, activeRequests: 4,
        memoryPressure: nil),
      // Low memory on and off 09:20–09:22.
      AskFacts.Sample(time: at(9, 20), heatLevel: nil, activeRequests: nil,
        memoryPressure: "warning"),
      AskFacts.Sample(time: at(9, 22), heatLevel: nil, activeRequests: nil,
        memoryPressure: "warning"),
    ]
    let minutes = [
      // Slow 09:30–09:33 (varying speeds), idle 09:34, back at 09:35.
      slow(at(9, 30), tokens: 24), slow(at(9, 31), tokens: 30),
      slow(at(9, 32), tokens: 36), slow(at(9, 33), tokens: 40),
      AskFacts.Minute(time: at(9, 34), decodeTokens: 0, decodeSeconds: 2),
      fast(at(9, 35)),
    ]
    let known = [
      AskFacts.Event(time: at(9, 0), text: "server stopped"),
      AskFacts.Event(time: at(9, 5), text: "server started"),
      AskFacts.Event(time: at(9, 10), text: "app restarted"),
      AskFacts.Event(time: at(9, 50), text: "cache cleared"),
    ]
    let list = AskFacts.events(samples: samples, minutes: minutes, usual: 50,
      known: known, timeZone: utc)
    #expect(
      AskFacts.numbered(list, timeZone: utc) == [
        "1. 09:00 server stopped",
        "2. 09:05 server started",
        "3. 09:10 app restarted",
        "4. 09:15 heat first reached level 2 Heavy",
        "5. 09:20 macOS reported low memory, on and off until 09:22",
        "6. 09:30 speed fell below usual until 09:33: 12 to 20 tokens per second",
        "7. 09:35 speed back to 48 tokens per second",
        "8. 09:50 cache cleared",
      ])
  }

  @Test("events: equal times keep known events first; empty input is empty")
  func equalTimes() {
    #expect(
      AskFacts.events(samples: [], minutes: [], usual: 50, known: [], timeZone: utc) == [])
    #expect(AskFacts.numbered([], timeZone: utc) == [])
    let known = AskFacts.Event(time: at(9, 30), text: "app restarted")
    let stretch = AskFacts.events(
      samples: [],
      minutes: [slow(at(9, 30)), slow(at(9, 31)), slow(at(9, 32)), slow(at(9, 33))],
      usual: 50, known: [known], timeZone: utc)
    #expect(stretch.first?.text == "app restarted")
    // No measured return: one "not back yet" line and nothing else.
    #expect(
      AskFacts.numbered(stretch, timeZone: utc) == [
        "1. 09:30 app restarted",
        "2. 09:30 speed fell below usual and is not back yet: 12 to 12 tokens per second",
      ])
  }

  @Test("events: two slow stretches with idle time between them share one speed back")
  func sharedSpeedBack() {
    let minutes = [30, 31, 32, 33, 36, 37, 38, 39].map { slow(at(9, $0)) } + [fast(at(9, 40))]
    let list = AskFacts.events(samples: [], minutes: minutes, usual: 50, known: [], timeZone: utc)
    #expect(
      AskFacts.numbered(list, timeZone: utc) == [
        "1. 09:30 speed fell below usual until 09:33: 12 to 12 tokens per second",
        "2. 09:36 speed fell below usual until 09:39: 12 to 12 tokens per second",
        "3. 09:40 speed back to 48 tokens per second",
      ])
  }

  @Test("events: low memory in one minute has no time; a list can cross midnight")
  func midnightAndSameMinute() {
    func pressured(_ t: Date) -> AskFacts.Sample {
      AskFacts.Sample(time: t, heatLevel: nil, activeRequests: nil, memoryPressure: "warn")
    }
    // Start and end in the same minute: no "on and off" time.
    let sameMinute = AskFacts.events(
      samples: [pressured(at(9, 56)), pressured(at(9, 56, 40))], minutes: [], usual: 50,
      known: [], timeZone: utc)
    #expect(sameMinute == [
      AskFacts.Event(time: at(9, 56), text: "macOS reported low memory"),
    ])
    // 23:58 to 00:01 next day: one joined period, times crossing midnight.
    let crossing = AskFacts.events(
      samples: [pressured(at(23, 58)), pressured(at(0, 1, day: 16))], minutes: [],
      usual: 50,
      known: [AskFacts.Event(time: at(23, 55), text: "server started")], timeZone: utc)
    #expect(
      AskFacts.numbered(crossing, timeZone: utc) == [
        "1. 23:55 server started",
        "2. 23:58 macOS reported low memory, on and off until 00:01",
      ])
  }
}