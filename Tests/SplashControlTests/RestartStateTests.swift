import Foundation
import SplashControlKit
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

// No test calls `start()`: it resolves and launches the real `splash`
// binary (a config `splashPath` does not stop that) and rotates the user's
// splash-server.log. `start()` keeping `.restarting` stays covered by review.

@MainActor
@Test("reconcile(healthy: false) during .restarting with no process stays .restarting")
func reconcileKeepsRestartingMidRestart() {
  let process = SplashProcess(config: SplashConfig())
  process.enterStateForTesting(.restarting)
  process.reconcile(healthy: false)
  #expect(process.state == .restarting)
}
