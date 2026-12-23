import Darwin
import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

/// "No answer" is not "port free": the
/// synchronous probes before a start — `splash serve --help` and `lsof` —
/// are limited, and a no answer ends the operation with a message to the
/// user instead of a guess ("port free", "no flags", "the cache may be
/// wiped"). The stand-in tools are shell scripts in a temporary folder;
/// the tests never touch the real splash server and never use port 9000
/// (a real server listens there).
///
/// SPLASH_CONTROL_NO_SPAWN is set by `make test`: a start that gets past
/// both checks returns "spawn disabled (SPLASH_CONTROL_NO_SPAWN)" — that
/// return is how the blocked tests prove they never reached the spawn.
@Suite("NoAnswer")
struct NoAnswerTests {
  /// The plan's messages, verbatim — the tests pin the wording.
  static func portMessage(_ port: Int) -> String {
    "Server not started. macOS did not answer whether port \(port) is free. Nothing was changed. Please try again."
  }

  static let helpMessage =
    "Server not started. splash did not answer within 10 seconds. Try again, or check your splash installation."

  /// Never 9000: a real server listens there. Nothing binds this port — the
  /// hanging lsof stand-in means the real port state is never consulted.
  static let testPort = 58232

  private func makeTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("noanswer-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  /// An executable stand-in tool. `hang` never answers (`exec sleep 30`);
  /// `answer` answers at once with lsof's no-listener shape (exit 1, no
  /// output), which reads as "port free" exactly like the real lsof's.
  private func writeTool(_ dir: URL, _ name: String, _ body: String) throws -> String {
    let url = dir.appendingPathComponent(name)
    try body.write(to: url, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url.path
  }

  /// Criterion 1: lsof gets no answer — start() spawns nothing (the return
  /// is the port message, not the spawn-disabled one), the state is
  /// `.failed` with the port message, and onBlocked fires exactly once
  /// (criterion 5).
  @MainActor
  @Test("start with lsof unanswered blocks with the port message")
  func startBlockedByLsofNoAnswer() throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let hang = try writeTool(dir, "hang-tool", "#!/bin/sh\nexec sleep 30\n")
    let answer = try writeTool(dir, "answer-tool", "#!/bin/sh\nexit 1\n")

    var cfg = SplashConfig()
    cfg.port = Self.testPort
    let process = SplashProcess(config: cfg)
    process.splashBinaryForTesting = answer  // --help answers
    process.lsofPathForTesting = hang  // lsof never answers
    process.probeTimeoutForTesting = 0.5
    var blockedMessages: [String] = []
    process.onBlocked = { blockedMessages.append($0) }

    let message = process.start()

    #expect(message == Self.portMessage(Self.testPort))
    #expect(process.state == .failed(Self.portMessage(Self.testPort)))
    #expect(blockedMessages.count == 1)
    #expect(blockedMessages.first == Self.portMessage(Self.testPort))
  }

  /// Criterion 2: `--help` gets no answer — the same shape with the help
  /// message, and the known flags survive: nothing is assigned before the
  /// throw. (The two capability booleans follow the same rule — their
  /// assignment sits behind `captureThrowing` — but have no public read to
  /// pin here.)
  @MainActor
  @Test("start with --help unanswered blocks with the help message and keeps the flags")
  func startBlockedByHelpNoAnswer() throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let hang = try writeTool(dir, "hang-tool", "#!/bin/sh\nexec sleep 30\n")
    let answer = try writeTool(dir, "answer-tool", "#!/bin/sh\nexit 1\n")

    var cfg = SplashConfig()
    cfg.port = Self.testPort
    let process = SplashProcess(config: cfg)
    process.splashBinaryForTesting = hang  // --help never answers
    process.lsofPathForTesting = answer  // lsof answers (never reached)
    process.probeTimeoutForTesting = 0.5
    process.stubServeFlagsForTesting(["--disable-ane"])
    var blockedMessages: [String] = []
    process.onBlocked = { blockedMessages.append($0) }

    let message = process.start()

    #expect(message == Self.helpMessage)
    #expect(process.state == .failed(Self.helpMessage))
    #expect(blockedMessages.count == 1)
    #expect(process.supportsDisableAne, "the known flags must survive a blocked start")
  }

