import Darwin
import Foundation
import SplashControlKit

/// A local process connected to the splash port. `connections` counts the
/// TCP streams that pid holds, so a four-worker job shows as one caller.
struct CallerInfo: Identifiable, Equatable {
  let pid: pid_t
  let process: String
  let peer: String
  let connections: Int
  var parentPID: pid_t = 0
  var parent: String = ""
  var lineage: [String] = []
  /// All ancestor pids (nearest first), for matching an owning tool shell.
  var ancestorPIDs: [pid_t] = []
  var started: String = ""
  var elapsed: String = ""
  /// OpenCode session whose tool shell owns this caller, when known.
  var sessionID: String?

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
  @Published private(set) var openCodeSessions: [OpenCodeSession] = []

  func refresh(port: Int, splashVerified: Bool? = nil) async {
    let ownPid = ProcessInfo.processInfo.processIdentifier
    async let foundTask = Task.detached(priority: .utility) {
      Self.discover(port: port, excluding: ownPid)
    }.value
    async let sessionsTask: [OpenCodeSession] = {
      let verified: Bool
      if let splashVerified {
        verified = splashVerified
      } else {
        verified = (try? await SplashClient().status(port: port)) != nil
      }
      return await OpenCodeSessionAdapter.fetchActiveSessions(
        splashPort: port, splashVerified: verified)
    }()
    callers = await foundTask
    openCodeSessions = await sessionsTask
    let sessions = openCodeSessions
    callers = callers.map { caller in
      var result = caller
      result.sessionID = Self.sessionID(for: result, sessions: sessions)
      return result
    }
  }

  /// Match a caller to the session whose tool shell owns it.
  /// A shell whose parent is launchd is no longer in the shell registry;
  /// those orphans remain unattributed, but any live ancestor matches.
  nonisolated static func sessionID(
    for caller: CallerInfo, sessions: [OpenCodeSession]
  ) -> String? {
    let pids = [caller.pid] + caller.ancestorPIDs
    return sessions.first { session in
      guard let shellPID = session.shellPID else { return false }
      return pids.contains(shellPID)
    }?.id
  }

  func interruptOpenCodeSession(_ session: OpenCodeSession, port: Int) async -> Bool {
    let sent = await OpenCodeSessionAdapter.interruptSession(session.id)
    if sent { await refresh(port: port, splashVerified: true) }
    return sent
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
    // Cache ancestor `ps` lookups across callers: four workers under one
    // shell/agent share the same parent chain.
    var cache: [pid_t: (ppid: pid_t, command: String)?] = [:]
    func lookup(_ pid: pid_t) -> (ppid: pid_t, command: String)? {
      if let cached = cache[pid] { return cached }
      guard let raw = run("/bin/ps", ["-p", String(pid), "-o", "ppid=", "-o", "command="]) else {
        cache[pid] = .some(nil)
        return nil
      }
      let parsed = parseParentAndCommand(raw)
      cache[pid] = .some(parsed)
      return parsed
    }

    return callers.map { caller in
      var result = caller
      let chain = ancestorChain(from: caller.parentPID, lookup: lookup)
      result.lineage = chain
      result.parent = chain.last ?? ""
      result.ancestorPIDs = ancestorPIDs(from: caller.parentPID, lookup: lookup)
      return result
    }.sorted { lhs, rhs in
      let lRoot = lhs.lineage.first ?? lhs.process
      let rRoot = rhs.lineage.first ?? rhs.process
      if lRoot != rRoot { return lRoot < rRoot }
      if lhs.parentPID != rhs.parentPID { return lhs.parentPID < rhs.parentPID }
      return lhs.pid < rhs.pid
    }
  }

  private nonisolated static let wrapperExecutables: Set<String> = [
    "sh", "bash", "zsh", "dash", "fish", "env", "caffeinate", "nice", "nohup", "timeout", "uv",
    "npx",
  ]

  /// Walks `ppid` upward past shells/wrappers (bounded, cycle-safe, stopping
  /// before PID 1 / launchd) so `opencode -> zsh -> python` resolves as
  /// `["opencode", "zsh"]` rather than hiding the orchestrator behind `zsh`.
  nonisolated static func ancestorChain(
    from startPPID: pid_t,
    maxHops: Int = 5,
    lookup: (pid_t) -> (ppid: pid_t, command: String)?
  ) -> [String] {
    var pid = startPPID
    var seen: Set<pid_t> = []
    var reversed: [String] = []
    var hops = 0
    while pid > 1, hops < maxHops, !seen.contains(pid) {
      seen.insert(pid)
      hops += 1
      guard let info = lookup(pid) else { break }
      let base = executableBase(info.command)
      let lower = base.lowercased()
      if lower == "login" {
        pid = info.ppid
        continue
      }
      let isWrapper = wrapperExecutables.contains(lower)
      reversed.append(isWrapper ? base : label(info.command))
      if !isWrapper { break }
      pid = info.ppid
    }
    return reversed.reversed()
  }

  /// Every ancestor pid (nearest first), unbounded by the wrapper display
  /// rule so a shell buried behind `sh`/`zsh` still matches its session.
  nonisolated static func ancestorPIDs(
    from startPPID: pid_t,
    maxHops: Int = 5,
    lookup: (pid_t) -> (ppid: pid_t, command: String)?
  ) -> [pid_t] {
    var pid = startPPID
    var seen: Set<pid_t> = []
    var pids: [pid_t] = []
    while pid > 1, pids.count < maxHops, !seen.contains(pid) {
      seen.insert(pid)
      pids.append(pid)
      guard let info = lookup(pid) else { break }
      pid = info.ppid
    }
    return pids
  }

  nonisolated static func parseParentAndCommand(_ output: String) -> (
    ppid: pid_t, command: String
  )? {
    let tokens = output.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
    guard tokens.count >= 2, let ppid = pid_t(tokens[0]) else { return nil }
    return (ppid, tokens.dropFirst().joined(separator: " "))
  }

  private nonisolated static func executableBase(_ command: String) -> String {
    guard let executable = command.split(whereSeparator: { $0 == " " || $0 == "\t" }).first else {
      return ""
    }
    return (String(executable) as NSString).lastPathComponent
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

  nonisolated static func compactElapsed(sinceEpochMs: Int64?, now: Date = Date()) -> String {
    guard let sinceEpochMs, sinceEpochMs > 0 else { return "" }
    let totalSeconds = max(
      0, Int((now.timeIntervalSince1970 * 1000.0 - Double(sinceEpochMs)) / 1000.0))
    let days = totalSeconds / 86_400
    let hours = (totalSeconds % 86_400) / 3600
    let minutes = (totalSeconds % 3600) / 60
    let seconds = totalSeconds % 60
    if days > 0 { return "\(days)d \(hours)h" }
    if hours > 0 { return "\(hours)h \(minutes)m" }
    if minutes > 0 { return "\(minutes)m" }
    return "\(seconds)s"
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
    let tail = Array(tokens.dropFirst())
    if let modIdx = tail.firstIndex(of: "-m"), modIdx + 1 < tail.count,
      !tail[modIdx + 1].hasPrefix("-")
    {
      return "\(base) · \(tail[modIdx + 1])"
    }
    let script = tail.first { token in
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
