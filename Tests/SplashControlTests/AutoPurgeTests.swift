import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

@Test("critical pressure fires at once, even with warningSince nil")
func criticalFiresImmediately() {
  let now = Date()
  #expect(
    AutoPurge.shouldPurge(enabled: true, pressure: "critical", warningSince: nil, now: now,
                          active: false, released: false))
}

@Test("warning fires only after 60 s sustained")
func warningNeedsHold() {
  let now = Date()
  #expect(
    !AutoPurge.shouldPurge(enabled: true, pressure: "warning",
                            warningSince: now.addingTimeInterval(-59), now: now,
                            active: false, released: false),
    "59 s is below the hold")
  #expect(
    AutoPurge.shouldPurge(enabled: true, pressure: "warning",
                            warningSince: now.addingTimeInterval(-AutoPurge.warningHold),
                            now: now, active: false, released: false))
}

@Test("legacy \"warn\" behaves like \"warning\"")
func warnAlias() {
  let now = Date()
  let start = now.addingTimeInterval(-59)
  #expect(
    !AutoPurge.shouldPurge(enabled: true, pressure: "warn", warningSince: start, now: now,
                            active: false, released: false))
  #expect(
    AutoPurge.shouldPurge(enabled: true, pressure: "warn",
                            warningSince: now.addingTimeInterval(-AutoPurge.warningHold),
                            now: now, active: false, released: false))
}

@Test("warning without warningSince, or calm pressure, never purges")
func noPurgeWithoutHold() {
  let now = Date()
  #expect(
    !AutoPurge.shouldPurge(enabled: true, pressure: "warning", warningSince: nil, now: now,
                            active: false, released: false))
  #expect(
    !AutoPurge.shouldPurge(enabled: true, pressure: "normal", warningSince: nil, now: now,
                            active: false, released: false))
  #expect(
    !AutoPurge.shouldPurge(enabled: true, pressure: nil, warningSince: nil, now: now,
                            active: false, released: false))
}

@Test("no purge when off, busy, or already released — even on critical")
func noPurgeWhenNotQualified() {
  let now = Date()
  #expect(
    !AutoPurge.shouldPurge(enabled: false, pressure: "critical", warningSince: nil, now: now,
                            active: false, released: false))
  #expect(
    !AutoPurge.shouldPurge(enabled: true, pressure: "critical", warningSince: nil, now: now,
                            active: true, released: false))
  #expect(
    !AutoPurge.shouldPurge(enabled: true, pressure: "critical", warningSince: nil, now: now,
                            active: false, released: true))
}

@Test("a fresh config defaults to auto-purge off and a 15m idle release")
func freshConfigDefaults() throws {
  let cfg = try JSONDecoder().decode(SplashConfig.self, from: Data("{}".utf8))
  #expect(cfg.autoPurgeOnPressure == false)
  #expect(cfg.idleRelease == "15m")
}
