import Foundation
import SplashControlKit
import Testing

@Suite("Ask conclusions")
struct AskConclusionsTests {
  private let utc = TimeZone(identifier: "UTC")!
  private let day0 = Date(timeIntervalSince1970: 86_400)  // a neutral 00:00 day

  private func t(_ h: Int, _ m: Int = 0) -> Date {
    day0.addingTimeInterval(TimeInterval(h * 3600 + m * 60))
  }

  private func stretch(
    start: Date, end: Date, lowest: Double = 109, highest: Double = 127, backAt: Date? = nil,
    backSpeed: Double? = nil
  ) -> AskFacts.SlowStretch {
    AskFacts.SlowStretch(
      period: AskFacts.Period(start: start, end: end),
      lowest: lowest, highest: highest, backAt: backAt, backSpeed: backSpeed)
  }

  private func groups(
    speed: AskFacts.Speed? = nil, recent: Double? = nil, usual: Double? = nil,
    slowStretches: [AskFacts.SlowStretch] = [], heat: AskFacts.Heat? = nil,
    memory: AskFacts.Memory? = nil, limitGB: Double? = nil, usesGB: Double? = nil,
    peakGB: Double? = nil, totalGB: Double = 0, lowMemory: [AskFacts.Period]? = nil,
    starts: [Date] = [], stops: [Date] = [], unexpectedStops: [Date] = [],
    openToNetwork: Bool? = nil, hasPassword: Bool? = nil, cacheClearedAt: Date? = nil,
    dataStart: Date? = nil, now: Date? = nil
  ) -> [AskConclusions.Group] {
    AskConclusions.groups(
      speed: speed, recent: recent, usual: usual, slowStretches: slowStretches, heat: heat,
      memory: memory, limitGB: limitGB, usesGB: usesGB, peakGB: peakGB, totalGB: totalGB,
      lowMemory: lowMemory, starts: starts, stops: stops, unexpectedStops: unexpectedStops,
      openToNetwork: openToNetwork, hasPassword: hasPassword, cacheClearedAt: cacheClearedAt,
      dataStart: dataStart ?? now ?? day0, now: now ?? day0, timeZone: utc)
  }

  /// The lines of one named group.
  private func lines(_ name: String, _ gs: [AskConclusions.Group]) -> [String] {
    gs.first { $0.name == name }!.lines
  }

  // MARK: speed

