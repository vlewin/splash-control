import Darwin
import Foundation

/// A local process connected to the splash port. `connections` counts the
/// TCP streams that pid holds, so a four-worker job shows as one caller.
struct CallerInfo: Identifiable, Equatable {
  let pid: pid_t
  let process: String
  let peer: String
  let connections: Int
  var parentPID: pid_t = 0
  var parent: String = ""
  var started: String = ""
  var elapsed: String = ""

  var id: pid_t { pid }
}

/// Discovers which local processes are connected to splash.
///
/// All subprocess work runs off the main thread and is published afterwards:
/// `lsof`/`ps` call `waitUntilExit()`, which re-enters SwiftUI rendering if
/// they run in a view body or getter (ARCHITECTURE.md §2, BUG-17).
@MainActor
final class CallerMonitor: ObservableObject {
  @Published private(set) var callers: [CallerInfo] = []

  func refresh(port: Int) async {
    let ownPid = ProcessInfo.processInfo.processIdentifier
    let found = await Task.detached(priority: .utility) {
      Self.discover(port: port, excluding: ownPid)
    }.value
    callers = found
  }

  nonisolated static func discover(port: Int, excluding ownPid: pid_t) -> [CallerInfo] {
    guard let output = run("/usr/sbin/lsof", ["-nP", "-iTCP:\(port)", "-sTCP:ESTABLISHED"])
    else { return [] }
    let found = parseEstablishments(output, port: port, excluding: ownPid)
    let callers = found.keys.sorted().map { pid -> CallerInfo in
      let ps =
        run(
          "/bin/ps",
          ["-p", String(pid), "-o", "ppid=", "-o", "lstart=", "-o", "etime=", "-o", "command="]
        ) ?? ""
      let details = parseProcess(ps)
      return CallerInfo(
        pid: pid,
        process: label(details.command),
        peer: found[pid]?.peer ?? "",
        connections: found[pid]?.count ?? 0,
        parentPID: details.ppid,
        started: details.started,
        elapsed: compactElapsed(details.elapsed))
    }
    // One lookup per distinct parent, not per caller: four workers under one
    // shell share the same parent.
    var parents: [pid_t: String] = [:]
    for ppid in Set(callers.map(\.parentPID)).filter({ $0 > 0 }) {
      parents[ppid] = label(run("/bin/ps", ["-p", String(ppid), "-o", "command="]) ?? "")
    }
    return callers.map { caller in
      var result = caller
      result.parent = parents[caller.parentPID] ?? ""
      return result
    }
  }

  /// Parse the four `ps` columns. `lstart` is five space-separated tokens,
  /// so the command is everything after ppid + start + elapsed.
  nonisolated static func parseProcess(_ output: String) -> (
    ppid: pid_t, started: String, elapsed: String, command: String
  ) {
    let tokens = output.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
    guard tokens.count >= 7 else { return (0, "", "", output) }
    let ppid = pid_t(tokens[0]) ?? 0
    let started = tokens[1...5].joined(separator: " ")
    let elapsed = tokens[6]
    let command = tokens.dropFirst(7).joined(separator: " ")
    return (ppid, started, elapsed, command)
  }

  /// `ps` elapsed form (`DD-HH:MM:SS` or `HH:MM:SS`) to a short status token.
  nonisolated static func compactElapsed(_ value: String) -> String {
    let parts = value.split(separator: "-", maxSplits: 1).map(String.init)
    let days = parts.count == 2 ? Int(parts[0]) ?? 0 : 0
    let clock = (parts.last ?? "").split(separator: ":").map(String.init)
    let numbers = clock.map { Int($0) ?? 0 }
    guard !numbers.isEmpty else { return value }
    let hours = numbers.count > 2 ? numbers[0] : 0
    let minutes = numbers.count > 1 ? numbers[numbers.count - 2] : 0
    if days > 0 { return "\(days)d \(hours)h" }
    if hours > 0 { return "\(hours)h \(minutes)m" }
    if minutes > 0 { return "\(minutes)m" }
    return "\(numbers.last ?? 0)s"
  }

