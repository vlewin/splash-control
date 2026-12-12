import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

@Test("warn or critical pressure while idle triggers a purge")
func pressureWhileIdleTriggersPurge() {
  #expect(AutoPurge.shouldPurge(enabled: true, pressure: "warn", active: false, released: false))
  #expect(
    AutoPurge.shouldPurge(enabled: true, pressure: "critical", active: false, released: false))
}

@Test("no purge when off, calm, busy, or already released")
func noPurgeWhenNotQualified() {
  #expect(!AutoPurge.shouldPurge(enabled: false, pressure: "critical", active: false, released: false))
  #expect(!AutoPurge.shouldPurge(enabled: true, pressure: "normal", active: false, released: false))
  #expect(!AutoPurge.shouldPurge(enabled: true, pressure: nil, active: false, released: false))
  #expect(!AutoPurge.shouldPurge(enabled: true, pressure: "warn", active: true, released: false))
  #expect(!AutoPurge.shouldPurge(enabled: true, pressure: "warn", active: false, released: true))
}

@Test("a fresh config defaults to auto-purge off and a 15m idle release")
func freshConfigDefaults() throws {
  let cfg = try JSONDecoder().decode(SplashConfig.self, from: Data("{}".utf8))
  #expect(cfg.autoPurgeOnPressure == false)
  #expect(cfg.idleRelease == "15m")
}
