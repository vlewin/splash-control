import Foundation

/// Runs a small helper program and waits for its end without
/// `Process.waitUntilExit()`: off the main thread that call can miss the
/// child's termination and block forever (seen once for 8.5 hours with the
/// child long gone).
enum ToolRunner {
  /// Thrown when the program does not end within the limit: no answer is
  /// not a verdict, and the caller decides what "unknown" means. The child
  /// then gets SIGTERM, and SIGKILL a second later; the caller does not wait
  /// for that.
  struct NoAnswer: Error {}

  /// The exit status and trimmed stdout (may be empty; stderr is discarded).
  /// Nil when the program cannot launch. Throws `NoAnswer` when, only with a
  /// `timeout`, it does not end in time.
  nonisolated static func run(
    _ path: String, _ args: [String], environment: [String: String]? = nil,
    timeout: TimeInterval? = nil
  ) throws -> (status: Int32, output: String)? {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: path)
    task.arguments = args
    if let environment { task.environment = environment }
    let pipe = Pipe()
    task.standardOutput = pipe
    task.standardError = FileHandle.nullDevice

    // Two things must happen: the child ends, and its output is read to the
    // end. Reading while it runs keeps a full pipe from blocking the child.
    let group = DispatchGroup()
    group.enter()
    task.terminationHandler = { _ in group.leave() }
    do { try task.run() } catch { return nil }
    let box = OutputBox()
    // A queue of its own always gets a thread. The global queue does not: when
    // callers block all of Swift's shared threads, the reader never starts.
    let queue = DispatchQueue(label: "ToolRunner")
    queue.async(group: group) {
      box.data = pipe.fileHandleForReading.readDataToEndOfFile()
    }

    guard group.wait(timeout: timeout.map { .now() + $0 } ?? .distantFuture) == .success else {
      // `box` stays unread: the reader may still be writing it.
      task.terminate()
      DispatchQueue(label: "ToolRunner.kill").asyncAfter(deadline: .now() + 1) {
        if task.isRunning { kill(task.processIdentifier, SIGKILL) }
      }
      throw NoAnswer()
    }
    let text = String(data: box.data, encoding: .utf8) ?? ""
    return (task.terminationStatus, text.trimmingCharacters(in: .whitespacesAndNewlines))
  }
}

private final class OutputBox: @unchecked Sendable {
  var data = Data()
}
