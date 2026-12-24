import Foundation
import Testing

@testable import SplashControlKit

@Suite("RecoveryLimit")
struct RecoveryLimitTests {
  /// `#expect` cannot expand a mutating call, so every attempt goes through
  /// this binder.
  private func attempt(_ limit: inout RecoveryLimit, _ now: Date) -> Bool {
    limit.allow(now: now)
  }

  @Test("three attempts are allowed, the fourth is refused")
  func threeAllowedFourthRefused() {
    var limit = RecoveryLimit()
    let now = Date()
    #expect(attempt(&limit, now))
    #expect(attempt(&limit, now))
    #expect(attempt(&limit, now))
    #expect(!attempt(&limit, now))
  }

  @Test("allowed again once the attempts fall out of the 600 s window")
  func allowedAgainAfterWindow() {
    var limit = RecoveryLimit()
    let t0 = Date()
    #expect(attempt(&limit, t0))
    #expect(attempt(&limit, t0))
    #expect(attempt(&limit, t0))
    #expect(!attempt(&limit, t0))
    // 599 s after the first attempt it still lies inside the window …
    #expect(!attempt(&limit, t0.addingTimeInterval(599)))
    // … 601 s after it, all three have fallen out and a new attempt fits.
    #expect(attempt(&limit, t0.addingTimeInterval(601)))
  }

  @Test("reset clears the count — a user start begins fresh")
  func resetClears() {
    var limit = RecoveryLimit()
    let now = Date()
    #expect(attempt(&limit, now))
    #expect(attempt(&limit, now))
    #expect(attempt(&limit, now))
    #expect(!attempt(&limit, now))
    limit.reset()
    #expect(limit.attemptCount == 0)
    #expect(limit.attemptsInWindow(now: now) == 0)
    #expect(attempt(&limit, now))
  }
}
