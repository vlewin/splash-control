import Foundation
import Testing

@testable import SplashControl

// Review nit 5 (issues/reviews/fix-review-followups-correctness.md): the
// restart state machine had no coverage, and both shapes below shipped once —
// `start()` overwriting `.restarting` with `.starting` (the tray said
// "Starting" for a restart), and `reconcile(healthy: false)` flipping
// `.restarting` to `.stopped` mid-restart while the old process was already
// gone (the dot read "down" and Start Server offered a racing launch).
//
// Queue serialization (overlapping `hardRestart` / `resetDiskCache`) has no
// test: `enqueueRestart`/`performRestart` are private and their ordering is
// only observable through the real process lifecycle (terminate → port wait →
// spawn), whose state emissions race the spawned process's exit handler on
// the main actor. Any assertion over that would be timing-dependent.

@MainActor
@Test("start() keeps .restarting instead of downgrading it to .starting")
func startKeepsRestarting() {
  var cfg = SplashConfig()
  cfg.port = 1  // nothing listens there: start() falls through to the spawn
  cfg.splashPath = "/bin/true"  // exits at once; never a server
  let process = SplashProcess(config: cfg)
  process.enterStateForTesting(.restarting)
  _ = process.start()
  // Asserted before yielding: the spawned process's exit handler cannot
  // interleave on the main actor.
  #expect(process.state == .restarting)
}

@MainActor
@Test("reconcile(healthy: false) during .restarting with no process stays .restarting")
func reconcileKeepsRestartingMidRestart() {
  let process = SplashProcess(config: SplashConfig())
  process.enterStateForTesting(.restarting)
  process.reconcile(healthy: false)
  #expect(process.state == .restarting)
}