  /// Criterion 3: a restart with no answer — the stand-in child is still
  /// alive, the cache marker in the temporary cacheDir still exists (the
  /// wipe did not run) and the state is as before: the preflight inside
  /// `enqueueRestart` ends the restart before anything changes, and
  /// onBlocked fires exactly once (criterion 5).
  @MainActor
  @Test("restart with no answer leaves the child, the cache and the state untouched")
  func restartBlockedLeavesEverythingUntouched() async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let hang = try writeTool(dir, "hang-tool", "#!/bin/sh\nexec sleep 30\n")
    let answer = try writeTool(dir, "answer-tool", "#!/bin/sh\nexit 1\n")

    // The stand-in child: a live `sleep 30` the app believes it owns.
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/bin/sleep")
    child.arguments = ["30"]
    try child.run()
    defer { kill(child.processIdentifier, SIGKILL) }  // cleanup only if the test failed early

    // The cache marker a wipe would delete.
    let cache = dir.appendingPathComponent("cache")
    try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
    let marker = cache.appendingPathComponent("marker")
    try Data([0x61]).write(to: marker)

    var cfg = SplashConfig()
    cfg.port = Self.testPort
    cfg.cacheDir = cache.path
    let process = SplashProcess(config: cfg)
    process.splashBinaryForTesting = answer  // --help answers
    process.lsofPathForTesting = hang  // the port check never answers
    process.probeTimeoutForTesting = 0.5
    process.enterStateForTesting(.running)
    process.setOwnedProcessForTesting(child)
    var blockedMessages: [String] = []
    process.onBlocked = { blockedMessages.append($0) }

    await process.resetDiskCache(serving: nil)

