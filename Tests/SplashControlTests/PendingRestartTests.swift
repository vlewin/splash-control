import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

@Test("PendingRestart: a model-dir-only running argv has no Model change to discard")
func pendingRestartModelDirOnlyRunning() {
  var config = SplashConfig()
  config.model = "a/saved"
  let running = ["serve", "--model-dir", "/models/running"]
  #expect(
    PendingRestart.changes(saved: ["serve", "--model", "a/saved"], running: running).isEmpty)

  // Discard cannot name a running model, so it keeps the saved id — and the
  // Model change must not survive it.
  let discarded = PendingRestart.discarded(config: config, running: running, lan: nil)
  #expect(discarded.model == "a/saved")
  let after = PendingRestart.changes(
    saved: SplashProcess.buildLaunchArgs(discarded), running: running)
  #expect(!after.contains { $0.flag == "--model" })
}
