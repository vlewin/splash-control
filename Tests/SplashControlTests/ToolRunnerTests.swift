import Foundation
import Testing

@testable import SplashControl

/// The hang these pin: `Process.waitUntilExit()` off the main thread can
/// miss the child's termination and block forever (seen once for 8.5
/// hours), so `ToolRunner` waits on the termination handler instead. A
/// program that does not end within the limit throws `NoAnswer` — no
/// answer is not a verdict; nil stays "cannot launch". Each test is one
/// criterion of the plan; the children are `/bin/sh` one-liners
/// and `/bin/cat`, never a model or the splash server.
@Suite("ToolRunner")
struct ToolRunnerTests {
  /// 1. A child that ignores SIGTERM and never ends: the run throws
  /// `NoAnswer` shortly after the 1 s limit (the caller does not wait for
  /// the kill), and the process is gone within about 3 s (SIGKILL lands a
  /// second after the SIGTERM).
  @Test func timeoutThrowsNoAnswerAndKillsStubbornChild() throws {
    let marker = "toolrunner-stubborn-\(UUID().uuidString)"
    var noAnswer = false
    let start = Date()
    do {
      _ = try ToolRunner.run(
        "/bin/sh", ["-c", "trap '' TERM; while :; do sleep 0.1; done # \(marker)"], timeout: 1)
    } catch is ToolRunner.NoAnswer {
      noAnswer = true
    }
    let returnElapsed = Date().timeIntervalSince(start)
    #expect(noAnswer, "the limit must surface as NoAnswer, not nil")
    #expect(returnElapsed < 2.5, "the throw must arrive shortly after the 1 s limit")

    // Gone by about start + 3 s: SIGTERM is ignored, SIGKILL follows at
    // about +2 s. Poll pgrep on the marker, which only the stubborn sh
    // carries (its `sleep` children do not).
    var gone = false
    while Date().timeIntervalSince(start) < 4 {
      if (try? ToolRunner.run("/usr/bin/pgrep", ["-f", marker]))?.status != 0 {
        gone = true
        break
      }
      Thread.sleep(forTimeInterval: 0.1)
    }
    #expect(gone, "the stubborn child must be gone within about 3 s")
  }

  /// 2. 300 KB — far past the 64 KB pipe buffer — arrives complete. The
  /// drain runs while the child writes, so a full buffer cannot deadlock
  /// either side and no tail is lost.
  @Test func largeOutputArrivesComplete() throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("toolrunner-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("payload.bin")
    try Data(repeating: 0x61, count: 300 * 1024).write(to: file)  // 'a', trim-proof

    let result = try ToolRunner.run("/bin/cat", [file.path])
    #expect(result?.status == 0)
    #expect(result?.output.count == 300 * 1024)
  }

  /// 3. Exit status and trimmed output: 0 with text, non-zero with none,
  /// empty output stays empty, and a program that cannot launch is nil —
  /// never `NoAnswer`, which is only for the limit.
  @Test func statusAndTrimmedOutput() throws {
    let ok = try ToolRunner.run("/bin/echo", ["  hello world  "])
    #expect(ok?.status == 0)
    #expect(ok?.output == "hello world")

    let nonzero = try ToolRunner.run("/bin/sh", ["-c", "exit 3"])
    #expect(nonzero?.status == 3)
    #expect(nonzero?.output.isEmpty == true)

    let missing = try ToolRunner.run("/nonexistent-toolrunner-program", [])
    #expect(missing == nil)
  }

  /// 4. 200 short runs from concurrent background tasks all return, with
  /// their answers intact — no lost wake-ups, no exhausted pipes.
  @Test func twoHundredConcurrentRunsAllReturn() {
    let lock = NSLock()
    var count = 0
    DispatchQueue.concurrentPerform(iterations: 200) { _ in
      if (try? ToolRunner.run("/bin/echo", ["hi"]))?.output == "hi" {
        lock.lock()
        count += 1
        lock.unlock()
      }
    }
    #expect(count == 200)
  }

  /// 5. A run called on the main thread returns: the termination handler
  /// must not need the main run loop (that is what `waitUntilExit()` did).
  @Test @MainActor func mainThreadRunReturns() {
    let result = try? ToolRunner.run("/bin/echo", ["main"])
    #expect(result?.output == "main")
  }

  /// 6. Runs that block every thread of Swift's shared pool still end: the
  /// output reader must not need a free thread of that pool. It once did,
  /// and hung the tests on a 3-core Mac.
  @Test func runsEndWhileTheSharedPoolIsBusy() async {
    let runs = 4 * ProcessInfo.processInfo.activeProcessorCount
    let answered = await withTaskGroup(of: Bool.self) { group in
      for _ in 0..<runs {
        group.addTask { (try? ToolRunner.run("/bin/echo", ["hi"], timeout: 5))?.output == "hi" }
      }
      return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
    }
    #expect(answered == runs)
  }
}