  @Test("speed now: usual is known, not slower")
  func speedNotSlower() {
    let gs = groups(
      speed: AskFacts.Speed(last10MinutesTokens: 960, last10MinutesSeconds: 6, usual: 151, slower: false),
      recent: 160, usual: 151)
    #expect(lines("speed", gs)[0]
      == "speed now: 160 output tokens per second in the last 10 minutes, usual is 151: not slower than usual")
  }

  @Test("speed now: slower than usual names the open stretch's start")
  func speedSlowerOpenStretch() {
    let stretch = stretch(start: t(14), end: t(19))
    let ls = lines("speed", groups(
      speed: AskFacts.Speed(last10MinutesTokens: 600, last10MinutesSeconds: 6, usual: 151, slower: true),
      recent: 100, usual: 151, slowStretches: [stretch]))
    #expect(
      ls[0]
        == "speed now: 100 output tokens per second in the last 10 minutes, usual is 151: slower than usual since 14:00"
    )
    #expect(
      ls[1]
        == "reason for the slow speed now: not proven. This holds for every possible reason, also heat, low memory and other apps: none is confirmed and none is ruled out"
    )
  }

  @Test("speed now: slower than usual without an open stretch")
  func speedSlowerNoOpenStretch() {
    let ls = lines("speed", groups(
      speed: AskFacts.Speed(last10MinutesTokens: 600, last10MinutesSeconds: 6, usual: 151, slower: true),
      recent: 100, usual: 151))
    #expect(
      ls[0]
        == "speed now: 100 output tokens per second in the last 10 minutes, usual is 151: slower than usual")
  }

  @Test("speed now: usual not known yet")
  func speedUsualUnknown() {
    #expect(lines("speed", groups(recent: 102))[0]
      == "speed now: 102 output tokens per second in the last 10 minutes, the usual speed is not known yet: not known whether it is slower")
  }

  @Test("speed now: nothing was measured")
  func speedUnknown() {
    #expect(lines("speed", groups())[0]
      == "speed now: not known, nothing was measured in the last 10 minutes")
  }

  @Test("earlier slow stretch: with its recovery")
  func earlierStretchWithBack() {
    let ls = lines("speed", groups(
      slowStretches: [stretch(start: t(9), end: t(13), backAt: t(14), backSpeed: 140)]))
    #expect(
      ls[1]
        == "earlier slow stretch: 09:00 to 13:00, 109 to 127 output tokens per second, back at 14:00 with 140. Its reason: not proven, no possible reason is confirmed and none is ruled out"
    )
  }

  @Test("earlier slow stretch: without a recovery")
  func earlierStretchWithoutBack() {
    let ls = lines("speed", groups(
      slowStretches: [stretch(start: t(9), end: t(13))]))
    #expect(
      ls[1]
        == "earlier slow stretch: 09:00 to 13:00, 109 to 127 output tokens per second. Its reason: not proven, no possible reason is confirmed and none is ruled out"
    )
  }

  @Test("the open slow stretch is not repeated as an earlier one")
  func earlierStretchSkipsCurrent() {
    let stretch = stretch(start: t(14), end: t(19))
    let ls = lines("speed", groups(
      speed: AskFacts.Speed(last10MinutesTokens: 600, last10MinutesSeconds: 6, usual: 151, slower: true),
      recent: 100, usual: 151, slowStretches: [stretch]))
    #expect(ls.filter { $0.hasPrefix("earlier slow stretch") }.isEmpty)
  }

  @Test("speed before that: names the data start")
  func speedBeforeThat() {
    let ls = lines("speed", groups(
      slowStretches: [stretch(start: t(14), end: t(19))], dataStart: t(12)))
    #expect(ls[2] == "speed before that: not below usual before 14:00, in the data since 12:00")
  }

  @Test("speed before that: left out when the data starts with the stretch")
  func speedBeforeThatNotShown() {
    let ls = lines("speed", groups(
      slowStretches: [stretch(start: t(14), end: t(19))], dataStart: t(14)))
    #expect(ls.filter { $0.hasPrefix("speed before that") }.isEmpty)
  }

  @Test("cache cleared: the speed was back before the clear")
  func cacheBackBeforeClear() {
    let ls = lines("speed", groups(
      slowStretches: [stretch(start: t(9), end: t(13), backAt: t(13, 30), backSpeed: 140)],
      cacheClearedAt: t(13, 45)))
    #expect(
      ls[3]
        == "effect of clearing the cache: it did not bring the speed back, the speed was back at 13:30 and the cache was cleared later, at 13:45"
    )
  }

  @Test("cache cleared: not proven without a recovery before the clear")
  func cacheNotProven() {
    let ls = lines("speed", groups(
      slowStretches: [stretch(start: t(9), end: t(13))], cacheClearedAt: t(13, 45)))
    #expect(ls[3] == "effect of clearing the cache at 13:45: not proven")
  }

  @Test("what would make the server faster: always the fixed line")
  func fasterFixedLine() {
    #expect(lines("speed", groups()).last == "what would make the server faster: not worked out")
  }

  // MARK: memory limit

  @Test("memory limit: fits, can be raised")
  func memoryFitsRaisable() {
    let ls = lines("memory", groups(
      memory: AskFacts.Memory(otherGB: 23.6, fits: true, largestLimitGB: 44),
      limitGB: 40, usesGB: 24, peakGB: 26, totalGB: 64))
    #expect(
      ls[0]
        == "memory limit: fits. If the server used its full limit: limit 40 GB + other apps and system 23.6 GB = 63.6 GB of the 64 GB in this Mac. This is the limit plus the other apps, not the memory used now"
    )
    #expect(ls[1] == "lower the limit: not needed, because 40 GB fits")
    #expect(ls[2] == "raise the limit: possible, to at most 44 GB while the other apps are open")
  }

  @Test("memory limit: fits at the largest limit")
  func memoryFitsCeiling() {
    let ls = lines("memory", groups(
      memory: AskFacts.Memory(otherGB: 20, fits: true, largestLimitGB: 32),
      limitGB: 32, totalGB: 64))
    #expect(ls[1] == "lower the limit: not needed, because 32 GB fits")
    #expect(
      ls[2]
        == "raise the limit: no, 32 GB is already the largest limit that fits while the other apps are open"
    )
  }

  @Test("memory limit: too high, a smaller limit fits")
  func memoryTooHighSmallerFits() {
    let ls = lines("memory", groups(
      memory: AskFacts.Memory(otherGB: 23.6, fits: false, largestLimitGB: 40),
      limitGB: 48, totalGB: 64))
    #expect(
      ls[0]
        == "memory limit: too high while the other apps are open. If the server used its full limit: limit 48 GB + other apps and system 23.6 GB = 71.6 GB of the 64 GB in this Mac. This is the limit plus the other apps, not the memory used now"
    )
    #expect(
      ls[1]
        == "lower the limit: yes, from 48 to 40 GB, the largest limit that fits while the other apps are open"
    )
    #expect(ls[2] == "raise the limit: no, it is already too high")
  }

  @Test("memory limit: too high, no limit fits")
  func memoryTooHighNothingFits() {
    let ls = lines("memory", groups(
      memory: AskFacts.Memory(otherGB: 70, fits: false, largestLimitGB: 0),
      limitGB: 48, totalGB: 64))
    #expect(ls[1] == "lower the limit: does not help, no limit fits while the other apps are open")
    #expect(ls[2] == "raise the limit: no, it is already too high")
  }

  @Test("memory limit: not known whether it fits")
  func memoryUnknown() {
    #expect(lines("memory", groups())[0] == "memory limit: not known whether it fits")
  }

  // MARK: server memory

  @Test("server memory: uses and peak known")
  func serverMemoryKnown() {
    #expect(lines("memory", groups(usesGB: 30.1, peakGB: 38.1))[1]
      == "server memory: 30.1 GB now. The highest value so far was 38.1 GB; it is a separate reading and must not be added to anything")
  }

  @Test("server memory: not known without the uses value")
  func serverMemoryUsesUnknown() {
    #expect(lines("memory", groups(peakGB: 38.1))[1] == "server memory: not known")
  }

  @Test("server memory: not known without the peak value")
  func serverMemoryPeakUnknown() {
    #expect(lines("memory", groups(usesGB: 30.1))[1] == "server memory: not known")
  }

  // MARK: low memory

  @Test("low memory: macOS reported none")
  func lowMemoryNone() {
    #expect(lines("memory", groups(lowMemory: []))[2] == "low memory: macOS reported none")
  }

  @Test("low memory: no reading at all")
  func lowMemoryUnknown() {
    #expect(lines("memory", groups())[2] == "low memory: not known")
  }

  @Test("low memory: periods without a slow stretch show no placement")
  func lowMemoryWithoutStretch() {
    let ls = lines("memory", groups(
      lowMemory: [AskFacts.Period(start: t(9), end: t(13))]))
    #expect(ls[2] == "low memory: macOS reported it 1 times: 09:00 to 13:00")
  }

  @Test("low memory: one period before, inside and after the slow stretch")
  func lowMemoryPlacements() {
    let stretch = stretch(start: t(10), end: t(12))
    let periods = [
      AskFacts.Period(start: t(8), end: t(9)),
      AskFacts.Period(start: t(11), end: t(11, 30)),
      AskFacts.Period(start: t(13), end: t(14)),
    ]
    let ls = lines("memory", groups(slowStretches: [stretch], lowMemory: periods))
    #expect(
      ls[2]
        == "low memory: macOS reported it 3 times: 08:00 to 09:00 (before the slow stretch); 11:00 to 11:30 (partly at the same time as the slow stretch); 13:00 to 14:00 (after the slow stretch)"
    )
    #expect(
      ls[3]
        == "reason for the low memory: not proven, no possible reason is confirmed and none is ruled out"
    )
    #expect(
      ls[4] == "low memory as a reason for slow speed: not known, neither confirmed nor ruled out")
  }

  @Test("low memory: without a slow stretch no reason-for-slow-speed line")
  func lowMemoryNoStretchNoSlowLine() {
    #expect(lines("memory", groups(
      lowMemory: [AskFacts.Period(start: t(9), end: t(13))])) == [
      "memory limit: not known whether it fits",
      "server memory: not known",
      "low memory: macOS reported it 1 times: 09:00 to 13:00",
      "reason for the low memory: not proven, no possible reason is confirmed and none is ruled out",
    ])
  }

  @Test("low memory: a period inside a single minute shows one time")
  func lowMemorySameMinute() {
    #expect(lines("memory", groups(
      lowMemory: [AskFacts.Period(start: t(9), end: t(9))]))[2]
      == "low memory: macOS reported it 1 times: at 09:00")
  }

  // MARK: heat

  @Test("heat now: hot level with word")
  func heatHot() {
    #expect(lines("heat", groups(
      heat: AskFacts.Heat(level: 2, hot: true, hotSharePercent: nil, likelyModelWork: false)))[0]
      == "heat now: the Mac is hot, level 2 of 4 Heavy")
  }

  @Test("heat now: not hot without word")
  func heatNotHot() {
    #expect(lines("heat", groups(
      heat: AskFacts.Heat(level: 5, hot: false, hotSharePercent: nil, likelyModelWork: false)))[0]
      == "heat now: the Mac is not hot, level 5 of 4")
  }

  @Test("heat now: not known")
  func heatUnknown() {
    #expect(lines("heat", groups())[0] == "heat now: not known")
  }

  @Test("heat reason: model work with share")
  func heatReasonModelWork() {
    #expect(lines("heat", groups(
      heat: AskFacts.Heat(level: 2, hot: true, hotSharePercent: 84, likelyModelWork: true)))[1]
      == "likely reason for the heat: model work, requests were running for 84 percent of the hot time")
  }

  @Test("heat reason: hot without model work")
  func heatReasonNotKnown() {
    #expect(lines("heat", groups(
      heat: AskFacts.Heat(level: 2, hot: true, hotSharePercent: 30, likelyModelWork: false)))[1]
      == "reason for the heat: not known")
  }

  @Test("heat reason: hot without a share")
  func heatReasonHotNoShare() {
    #expect(lines("heat", groups(
      heat: AskFacts.Heat(level: 2, hot: true, hotSharePercent: nil, likelyModelWork: false)))[1]
      == "reason for the heat: not known")
  }

  @Test("heat reason: not hot and no share leaves the line out")
  func heatReasonOmitted() {
    #expect(lines("heat", groups(
      heat: AskFacts.Heat(level: 0, hot: false, hotSharePercent: nil, likelyModelWork: false))) == [
      "heat now: the Mac is not hot, level 0 of 4 Normal",
      "heat as a reason for slow speed: not known, neither confirmed nor ruled out",
      "what would cool the Mac: not worked out",
    ])
  }

  @Test("heat tail lines: always the fixed two")
  func heatTailLines() {
    let ls = lines("heat", groups())
    #expect(ls[1] == "heat as a reason for slow speed: not known, neither confirmed nor ruled out")
    #expect(ls[2] == "what would cool the Mac: not worked out")
  }

  // MARK: server start and stop

  @Test("crash: none recorded")
  func crashNone() {
    #expect(lines("server start and stop", groups())[0] == "crash: none recorded")
  }

  @Test("crash: one unexpected stop names its time")
  func crashOne() {
    #expect(lines("server start and stop", groups(unexpectedStops: [t(13, 40)]))[0]
      == "crash: the server ended unexpectedly 1 time, 13:40. Reason: not recorded")
  }

  @Test("crash: several unexpected stops count and list")
  func crashSeveral() {
    #expect(lines("server start and stop", groups(
      unexpectedStops: [t(13, 40), t(15), t(16)]))[0]
      == "crash: the server ended unexpectedly 3 times, 13:40, then 15:00, then 16:00. Reason: not recorded")
  }

  @Test("other server stops: listed in order")
  func otherStops() {
    #expect(lines("server start and stop", groups(stops: [t(15), t(14)]))[1]
      == "other server stops: 14:00, then 15:00. Reason: not recorded")
  }

  @Test("server starts: listed in order")
  func startsList() {
    #expect(lines("server start and stop", groups(starts: [t(9, 28), t(8)]))[1]
      == "server starts: 08:00, then 09:28")
  }

  @Test("who or what: shown when anything was recorded")
  func whoWhat() {
    #expect(lines("server start and stop", groups(starts: [t(9)]))[2]
      == "who or what started or stopped the server: not recorded")
  }

  @Test("app and server are separate: always the fixed line")
  func appServerSeparate() {
    #expect(lines("server start and stop", groups())[1]
      == "app and server are separate: a restart of the app is not a restart of the server")
  }

  // MARK: network

  @Test("network access: only this Mac")
  func networkLocalOnly() {
    #expect(lines("network", groups(openToNetwork: false))[0]
      == "network access: only this Mac can reach the server")
  }

  @Test("network access: open, protected by a password")
  func networkOpenPassword() {
    #expect(lines("network", groups(openToNetwork: true, hasPassword: true))[0]
      == "network access: open to the network, protected by a password")
  }

  @Test("network access: open without a password")
  func networkOpenNoPassword() {
    #expect(lines("network", groups(openToNetwork: true, hasPassword: false))[0]
      == "network access: open to the network without a password, any device that can reach this Mac can use the server")
  }

  @Test("network access: not known when openToNetwork is nil")
  func networkUnknownNil() {
    #expect(lines("network", groups())[0] == "network access: not known")
  }

  @Test("network access: not known when the password is nil")
  func networkUnknownPassword() {
    #expect(lines("network", groups(openToNetwork: true, hasPassword: nil))[0]
      == "network access: not known")
  }

  // MARK: other groups

  @Test("other apps and other settings: the fixed lines")
  func otherGroups() {
    #expect(lines("other apps", groups()) == [
      "what single other apps do: not measured",
      "another app as a reason for the heat or the slow speed: not known, neither confirmed nor ruled out",
    ])
    #expect(lines("other settings", groups()) == [
      "effect of the context limit, the requests at once and the GPU limit on speed, heat or memory: not worked out"
    ])
  }

  @Test("all groups in order, empty everything")
  func allGroupsOrder() {
    #expect(groups().map { $0.name }
      == ["speed", "memory", "heat", "server start and stop", "network", "other apps", "other settings"])
  }

  // MARK: recorded data from Appendix B

  @Test("Appendix B first set: every line")
  func appendixBFirstSet() {
    let gs = groups(
      speed: AskFacts.Speed(last10MinutesTokens: 984, last10MinutesSeconds: 6, usual: 151, slower: false),
      recent: 164, usual: 151,
      slowStretches: [
        stretch(start: t(9, 43), end: t(9, 48), lowest: 109, highest: 127, backAt: t(9, 49), backSpeed: 140)
      ],
      heat: AskFacts.Heat(level: 2, hot: true, hotSharePercent: 84, likelyModelWork: true),
      memory: AskFacts.Memory(otherGB: 23.6, fits: false, largestLimitGB: 40),
      limitGB: 48, usesGB: 30.1, peakGB: 38.1, totalGB: 64,
      lowMemory: [
        AskFacts.Period(start: t(9, 39), end: t(9, 43)),
        AskFacts.Period(start: t(9, 46), end: t(9, 51)),
        AskFacts.Period(start: t(9, 54), end: t(9, 56)),
      ],
      starts: [day0.addingTimeInterval(-240), t(9, 28)],  // 23:56 yesterday, then 09:28
      stops: [day0.addingTimeInterval(-300), day0.addingTimeInterval(-240)],  // 23:55, 23:56 yesterday
      unexpectedStops: [],
      openToNetwork: true, hasPassword: false, cacheClearedAt: t(9, 56),
      dataStart: t(9, 28), now: t(10, 6))

    #expect(gs.map { $0.name }
      == ["speed", "memory", "heat", "server start and stop", "network", "other apps", "other settings"])

    #expect(lines("speed", gs) == [
      "speed now: 164 output tokens per second in the last 10 minutes, usual is 151: not slower than usual",
      "earlier slow stretch: 09:43 to 09:48, 109 to 127 output tokens per second, back at 09:49 with 140. Its reason: not proven, no possible reason is confirmed and none is ruled out",
      "speed before that: not below usual before 09:43, in the data since 09:28",
      "effect of clearing the cache: it did not bring the speed back, the speed was back at 09:49 and the cache was cleared later, at 09:56",
      "what would make the server faster: not worked out",
    ])
    #expect(lines("memory", gs) == [
      "memory limit: too high while the other apps are open. If the server used its full limit: limit 48 GB + other apps and system 23.6 GB = 71.6 GB of the 64 GB in this Mac. This is the limit plus the other apps, not the memory used now",
      "lower the limit: yes, from 48 to 40 GB, the largest limit that fits while the other apps are open",
      "raise the limit: no, it is already too high",
      "server memory: 30.1 GB now. The highest value so far was 38.1 GB; it is a separate reading and must not be added to anything",
      "low memory: macOS reported it 3 times: 09:39 to 09:43 (partly at the same time as the slow stretch); 09:46 to 09:51 (partly at the same time as the slow stretch); 09:54 to 09:56 (after the slow stretch)",
      "reason for the low memory: not proven, no possible reason is confirmed and none is ruled out",
      "low memory as a reason for slow speed: not known, neither confirmed nor ruled out",
    ])
    #expect(lines("heat", gs) == [
      "heat now: the Mac is hot, level 2 of 4 Heavy",
      "likely reason for the heat: model work, requests were running for 84 percent of the hot time",
      "heat as a reason for slow speed: not known, neither confirmed nor ruled out",
      "what would cool the Mac: not worked out",
    ])
    #expect(lines("server start and stop", gs) == [
      "crash: none recorded",
      "other server stops: 23:55 yesterday, then 23:56 yesterday. Reason: not recorded",
      "server starts: 23:56 yesterday, then 09:28",
      "who or what started or stopped the server: not recorded",
      "app and server are separate: a restart of the app is not a restart of the server",
    ])
    #expect(lines("network", gs) == [
      "network access: open to the network without a password, any device that can reach this Mac can use the server"
    ])
    #expect(lines("other apps", gs) == [
      "what single other apps do: not measured",
      "another app as a reason for the heat or the slow speed: not known, neither confirmed nor ruled out",
    ])
    #expect(lines("other settings", gs) == [
      "effect of the context limit, the requests at once and the GPU limit on speed, heat or memory: not worked out"
    ])
  }

  @Test("Appendix B second set: the lines that differ")
  func appendixBSecondSet() {
    let gs = groups(
      speed: AskFacts.Speed(last10MinutesTokens: 102, last10MinutesSeconds: 1, usual: 151, slower: true),
      recent: 102, usual: 151,
      slowStretches: [stretch(start: t(14, 12), end: t(14, 19), lowest: 100, highest: 110)],
      heat: AskFacts.Heat(level: 0, hot: false, hotSharePercent: nil, likelyModelWork: false),
      memory: AskFacts.Memory(otherGB: 20, fits: true, largestLimitGB: 44),
      limitGB: 32, usesGB: 24, peakGB: 26, totalGB: 64,
      lowMemory: [],
      starts: [t(13, 41)], unexpectedStops: [t(13, 40)],
      openToNetwork: false, hasPassword: false,
      dataStart: t(12, 30), now: t(14, 30))

    #expect(lines("speed", gs) == [
      "speed now: 102 output tokens per second in the last 10 minutes, usual is 151: slower than usual since 14:12",
      "reason for the slow speed now: not proven. This holds for every possible reason, also heat, low memory and other apps: none is confirmed and none is ruled out",
      "speed before that: not below usual before 14:12, in the data since 12:30",
      "what would make the server faster: not worked out",
    ])
    #expect(lines("memory", gs) == [
      "memory limit: fits. If the server used its full limit: limit 32 GB + other apps and system 20 GB = 52 GB of the 64 GB in this Mac. This is the limit plus the other apps, not the memory used now",
      "lower the limit: not needed, because 32 GB fits",
      "raise the limit: possible, to at most 44 GB while the other apps are open",
      "server memory: 24 GB now. The highest value so far was 26 GB; it is a separate reading and must not be added to anything",
      "low memory: macOS reported none",
    ])
    #expect(lines("heat", gs)[0] == "heat now: the Mac is not hot, level 0 of 4 Normal")
    #expect(lines("server start and stop", gs) == [
      "crash: the server ended unexpectedly 1 time, 13:40. Reason: not recorded",
      "server starts: 13:41",
      "who or what started or stopped the server: not recorded",
      "app and server are separate: a restart of the app is not a restart of the server",
    ])
    #expect(lines("network", gs) == ["network access: only this Mac can reach the server"])
  }
}