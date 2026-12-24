import Darwin
import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

/// Automatic recovery of an ended server: the decision is a pure function
/// (`recoveryDecision`), so every condition is tested on its own; the wiring
/// tests drive `reconcile`/`serverEnded` with the stand-in tools and the
/// recovery seams — no real splash, no real port, no real wait. The port is
/// never 9000 or 8000, and the stand-in lsof means the real port state is
/// never consulted. SPLASH_CONTROL_NO_SPAWN (set by `make test`) guards the
/// one test that goes through the real restart queue.
@Suite("ServerRecovery")
struct ServerRecoveryTests {
  /// Nothing binds this port; the lsof stand-in answers anyway.
  static let testPort = 58233

  private func makeTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("recovery-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  /// lsof's no-listener shape (exit 1, no output): the port reads as free,
  /// exactly like the real lsof with nobody listening.
  private func writeAnswerTool(_ dir: URL) throws -> String {
    let url = dir.appendingPathComponent("answer-tool")
    try "#!/bin/sh\nexit 1\n".write(to: url, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url.path
  }

  /// The recovery captures by reference: a value-type array returned from a
  /// helper would be a copy the caller never sees appended to.
  @MainActor
  final class RecoveryBox {
    var served: [String?] = []
  }

  /// A configured process with the stand-in tools and a zero recovery delay.
  @MainActor
  private func makeProcess(
    dir: URL, autoRecover: Bool = true
  ) throws -> (SplashProcess, RecoveryBox) {
    var cfg = SplashConfig()
    cfg.port = Self.testPort
    cfg.autoRecover = autoRecover
    let process = SplashProcess(config: cfg)
    process.splashBinaryForTesting = try writeAnswerTool(dir)  // --help answers
    process.lsofPathForTesting = try writeAnswerTool(dir)  // port reads free
    process.probeTimeoutForTesting = 1
    process.recoveryDelayForTesting = 0
    let box = RecoveryBox()
    process.recoveryRestartForTesting = { box.served.append($0) }
    return (process, box)
  }

  /// Bounded wait for the async recovery task — a deadline on the test's own
  /// seam, never a fixed real-world wait.
  @MainActor
  private func waitUntil(_ condition: @MainActor () -> Bool) async {
    let deadline = Date().addingTimeInterval(5)
    while !condition(), Date() < deadline {
      try? await Task.sleep(for: .milliseconds(10))
    }
  }

  // MARK: - The decision, condition by condition

  private func baseline() -> SplashProcess.RecoveryDecisionInput {
    SplashProcess.RecoveryDecisionInput(
      autoRecover: true, serverWasRunning: true, stopRequested: false,
      restartInFlight: false, pidGone: true, attemptsAllowed: true)
  }

  @Test("the decision recovers when every condition holds")
  func decisionRecovers() {
    #expect(SplashProcess.recoveryDecision(baseline()) == .recover)
  }

  @Test("each condition alone turns the recovery off")
  func eachConditionAloneSkips() {
    var input = baseline()
    input.autoRecover = false
    #expect(SplashProcess.recoveryDecision(input) == .skip("setting_off"))
    input = baseline()
    input.serverWasRunning = false
    #expect(SplashProcess.recoveryDecision(input) == .skip("never_ran"))
    input = baseline()
    input.stopRequested = true
    #expect(SplashProcess.recoveryDecision(input) == .skip("stop_requested"))
    input = baseline()
    input.restartInFlight = true
    #expect(SplashProcess.recoveryDecision(input) == .skip("restart_in_flight"))
    input = baseline()
    input.pidGone = false
    #expect(SplashProcess.recoveryDecision(input) == .skip("pid_alive"))
    input = baseline()
    input.attemptsAllowed = false
    #expect(SplashProcess.recoveryDecision(input) == .limitReached)
  }

  // MARK: - Adoption recording (the stale-argv fix)

  @Test("an adoption is recorded for the first pid and a new pid, not the same one")
  func shouldRecordAdoption() {
    // First listener: record.
    #expect(SplashProcess.shouldRecordAdoption(rememberedPid: nil, newPid: 4242))
    // Same pid: nothing new to record.
    #expect(!SplashProcess.shouldRecordAdoption(rememberedPid: 4242, newPid: 4242))
    // A different server took the port: record again.
    #expect(SplashProcess.shouldRecordAdoption(rememberedPid: 4242, newPid: 4343))
    // No pid: nothing to record.
    #expect(!SplashProcess.shouldRecordAdoption(rememberedPid: 4242, newPid: nil))
  }

  @Test("isPidGone: a living pid is not gone, a reaped one is, and nil/0 need no check")
  func isPidGoneCases() throws {
    #expect(SplashProcess.isPidGone(nil))
    #expect(SplashProcess.isPidGone(0))
    // This process is alive: kill(pid, 0) succeeds.
    #expect(!SplashProcess.isPidGone(getpid()))
    // A reaped child: ESRCH.
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/usr/bin/true")
    try child.run()
    let pid = child.processIdentifier
    child.waitUntilExit()
    #expect(SplashProcess.isPidGone(pid))
  }

  // MARK: - The wiring, through reconcile and serverEnded

  @MainActor
  @Test("an ended running server recovers once, with the model it served")
  func endedServerRecoversOnce() async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (process, box) = try makeProcess(dir: dir)
    process.setLaunchedArgsForTesting(["serve", "--model", "served-model"])

    process.reconcile(healthy: true)  // the server ran
    process.serverEnded(status: 0, reason: "exit")  // caller one
    process.reconcile(healthy: false)  // caller two: already handled
    process.serverEnded(status: nil, reason: nil)  // and again

    await waitUntil { !box.served.isEmpty }
    #expect(box.served.count == 1, "one ended server, one recovery")
    #expect(box.served.first.flatMap { $0 } == "served-model")
  }

  @MainActor
  @Test("a stop asked for, one more healthy poll, then gone: no recovery")
  func stopAskedThenGoneNoRecovery() async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (process, box) = try makeProcess(dir: dir)

    process.stop()  // the user stopped it: the flag is set
    process.reconcile(healthy: true)  // one more healthy poll: never clears it
    process.reconcile(healthy: false)  // and it is gone

    await waitUntil { process.state == .stopped }
    try? await Task.sleep(for: .milliseconds(50))
    #expect(box.served.isEmpty, "a server stopped in the app stays stopped")
    #expect(process.state == .stopped)
  }