    #expect(kill(child.processIdentifier, 0) == 0, "the old server must still be alive")
    #expect(
      FileManager.default.fileExists(atPath: marker.path), "the wipe must not have run")
    #expect(
      process.state == .running, "state untouched: .restarting only appears in performRestart")
    #expect(blockedMessages.count == 1)
    #expect(blockedMessages.first == Self.portMessage(Self.testPort))
  }

  /// The port check stops answering in the middle of a restart: at its nth
  /// call. The message must say what was really done by then.
  @MainActor
  @Test(
    "restart blocked half-way says whether the old server was stopped",
    arguments: [(true, 2), (true, 4), (false, 2), (false, 3), (false, 5)])
  func restartBlockedHalfWayTellsTheTruth(ownsServer: Bool, hangAt: Int) async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let answer = try writeTool(dir, "answer-tool", "#!/bin/sh\nexit 1\n")
    let calls = dir.appendingPathComponent("calls").path
    let lsof = try writeTool(
      dir, "lsof-tool",
      "#!/bin/sh\necho x >> '\(calls)'\n[ $(wc -l < '\(calls)') -ge \(hangAt) ] && exec sleep 30\nexit 1\n")

    var cfg = SplashConfig()
    cfg.port = Self.testPort
    let process = SplashProcess(config: cfg)
    process.splashBinaryForTesting = answer
    process.lsofPathForTesting = lsof
    process.probeTimeoutForTesting = 1
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/bin/sleep")
    child.arguments = ["30"]
    if ownsServer {
      try child.run()
      process.setOwnedProcessForTesting(child)
    }
    defer { if ownsServer, child.isRunning { child.terminate() } }
    var blockedMessages: [String] = []
    process.onBlocked = { blockedMessages.append($0) }

    await process.hardRestart()

    let note = ownsServer ? "The old server was stopped. " : ""
    #expect(
      blockedMessages == [
        "Server not started. macOS did not answer whether port \(Self.testPort) is free. \(note)Please try again."
      ])
  }

  /// Criterion 4: a quit with no answer — `stopForQuit` returns false, the
  /// state and the console are unchanged (no "(stopped)" line over a
  /// possibly live server), and onBlocked stays silent here: the "Try
  /// Again / Quit Anyway" alert belongs to AppDelegate's loop.
  @MainActor
  @Test("stopForQuit with lsof unanswered returns false and changes nothing")
  func stopForQuitBlockedByNoAnswer() async throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let hang = try writeTool(dir, "hang-tool", "#!/bin/sh\nexec sleep 30\n")

    var cfg = SplashConfig()
    cfg.port = Self.testPort
    let process = SplashProcess(config: cfg)
    process.lsofPathForTesting = hang
    process.probeTimeoutForTesting = 0.5
    process.enterStateForTesting(.running)
    var blockedMessages: [String] = []
    process.onBlocked = { blockedMessages.append($0) }

    let stopped = await process.stopForQuit()

    #expect(stopped == false)
    #expect(process.state == .running, "state unchanged")
    #expect(process.console.isEmpty, "no \"(stopped)\" line over a possibly live server")
    #expect(blockedMessages.isEmpty)
  }

  /// Criterion 6a: start() with an own live process and answering tools
  /// still stops it — the port check runs after the stop, so it never
  /// "adopts" the app's own still-running child. The child listens on an
  /// OS-assigned port the real `lsof` can see; a check running first would
  /// adopt it and return a different message. Getting past both checks
  /// reaches the spawn section, which under SPLASH_CONTROL_NO_SPAWN
  /// returns the spawn-disabled message.
  @MainActor
  @Test("start with an owned live process still stops it before the port check")
  func startStopsOwnedProcessBeforePortCheck() throws {
    let dir = try makeTempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let answer = try writeTool(dir, "answer-tool", "#!/bin/sh\nexit 1\n")

    // A python child that listens on an OS-assigned port, writes that port
    // to a file, then sleeps. A direct child, so the test can reap it.
    let script = dir.appendingPathComponent("listen.py")
    try """
      import socket, sys, time
      s = socket.socket()
      s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
      s.bind(("127.0.0.1", 0))
      s.listen(1)
      with open(sys.argv[1], "w") as f:
          f.write(str(s.getsockname()[1]))
      time.sleep(30)
      """.write(to: script, atomically: true, encoding: .utf8)
    let portFile = dir.appendingPathComponent("port")
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    child.arguments = [script.path, portFile.path]
    child.standardOutput = FileHandle.nullDevice
    child.standardError = FileHandle.nullDevice
    try child.run()
    defer { kill(child.processIdentifier, SIGKILL) }

    // Bounded wait for the port file: the child listens once it exists.
    var port = -1
    let listenDeadline = Date().addingTimeInterval(5)
    while Date() < listenDeadline, !FileManager.default.fileExists(atPath: portFile.path) {
      Thread.sleep(forTimeInterval: 0.05)
    }
    if let text = try? String(contentsOf: portFile, encoding: .utf8) {
      port = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? -1
    }
    #expect(port > 0, "the stand-in listener must be up")
    guard port > 0 else { return }

    var cfg = SplashConfig()
    cfg.port = port
    let process = SplashProcess(config: cfg)
    process.splashBinaryForTesting = answer  // --help answers
    // lsof stays real: the port check must see the child's listener.
    process.setOwnedProcessForTesting(child)

    let message = process.start()

    #expect(
      message == "spawn disabled (SPLASH_CONTROL_NO_SPAWN)",
      "both probes answered: the start reached the spawn section, not an adoption")

    // The child died to stop()'s SIGTERM and got reaped. Bounded so a
    // broken stop fails the test instead of hanging it: waitpid collects
    // the exit, kill(pid, 0) covers the unreaped window.
    var gone = false
    let goneDeadline = Date().addingTimeInterval(3)
    while Date() < goneDeadline {
      var status: Int32 = 0
      if waitpid(child.processIdentifier, &status, WNOHANG) == child.processIdentifier {
        gone = true
        break
      }
      if kill(child.processIdentifier, 0) != 0 {
        gone = true
        break
      }
      Thread.sleep(forTimeInterval: 0.05)
    }
    #expect(gone, "start() must stop its own live process before the port check")
  }
}