  /// Pure parse of `lsof` rows. Only the client side is kept: the server's
  /// rows have the port on the local side, ours on the remote side.
  nonisolated static func parseEstablishments(
    _ output: String, port: Int, excluding ownPid: pid_t
  ) -> [pid_t: (peer: String, count: Int)] {
    var found: [pid_t: (peer: String, count: Int)] = [:]
    for line in output.split(separator: "\n") {
      let columns = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
      guard columns.count > 8, let pid = pid_t(columns[1]) else { continue }
      let name = columns[8]
      guard let arrow = name.range(of: "->") else { continue }
      let local = String(name[..<arrow.lowerBound])
      let remote = String(name[arrow.upperBound...])
      // Client rows have splash on the remote side; their local address is
      // the caller's address (what we want to show).
      guard remote.hasSuffix(":\(port)"), pid != ownPid else { continue }
      let previous = found[pid]
      found[pid] = (peer: previous?.peer ?? local, count: (previous?.count ?? 0) + 1)
    }
    return found
  }

  /// Basename plus a script name when one is present. Never the full argv:
  /// tokens can carry API keys (an MCP process was seen with one on the
  /// command line), and this text is shown in the dashboard.
  /// SIGTERM only after re-confirming the row is still the same caller.
  /// Returns false when the pid changed, vanished, or is ours/splash's.
  func terminate(_ caller: CallerInfo, port: Int) async -> Bool {
    let ownPid = ProcessInfo.processInfo.processIdentifier
    let pid = caller.pid
    let terminated = await Task.detached(priority: .utility) {
      guard let output = Self.run("/usr/sbin/lsof", ["-nP", "-iTCP:\(port)", "-sTCP:ESTABLISHED"])
      else { return false }
      let found = Self.parseEstablishments(output, port: port, excluding: ownPid)
      let command = Self.run("/bin/ps", ["-p", String(pid), "-o", "command="]) ?? ""
      guard Self.canSignal(caller, command: command, found: found, ownPid: ownPid)
      else { return false }
      return kill(pid, SIGTERM) == 0
    }.value
    SplashLog.shared.log("caller_terminate pid=\(pid) result=\(terminated ? "sent" : "refused")")
    if terminated { await refresh(port: port) }
    return terminated
  }

  /// Pure guard used immediately before signalling. A pid may be reused
  /// between the poll that listed it and the click that stops it.
  nonisolated static func canSignal(
    _ caller: CallerInfo,
    command: String,
    found: [pid_t: (peer: String, count: Int)],
    ownPid: pid_t
  ) -> Bool {
    guard caller.pid != ownPid, let current = found[caller.pid],
      current.peer == caller.peer
    else { return false }
    let lower = command.lowercased()
    guard !lower.contains("server.server"), !lower.contains("serve-native") else { return false }
    return label(command) == caller.process
  }

  nonisolated static func label(_ command: String) -> String {
    let tokens = command.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
    guard let executable = tokens.first else { return "unknown" }
    let base = (executable as NSString).lastPathComponent
    let script = tokens.dropFirst().first { token in
      guard !token.hasPrefix("-") else { return false }
      return token.hasSuffix(".py") || token.hasSuffix(".js") || token.hasSuffix(".sh")
        || token.contains("/")
    }
    guard let script else { return base }
    return "\(base) · \((script as NSString).lastPathComponent)"
  }

  nonisolated private static func run(_ path: String, _ args: [String]) -> String? {
    let task = Process()
    task.launchPath = path
    task.arguments = args
    let pipe = Pipe()
    task.standardOutput = pipe
    task.standardError = FileHandle.nullDevice
    do { try task.run() } catch { return nil }
    task.waitUntilExit()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    let text = String(data: data, encoding: .utf8)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard let text, !text.isEmpty else { return nil }
    return text
  }
}