  @MainActor
  @Test("a living server with a missed health answer is never recovered over")
  func livingPidSkips() async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (process, box) = try makeProcess(dir: dir)

    process.reconcile(healthy: true)
    process.setAdoptedPidForTesting(getpid())  // the "server" is alive
    process.reconcile(healthy: false)  // missed health answer, but the pid lives

    await waitUntil { process.state == .stopped }
    try? await Task.sleep(for: .milliseconds(50))
    #expect(box.served.isEmpty, "a living server must not be doubled")
  }

  @MainActor
  @Test("a server that never ran is not started again")
  func neverRanNoRecovery() async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (process, box) = try makeProcess(dir: dir)

    // No healthy poll ever: the server never reached .running.
    process.serverEnded(status: nil, reason: nil)

    await waitUntil { process.state == .stopped }
    try? await Task.sleep(for: .milliseconds(50))
    #expect(box.served.isEmpty, "a server that never became ready is a broken setting")
  }

  @MainActor
  @Test("the setting off gives no recovery and keeps the state stopped")
  func settingOffNoRecovery() async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (process, box) = try makeProcess(dir: dir, autoRecover: false)

    process.reconcile(healthy: true)
    process.reconcile(healthy: false)  // adoptedPid nil → serverEnded → skip setting_off

    await waitUntil { process.state == .stopped }
    try? await Task.sleep(for: .milliseconds(50))
    #expect(box.served.isEmpty)
    #expect(process.state == .stopped)
  }

  @MainActor
  @Test("three recoveries, then the limit: failed with one blocked message")
  func limitReachedFails() async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    var cfg = SplashConfig()
    cfg.port = Self.testPort
    let process = SplashProcess(config: cfg)
    process.splashBinaryForTesting = try writeAnswerTool(dir)
    process.lsofPathForTesting = try writeAnswerTool(dir)
    process.probeTimeoutForTesting = 1
    process.recoveryDelayForTesting = 0
    var blocked: [String] = []
    process.onBlocked = { blocked.append($0) }
    // SPLASH_CONTROL_NO_SPAWN: each recovery reaches the real restart queue
    // and is refused at the spawn — the queue is what resets the
    // once-per-server guard while keeping the recovery count, which is
    // exactly what this test reads.

    // Three ends, three recoveries: the count survives every queue restart.
    // The queue is drained before the next end: `.restarting` is set inside
    // `performRestart`, and `start()` — which resets the once-per-server
    // guard — runs in the same MainActor turn, so observing the state from
    // the test means the guard is already reset.
    for attempt in 1...3 {
      process.reconcile(healthy: true)
      process.serverEnded(status: nil, reason: nil)
      await waitUntil {
        process.recoveryLimit.attemptCount == attempt && process.state == .restarting
      }
    }
    #expect(blocked.isEmpty)

    // The fourth end within the window is not started again.
    let message =
      "Splash ended 3 times in 10 minutes and was not started again. Check the Logs tab, then press Start."
    process.reconcile(healthy: true)
    process.serverEnded(status: nil, reason: nil)
    await waitUntil { process.state == .failed(message) }
    #expect(process.recoveryLimit.attemptCount == 3)
    #expect(blocked == [message], "exactly one blocked message with the same text")

    // Nothing overwrites .failed with .stopped afterwards.
    process.reconcile(healthy: false)
    process.serverEnded(status: nil, reason: nil)
    try? await Task.sleep(for: .milliseconds(100))
    #expect(process.state == .failed(message))
    #expect(blocked.count == 1)
  }

  /// An lsof stand-in that reports one pid as the listener, so an adoption
  /// is drivable with a chosen pid.
  private func writeLsofEcho(_ dir: URL, pid: pid_t) throws -> String {
    let url = dir.appendingPathComponent("lsof-echo-\(pid)")
    try "#!/bin/sh\nprintf '%s\\n' \(pid)\n".write(to: url, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url.path
  }

  /// A child that has already exited and been reaped: its pid is gone (ESRCH).
  private func makeGonePid() throws -> pid_t {
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/usr/bin/true")
    try child.run()
    let pid = child.processIdentifier
    child.waitUntilExit()
    return pid
  }

  @MainActor
  @Test("a slow-ending server: alive at the first unhealthy poll, gone at the next")
  func slowEndingServerRecoversOnce() async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (process, box) = try makeProcess(dir: dir)

    // A child alive now and reaped shortly: the pid of a server that ends
    // slowly (Ctrl-C with a slow shutdown). The window is long: the suite
    // runs in parallel and a loaded machine delays the first poll.
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/bin/sleep")
    child.arguments = ["2"]
    try child.run()
    let pid = child.processIdentifier

    process.reconcile(healthy: true)
    process.setAdoptedPidForTesting(pid)

    // Unhealthy while the pid still lives: wait for the next poll — no
    // recovery, and nothing may be marked as handled.
    process.reconcile(healthy: false)
    try? await Task.sleep(for: .milliseconds(50))
    #expect(box.served.isEmpty)

    // The pid is really gone: the next unhealthy poll recovers — exactly once.
    child.waitUntilExit()
    process.reconcile(healthy: false)
    await waitUntil { !box.served.isEmpty }
    try? await Task.sleep(for: .milliseconds(100))
    #expect(box.served.count == 1)
  }

  @MainActor
  @Test("ended and handled, then a new pid adopted and gone: recovers again")
  func newAdoptionAfterEndRecoversAgain() async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (process, box) = try makeProcess(dir: dir)

    // One server ends; the recovery runs — the end is now handled.
    process.reconcile(healthy: true)
    process.serverEnded(status: nil, reason: nil)
    await waitUntil { !box.served.isEmpty }

    // A NEW server takes the port: a gone pid, echoed by the lsof stand-in.
    let newPid = try makeGonePid()
    process.lsofPathForTesting = try writeLsofEcho(dir, pid: newPid)
    process.reconcile(healthy: true)  // adopts the new pid: a fresh story
    process.reconcile(healthy: false)  // and it is gone: recover again
    await waitUntil { box.served.count == 2 }
    #expect(box.served.count == 2, "the new adoption cleared the handled flag")
  }

  @MainActor
  @Test("an in-app stop is cleared by a new adoption, not by the same pid")
  func adoptionClearsStopOnlyForNewPid() async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let gonePid = try makeGonePid()

    // A new pid after the stop: the adoption clears it and the server recovers.
    let (process, box) = try makeProcess(dir: dir)
    process.stop()  // the in-app stop: the flag is set
    process.lsofPathForTesting = try writeLsofEcho(dir, pid: gonePid)
    process.reconcile(healthy: true)  // adopts the NEW pid
    process.reconcile(healthy: false)  // gone: recovers
    await waitUntil { box.served.count == 1 }
    #expect(box.served.count == 1, "the new adoption cleared the in-app stop")

    // The same pid after the stop: nothing is cleared, nothing recovers —
    // a server that got SIGTERM can answer one more poll.
    let (process2, box2) = try makeProcess(dir: dir)
    process2.lsofPathForTesting = try writeLsofEcho(dir, pid: gonePid)
    process2.reconcile(healthy: true)  // adopts the pid (first time)
    process2.stop()  // the in-app stop
    process2.reconcile(healthy: true)  // the same pid: the story stands
    process2.reconcile(healthy: false)  // gone: still no recovery
    try? await Task.sleep(for: .milliseconds(200))
    #expect(box2.served.isEmpty)
  }

  @MainActor
  @Test("a start before the delayed check fires cancels it")
  func startBeforeDelayedCheckCancels() async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (process, box) = try makeProcess(dir: dir)
    process.recoveryDelayForTesting = 0.5

    process.reconcile(healthy: true)
    process.serverEnded(status: nil, reason: nil)  // schedules the check
    _ = process.start()  // a start lands within the second
    try? await Task.sleep(for: .milliseconds(1500))
    #expect(box.served.isEmpty, "the check is about a server gone from the story")
    #expect(process.state == .running, "the check writes nothing over the new state")
  }

  @MainActor
  @Test("an adoption before the delayed check fires cancels it")
  func adoptionBeforeDelayedCheckCancels() async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (process, box) = try makeProcess(dir: dir)
    process.recoveryDelayForTesting = 0.5

    let firstPid = try makeGonePid()
    process.lsofPathForTesting = try writeLsofEcho(dir, pid: firstPid)
    process.reconcile(healthy: true)  // adopts firstPid
    process.serverEnded(status: nil, reason: nil)  // schedules the check

    // A NEW adoption lands within the second: the check must not act on it.
    let secondPid = try makeGonePid()
    process.lsofPathForTesting = try writeLsofEcho(dir, pid: secondPid)
    process.reconcile(healthy: true)
    try? await Task.sleep(for: .milliseconds(1500))
    #expect(box.served.isEmpty, "the check is about a server gone from the story")
    #expect(process.state == .running)
  }

  @MainActor
  @Test("an unhealthy poll during a restart schedules nothing")
  func unhealthyPollDuringRestartSchedulesNothing() async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (process, box) = try makeProcess(dir: dir)

    process.reconcile(healthy: true)
    process.enterStateForTesting(.restarting)
    process.reconcile(healthy: false)
    try? await Task.sleep(for: .milliseconds(200))
    #expect(box.served.isEmpty, "no check is scheduled during a restart")
    #expect(process.state == .restarting, "the poll writes nothing over the restart")
  }
}