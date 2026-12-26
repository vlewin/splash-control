import Foundation
import SplashControlKit
import Testing

@Suite("Ask conclusions")
struct AskConclusionsTests {
  /// One stretch placeholder: the list only counts them, never reads them.
  private let stretch = AskFacts.SlowStretch(
    period: AskFacts.Period(
      start: Date(timeIntervalSince1970: 0),
      end: Date(timeIntervalSince1970: 180)),
    lowest: 12, highest: 20, backAt: nil, backSpeed: nil)

  @Test("speed now: all three texts")
  func speedLines() {
    let slower = AskFacts.Speed(
      last10MinutesTokens: 24, last10MinutesSeconds: 2, usual: 50, slower: true)
    let fine = AskFacts.Speed(
      last10MinutesTokens: 96, last10MinutesSeconds: 2, usual: 50, slower: false)
    #expect(
      AskConclusions.list(
        speed: slower, slowStretches: [], heat: nil, memory: nil, limitGB: 40,
        openToNetwork: false, hasPassword: false, unexpectedStops: nil
      )
      .first == "speed now: slower than usual")
    #expect(
      AskConclusions.list(
        speed: fine, slowStretches: [], heat: nil, memory: nil, limitGB: 40,
        openToNetwork: false, hasPassword: false, unexpectedStops: nil
      )
      .first == "speed now: not slower than usual")
    #expect(
      AskConclusions.list(
        speed: nil, slowStretches: [], heat: nil, memory: nil, limitGB: 40,
        openToNetwork: false, hasPassword: false, unexpectedStops: nil
      )
      .first == "speed now: not known, nothing was measured in the last 10 minutes")
  }

  @Test("slow stretch reason: only with a stretch, and only that one line")
  func slowStretchReason() {
    let withStretch = AskConclusions.list(
      speed: nil, slowStretches: [stretch], heat: nil, memory: nil, limitGB: 40,
      openToNetwork: false, hasPassword: false, unexpectedStops: nil)
    #expect(
      withStretch.contains("reason for the earlier slow stretch: not proven"))
    let without = AskConclusions.list(
      speed: nil, slowStretches: [], heat: nil, memory: nil, limitGB: 40,
      openToNetwork: false, hasPassword: false, unexpectedStops: nil)
    #expect(
      !without.contains("reason for the earlier slow stretch: not proven"))
  }

  @Test("heat now: hot with word, not hot, and unknown")
  func heatLines() {
    let hot = AskFacts.Heat(
      level: 2, hot: true, hotSharePercent: nil, likelyModelWork: false)
    #expect(
      AskConclusions.list(
        speed: nil, slowStretches: [], heat: hot, memory: nil, limitGB: 40,
        openToNetwork: false, hasPassword: false, unexpectedStops: nil
      )
      .contains("heat now: the Mac is hot, level 2 Heavy"))
    let cool = AskFacts.Heat(
      level: 0, hot: false, hotSharePercent: nil,
      likelyModelWork: false)
    #expect(
      AskConclusions.list(
        speed: nil, slowStretches: [], heat: cool, memory: nil, limitGB: 40,
        openToNetwork: false, hasPassword: false, unexpectedStops: nil
      )
      .contains("heat now: the Mac is not hot"))
    #expect(
      AskConclusions.list(
        speed: nil, slowStretches: [], heat: nil, memory: nil, limitGB: 40,
        openToNetwork: false, hasPassword: false, unexpectedStops: nil
      )
      .contains("heat now: not known"))
  }

  @Test("heat reason: model work with share, not known, or left out")
  func heatReason() {
    let busy = AskFacts.Heat(
      level: 2, hot: true, hotSharePercent: 84, likelyModelWork: true)
    #expect(
      AskConclusions.list(
        speed: nil, slowStretches: [], heat: busy, memory: nil, limitGB: 40,
        openToNetwork: false, hasPassword: false, unexpectedStops: nil
      )
      .contains(
        "likely reason for the heat: model work, requests were running for 84 percent of the hot time"
      ))
    // Share known but not model work.
    let idleShare = AskFacts.Heat(
      level: 2, hot: true, hotSharePercent: 30, likelyModelWork: false)
    #expect(
      AskConclusions.list(
        speed: nil, slowStretches: [], heat: idleShare, memory: nil, limitGB: 40,
        openToNetwork: false, hasPassword: false, unexpectedStops: nil
      )
      .contains("reason for the heat: not known"))
    // Hot without a share.
    let hotNoShare = AskFacts.Heat(
      level: 2, hot: true, hotSharePercent: nil, likelyModelWork: false)
    #expect(
      AskConclusions.list(
        speed: nil, slowStretches: [], heat: hotNoShare, memory: nil, limitGB: 40,
        openToNetwork: false, hasPassword: false, unexpectedStops: nil
      )
      .contains("reason for the heat: not known"))
    // Not hot and without a share: the line is left out entirely.
    let coolNoShare = AskFacts.Heat(
      level: 0, hot: false, hotSharePercent: nil, likelyModelWork: false)
    let lines = AskConclusions.list(
      speed: nil, slowStretches: [], heat: coolNoShare, memory: nil, limitGB: 40,
      openToNetwork: false, hasPassword: false, unexpectedStops: nil)
    #expect(!lines.contains { $0.hasPrefix("likely reason for the heat:") })
    #expect(!lines.contains { $0.hasPrefix("reason for the heat:") })
    // heat nil: also no reason line.
    let nilHeat = AskConclusions.list(
      speed: nil, slowStretches: [], heat: nil, memory: nil, limitGB: 40,
      openToNetwork: false, hasPassword: false, unexpectedStops: nil)
    #expect(!nilHeat.contains { $0.hasPrefix("likely reason for the heat:") })
    #expect(!nilHeat.contains { $0.hasPrefix("reason for the heat:") })
  }

  @Test("heat from other apps: always the fixed line")
  func otherHeat() {
    let lines = AskConclusions.list(
      speed: nil, slowStretches: [], heat: nil, memory: nil, limitGB: 40,
      openToNetwork: false, hasPassword: false, unexpectedStops: nil)
    #expect(
      lines.contains(
        "heat from other apps and room temperature: not measured, so the app cannot say whether they add heat"
      ))
  }

  @Test("memory limit: all five texts")
  func memoryLines() {
    func memoryLine(_ memory: AskFacts.Memory?, limit: Double = 32) -> String? {
      AskConclusions.list(
        speed: nil, slowStretches: [], heat: nil, memory: memory, limitGB: limit,
        openToNetwork: false, hasPassword: false, unexpectedStops: nil
      )
      .first { $0.hasPrefix("memory limit:") }
    }
    // Too high, largest limit usable.
    #expect(
      memoryLine(
        AskFacts.Memory(otherGB: 8, fits: false, largestLimitGB: 40), limit: 48)
        == "memory limit: too high while the other apps are open, lower it from 48 to 40 GB")
    // Too high, nothing fits.
    #expect(
      memoryLine(
        AskFacts.Memory(otherGB: 8, fits: false, largestLimitGB: 0))
        == "memory limit: no limit fits while the other apps are open")
    // Fits, can be raised.
    #expect(
      memoryLine(
        AskFacts.Memory(otherGB: 8, fits: true, largestLimitGB: 40))
        == "memory limit: 32 GB fits, it can be raised to at most 40 GB while the other apps are open"
    )
    // Fits, must not be raised.
    #expect(
      memoryLine(
        AskFacts.Memory(otherGB: 8, fits: true, largestLimitGB: 32))
        == "memory limit: 32 GB fits and must not be raised while the other apps are open")
    // Unknown.
    #expect(memoryLine(nil) == "memory limit: not known")
  }

  @Test("memory limit: 40.4 with largest 40 reads one decimal")
  func memoryDecimal() {
    let lines = AskConclusions.list(
      speed: nil, slowStretches: [], heat: nil,
      memory: AskFacts.Memory(otherGB: 8, fits: false, largestLimitGB: 40),
      limitGB: 40.4, openToNetwork: false, hasPassword: false,
      unexpectedStops: nil)
    #expect(
      lines.contains(
        "memory limit: too high while the other apps are open, lower it from 40.4 to 40 GB"))
  }

  @Test("network access: all three texts")
  func networkLines() {
    func networkLine(_ open: Bool, _ password: Bool) -> String {
      AskConclusions.list(
        speed: nil, slowStretches: [], heat: nil, memory: nil, limitGB: 40,
        openToNetwork: open, hasPassword: password, unexpectedStops: nil
      )
      .first { $0.hasPrefix("network access:") }!
    }
    #expect(
      networkLine(true, false)
        == "network access: open to the network without a password, any device that can reach this Mac can use the server"
    )
    #expect(
      networkLine(true, true)
        == "network access: open to the network, protected by a password")
    #expect(
      networkLine(false, false)
        == "network access: only this Mac can reach the server")
    #expect(
      networkLine(false, true)
        == "network access: only this Mac can reach the server")
  }

  @Test("crash: none, 1, 2 times, unknown")
  func crashLines() {
    func crashLine(_ stops: Int?) -> String {
      AskConclusions.list(
        speed: nil, slowStretches: [], heat: nil, memory: nil, limitGB: 40,
        openToNetwork: false, hasPassword: false, unexpectedStops: stops
      )
      .last!
    }
    #expect(crashLine(0) == "crash: none recorded")
    #expect(crashLine(1) == "crash: the server ended unexpectedly 1 time")
    #expect(crashLine(2) == "crash: the server ended unexpectedly 2 times")
    #expect(crashLine(5) == "crash: the server ended unexpectedly 5 times")
    #expect(crashLine(nil) == "crash: not known")
  }

  @Test("one complete list in the right order")
  func fullList() {
    let lines = AskConclusions.list(
      speed: AskFacts.Speed(
        last10MinutesTokens: 24, last10MinutesSeconds: 2, usual: 50, slower: true),
      slowStretches: [stretch],
      heat: AskFacts.Heat(
        level: 2, hot: true, hotSharePercent: 84, likelyModelWork: true),
      memory: AskFacts.Memory(otherGB: 8, fits: false, largestLimitGB: 40),
      limitGB: 48, openToNetwork: true, hasPassword: false, unexpectedStops: 0)
    #expect(
      lines == [
        "speed now: slower than usual",
        "reason for the earlier slow stretch: not proven",
        "heat now: the Mac is hot, level 2 Heavy",
        "likely reason for the heat: model work, requests were running for 84 percent of the hot time",
        "heat from other apps and room temperature: not measured, so the app cannot say whether they add heat",
        "memory limit: too high while the other apps are open, lower it from 48 to 40 GB",
        "network access: open to the network without a password, any device that can reach this Mac can use the server",
        "crash: none recorded",
      ])
  }

  @Test("no line claims memory loss or a cause")
  func bannedWords() {
    let inputs: [(AskFacts.Heat?, AskFacts.Memory?, Int?, Bool, Bool)] = [
      (nil, nil, nil, false, false),
      (
        AskFacts.Heat(level: 2, hot: true, hotSharePercent: 84, likelyModelWork: true),
        AskFacts.Memory(otherGB: 8, fits: false, largestLimitGB: 40), 3, true, false
      ),
      (
        AskFacts.Heat(level: 0, hot: false, hotSharePercent: nil, likelyModelWork: false),
        AskFacts.Memory(otherGB: 8, fits: true, largestLimitGB: 40), 1, true, true
      ),
    ]
    for (heat, memory, stops, open, password) in inputs {
      let lines = AskConclusions.list(
        speed: AskFacts.Speed(
          last10MinutesTokens: 24, last10MinutesSeconds: 2, usual: 50, slower: true),
        slowStretches: [stretch], heat: heat, memory: memory, limitGB: 48,
        openToNetwork: open, hasPassword: password, unexpectedStops: stops)
      for line in lines {
        #expect(!line.contains("ran out of memory"))
        #expect(!line.contains("because"))
      }
    }
  }
}
