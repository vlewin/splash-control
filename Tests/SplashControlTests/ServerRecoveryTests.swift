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

  /// lsof that never answers: the port probe gets no answer within the limit,
  /// which is "no answer", not "port free".
  private func writeHangTool(_ dir: URL) throws -> String {
    let url = dir.appendingPathComponent("hang-tool")
    try "#!/bin/sh\nexec sleep 30\n".write(to: url, atomically: true, encoding: .utf8)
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
      autoRecover: true, serverWasRunning: true, startedByRecovery: false,
      stopRequested: false, restartInFlight: false, pidGone: true, attemptsAllowed: true)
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

  @Test("a server the recovery started is the next attempt even before it is ready")
  func recoveryStartedServerCounts() {
    var input = baseline()
    input.serverWasRunning = false
    #expect(SplashProcess.recoveryDecision(input) == .skip("never_ran"))
    input.startedByRecovery = true
    #expect(
      SplashProcess.recoveryDecision(input) == .recover,
      "a start the recovery made that ends early must not end the story")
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

  @Test("a listener is a new server only when it started after the stop")
  func isNewServerCases() {
    let stop = Date()
    // No stop asked for: a fresh story whatever the listener is.
    #expect(SplashProcess.isNewServer(stopAskedAt: nil, startedAt: nil))
    #expect(SplashProcess.isNewServer(stopAskedAt: nil, startedAt: stop.addingTimeInterval(-60)))
    // After a stop: only a process that started after it.
    #expect(SplashProcess.isNewServer(stopAskedAt: stop, startedAt: stop.addingTimeInterval(1)))
    #expect(!SplashProcess.isNewServer(stopAskedAt: stop, startedAt: stop.addingTimeInterval(-1)))
    // An unknown start time counts as "before the stop".
    #expect(!SplashProcess.isNewServer(stopAskedAt: stop, startedAt: nil))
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
  @Test("onServerEnded fires once per ended server and tells a stop from a crash")
  func endedServerIsReportedOnce() async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let (crashed, _) = try makeProcess(dir: dir)
    var crashes: [Bool] = []
    crashed.onServerEnded = { crashes.append($0) }
    crashed.reconcile(healthy: true)
    crashed.serverEnded(status: 9, reason: "signal")
    crashed.reconcile(healthy: false)
    #expect(crashes == [false])

    let (stopped, _) = try makeProcess(dir: dir)
    var stops: [Bool] = []
    stopped.onServerEnded = { stops.append($0) }
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/bin/sleep")
    child.arguments = ["30"]
    try child.run()
    stopped.setOwnedProcessForTesting(child)
    stopped.reconcile(healthy: true)
    stopped.stop()
    child.waitUntilExit()
    stopped.reconcile(healthy: false)
    stopped.reconcile(healthy: false)
    #expect(stops == [true])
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

  /// The health answer alone proves a server ran: its "Ready ·" console line
  /// may be missing or arrive late.
  @MainActor
  @Test("the app's own server that answered recovers without a Ready line")
  func ownServerWithoutReadyLineRecovers() async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (process, box) = try makeProcess(dir: dir)
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/bin/sleep")
    child.arguments = ["30"]
    try child.run()
    process.setOwnedProcessForTesting(child)

    process.reconcile(healthy: true)
    kill(child.processIdentifier, SIGKILL)
    child.waitUntilExit()
    process.setOwnedProcessForTesting(nil)
    process.serverEnded(status: 9, reason: "uncaughtSignal")

    await waitUntil { !box.served.isEmpty }
    #expect(box.served.count == 1)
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

    // Three ends, three recoveries: the count survives every queue restart. The
    // queue is drained before every end: a restart in flight skips the check,
    // and the end it skipped is gone (`serverEndedHandled`).
    for attempt in 1...3 {
      await waitUntil { !process.isRestartQueuedForTesting }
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
    await waitUntil { !process.isRestartQueuedForTesting }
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

  /// The server the recovery started, ending before it is ready: that end is the
  /// next attempt, so a start that keeps dying reaches the limit like any other
  /// instead of ending the story silently.
  @MainActor
  @Test("a recovery server that ends before it is ready is retried up to the limit")
  func recoveryServerEndingEarlyHitsLimit() async throws {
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

    // The crash, and the recovery's first start (attempt 1). SPLASH_CONTROL_NO_SPAWN
    // refuses the spawn, so the server it started never runs.
    process.reconcile(healthy: true)
    process.serverEnded(status: nil, reason: nil)
    await waitUntil { process.recoveryLimit.attemptCount == 1 }

    // Each of those starts ends before it is ready. The queue drains first: a
    // restart in flight skips the check, and the state the termination handler
    // leaves is `.stopped`.
    for attempt in 2...3 {
      await waitUntil { !process.isRestartQueuedForTesting }
      process.enterStateForTesting(.stopped)
      process.serverEnded(status: nil, reason: nil)
      await waitUntil { process.recoveryLimit.attemptCount == attempt }
    }
    #expect(blocked.isEmpty)

    // The fourth end within the window is the limit: the message, once, and the
    // failed state stands.
    let message =
      "Splash ended 3 times in 10 minutes and was not started again. Check the Logs tab, then press Start."
    await waitUntil { !process.isRestartQueuedForTesting }
    process.enterStateForTesting(.stopped)
    process.serverEnded(status: nil, reason: nil)
    await waitUntil { process.state == .failed(message) }
    #expect(process.recoveryLimit.attemptCount == 3)
    #expect(blocked == [message], "exactly one blocked message with the same text")
    process.reconcile(healthy: false)
    process.serverEnded(status: nil, reason: nil)
    try? await Task.sleep(for: .milliseconds(200))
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

  /// A child that answers /status for a second after SIGTERM and then ends on
  /// its own — a server finishing a request while it is stopped.
  private func makeSlowEndingChild() throws -> Process {
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/bin/sh")
    child.arguments = ["-c", "trap 'sleep 1; exit 0' TERM; while :; do sleep 0.05; done"]
    try child.run()
    return child
  }

  /// The pid a launcher's child wrote to `path`, waited for: the shell writes
  /// it a beat after the start.
  private func waitForWrittenPid(_ path: String) -> pid_t? {
    for _ in 0..<200 {
      if let text = try? String(contentsOfFile: path, encoding: .utf8),
        let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0
      {
        return pid
      }
      usleep(10_000)
    }
    return nil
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
  @Test("an in-app stop is cleared by a server that started after it, not by the ending one")
  func adoptionClearsStopOnlyForNewServer() async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    // A process that starts AFTER the stop: a really new server, so the adoption
    // clears the stop and the server recovers — also when its pid is one the app
    // has seen before, which is why the decision reads the start time.
    let (process, box) = try makeProcess(dir: dir)
    process.stop()  // the in-app stop: the flag is set
    let fresh = Process()
    fresh.executableURL = URL(fileURLWithPath: "/bin/sleep")
    fresh.arguments = ["1"]
    try fresh.run()
    process.lsofPathForTesting = try writeLsofEcho(dir, pid: fresh.processIdentifier)
    process.reconcile(healthy: true)  // adopts it: a fresh story
    fresh.waitUntilExit()  // … and it is gone again
    process.reconcile(healthy: false)
    await waitUntil { box.served.count == 1 }
    #expect(box.served.count == 1, "the new server cleared the in-app stop")

    // The ending server (its start time unknown: the pid is gone already): nothing
    // is cleared and nothing recovers — a server that got SIGTERM can answer one
    // more poll.
    let gonePid = try makeGonePid()
    let (process2, box2) = try makeProcess(dir: dir)
    process2.lsofPathForTesting = try writeLsofEcho(dir, pid: gonePid)
    process2.reconcile(healthy: true)  // adopts the pid (first time)
    process2.stop()  // the in-app stop
    process2.reconcile(healthy: true)  // the same pid, gone: the story stands
    process2.reconcile(healthy: false)  // still no recovery
    try? await Task.sleep(for: .milliseconds(200))
    #expect(box2.served.isEmpty)
  }

  /// A stop survives the poll of a listener that is a CHILD of the launched
  /// process: the launched process can be a launcher whose child holds the port,
  /// so the pid says nothing about which server answered.
  @MainActor
  @Test("a stop survives a listener that is a child of the launched process")
  func stopWithChildListenerStaysStopped() async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (process, box) = try makeProcess(dir: dir)
    let pidFile = dir.appendingPathComponent("child-pid").path
    let launcher = Process()
    launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
    launcher.arguments = ["-c", "sleep 2 & echo $! > '\(pidFile)'; wait"]
    try launcher.run()
    let childPid = try #require(waitForWrittenPid(pidFile), "the launcher's child never reported")
    process.setOwnedProcessForTesting(launcher)
    process.enterStateForTesting(.running)
    process.lsofPathForTesting = try writeLsofEcho(dir, pid: childPid)

    process.stop()  // SIGTERM to the launcher; the child keeps the "port"
    process.reconcile(healthy: true)  // the child answers: the story stands
    launcher.waitUntilExit()
    // The child ends on its own within its two seconds; wait until the kernel
    // forgets it, then the poll sees a server that is gone.
    await waitUntil { SplashProcess.isPidGone(childPid) }
    process.reconcile(healthy: false)
    try? await Task.sleep(for: .milliseconds(400))
    #expect(box.served.isEmpty, "the launcher's child undid the stop")
  }

  /// `stopForQuit()` waits for the child to end; a healthy poll in that window
  /// must not undo the stop.
  @MainActor
  @Test("a quit stop that waits over a healthy poll keeps the stop")
  func stopForQuitOverHealthyPollStaysStopped() async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (process, box) = try makeProcess(dir: dir)
    let child = try makeSlowEndingChild()
    let pid = child.processIdentifier
    process.setOwnedProcessForTesting(child)
    process.enterStateForTesting(.running)
    process.lsofPathForTesting = try writeLsofEcho(dir, pid: pid)

    let poll = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(200))
      process.reconcile(healthy: true)  // lands while stopForQuit waits
    }
    #expect(await process.stopForQuit())
    _ = await poll.value
    await waitUntil { SplashProcess.isPidGone(pid) }
    process.reconcile(healthy: false)
    try? await Task.sleep(for: .milliseconds(400))
    #expect(box.served.isEmpty, "the healthy poll undid the quit stop")
  }

  /// A stop whose port check got no answer stopped nothing: the server lives on,
  /// so a later end must still be recovered.
  @MainActor
  @Test("a stop whose port check got no answer leaves the server recoverable")
  func stopWithNoAnswerStaysRecoverable() async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (process, box) = try makeProcess(dir: dir)
    process.probeTimeoutForTesting = 0.5
    process.reconcile(healthy: true)  // the server ran

    process.lsofPathForTesting = try writeHangTool(dir)
    process.stop()  // no answer: nothing was stopped
    process.lsofPathForTesting = try writeAnswerTool(dir)
    process.reconcile(healthy: false)  // the server that lives on ends
    await waitUntil { !box.served.isEmpty }
    try? await Task.sleep(for: .milliseconds(100))
    #expect(box.served.count == 1, "a stop that stopped nothing must not block the recovery")
  }

  /// A second Stop without an answer must not forget the first one, which is
  /// still ending the server.
  @MainActor
  @Test("a second stop with no answer keeps the first stop")
  func secondStopWithNoAnswerKeepsFirst() async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (process, box) = try makeProcess(dir: dir)
    process.probeTimeoutForTesting = 0.5
    process.reconcile(healthy: true)  // the server ran

    process.stop()  // the first stop: answered
    process.lsofPathForTesting = try writeHangTool(dir)
    process.stop()  // the second: no answer
    process.lsofPathForTesting = try writeAnswerTool(dir)
    process.reconcile(healthy: false)
    try? await Task.sleep(for: .milliseconds(400))
    #expect(box.served.isEmpty, "the second stop undid the first one")
  }

  @MainActor
  @Test("a quit stop whose port check got no answer leaves the server recoverable")
  func stopForQuitWithNoAnswerStaysRecoverable() async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (process, box) = try makeProcess(dir: dir)
    process.probeTimeoutForTesting = 0.5
    process.reconcile(healthy: true)

    process.lsofPathForTesting = try writeHangTool(dir)
    #expect(await process.stopForQuit() == false, "no answer: nothing was stopped")
    process.lsofPathForTesting = try writeAnswerTool(dir)
    process.reconcile(healthy: false)
    await waitUntil { !box.served.isEmpty }
    try? await Task.sleep(for: .milliseconds(100))
    #expect(box.served.count == 1, "a quit stop that stopped nothing must not block the recovery")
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

  /// A server the app launched keeps answering /status for a few seconds while
  /// it finishes a request after SIGTERM. The stop must survive that poll.
  @MainActor
  @Test("an own server that answers one poll after the stop stays stopped")
  func ownStopWhileAnsweringStaysStopped() async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let (process, box) = try makeProcess(dir: dir)
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/bin/sh")
    child.arguments = ["-c", "trap 'sleep 0.5; exit 0' TERM; while :; do sleep 0.05; done"]
    try child.run()
    try await Task.sleep(for: .milliseconds(200))
    process.setOwnedProcessForTesting(child)
    process.enterStateForTesting(.running)
    process.lsofPathForTesting = try writeLsofEcho(dir, pid: child.processIdentifier)
    process.stop()
    process.reconcile(healthy: true)
    child.waitUntilExit()
    process.reconcile(healthy: false)
    try await Task.sleep(for: .milliseconds(400))
    #expect(box.served.isEmpty, "Stop was undone")
  }
}
