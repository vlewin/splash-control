import Combine
import Darwin
import Foundation
import SplashControlKit

/// Owns the splash server process.
///
/// One mode: whatever is listening on `config.port` is the managed server,
/// whether `start()` spawned it or adopted a run that was already up. Both are
/// stopped, restarted and read the same way.
@MainActor
final class SplashProcess: ObservableObject {
  enum State: Equatable {
    case stopped
    case starting
    case restarting
    case running
    case failed(String)

    var logName: String {
      switch self {
      case .stopped: return "stopped"
      case .starting: return "starting"
      case .restarting: return "restarting"
      case .running: return "running"
      case .failed(let msg): return "failed(\(msg.prefix(60)))"
      }
    }
  }

  var isBusy: Bool {
    switch state {
    case .starting, .restarting: return true
    default: return false
    }
  }

  @Published private(set) var state: State = .stopped {
    willSet {
      if newValue != state {
        SplashLog.shared.log("state \(state.logName) -> \(newValue.logName)")
      }
    }
  }
  /// When .starting was set; used to compute startup duration.
  private var startTimestamp: Date?
  /// When "Ready" was received.
  private var readyTimestamp: Date?
  /// Derived: seconds from start to ready (nil until ready).
  var startupDuration: TimeInterval? {
    guard let start = startTimestamp, let ready = readyTimestamp else { return nil }
    return ready.timeIntervalSince(start)
  }
  /// Tailing console lines ("Loading · …", "Ready · …", "Error · …").
  @Published private(set) var console: [String] = []

  /// Set by AppDelegate: called once with the user-facing message when a
  /// probe gets no answer and the operation ends. "No answer" is never
  /// guessed around — it is not "port free" and not "no flags".
  var onBlocked: ((String) -> Void)?

  /// Set by AppDelegate: called once per ended server, true when the app was
  /// asked to stop it. A restart does not pass here.
  var onServerEnded: ((_ requested: Bool) -> Void)?

  /// The command line of the adopted server, from
  /// `sysctl KERN_PROCARGS2` (exact argv; `ps` only as fallback). Recorded on
  /// adoption because "what is actually running" is otherwise invisible: the
  /// tray only ever sees its own config, which may name a different model
  /// entirely — and because that argv is what the config is synced from.
  @Published private(set) var adoptedArgs: [String]?
  /// The `--model` value parsed out of `adoptedArgs`, when there is one.
  var adoptedModel: String? { ServerArguments.parseModel(adoptedArgs) }
  /// The argv of a server **we** launched. `nil` until `start()` runs.
  @Published private(set) var launchedArgs: [String]?

  /// Does the process actually running use the same memory flags as the saved
  /// config? `nil` when neither the launched nor the adopted command line is
  /// known (nothing has started yet).
  var runningMatchesSaved: Bool? {
    guard let running = launchedArgs ?? adoptedArgs else { return nil }
    return ServerArguments.memoryFlags(running) == ServerArguments.memoryFlags(launchArgs)
  }

  /// Whether an adoption must be (re-)recorded: the first listener, or one
  /// whose pid differs from the remembered adopted pid. Same pid: nothing
  /// new to record. No pid: nothing to record.
  ///
  /// An own, still running server never reaches `recordAdoption`: `start()`
  /// stops its own process before the port check, and `reconcile` records
  /// only from the branch without an own process.
  nonisolated static func shouldRecordAdoption(rememberedPid: pid_t?, newPid: pid_t?) -> Bool {
    guard let newPid else { return false }
    return rememberedPid != newPid
  }

  /// Whether a listener answering a poll is a NEW server and not the one being
  /// stopped: with no stop asked for, yes — whatever the listener is. After a
  /// stop, only a process that started after it: the ending server keeps
  /// answering /status for a few seconds while it finishes a request, and its
  /// pid says nothing here (the launched process can be a launcher whose child
  /// holds the port). An unknown start time counts as "before the stop".
  nonisolated static func isNewServer(stopAskedAt: Date?, startedAt: Date?) -> Bool {
    guard let stopAskedAt else { return true }
    guard let startedAt else { return false }
    return startedAt > stopAskedAt
  }

  /// Records what an adopted server is actually running. Recorded on
  /// adoption because "what is actually running" is otherwise invisible: the
  /// tray only ever sees its own config, which may name a different model
  /// entirely — and because that argv is what the config is synced from.
  /// Re-recorded when the listener's pid differs from the remembered one:
  /// after "our server ended and another was adopted", the old argv
  /// describes a dead server.
  private func recordAdoption(pids: [pid_t]) {
    guard let pid = pids.first else { return }
    guard Self.shouldRecordAdoption(rememberedPid: adoptedPid, newPid: pid) else { return }
    let args =
      Self.processArgs(pid: pid)
      ?? Self.runTool("/bin/ps", ["-p", String(pid), "-o", "args="])?
      .split(separator: " ").map(String.init)
    adoptedArgs = args.map {
      $0
        + ServerArguments.launcherFlags(
          servedBy: $0, savedLanguageOnly: config.languageOnly)
    }
    // The adopted server is the managed one now: the argv of a server we
    // launched describes a process that is gone, and the pid is what the
    // recovery checks before starting another server. A NEW server is a
    // fresh story: a previous end no longer blocks the recovery and a stop
    // asked for before it no longer applies. The same pid must not clear
    // them — a server that got SIGTERM can answer one more poll.
    adoptedPid = pid
    launchedArgs = nil
    serverEverRunning = true
    startedByRecovery = false
    // A NEW server is a fresh story: a previous end no longer blocks the
    // recovery and a stop asked for before it no longer applies. Only one that
    // started after the stop is new — the ending server answers one more poll
    // and its stop must survive (`isNewServer`).
    if Self.isNewServer(
      stopAskedAt: stopRequestedAt, startedAt: Self.processStartedAt(pid: pid))
    {
      serverEndedHandled = false
      stopRequestedAt = nil
      recoveryGeneration += 1
    }
    let shown = args?.map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " ")
    SplashLog.shared.log(
      "adopt_listener_args pid=\(pid) args=\(shown ?? "unknown")"
        + " model=\(adoptedModel ?? "unknown")")
  }

  /// When `pid` started, from the kernel (`sysctl KERN_PROC_PID`,
  /// `kp_proc.p_starttime`). Nil when the kernel does not answer — a gone pid,
  /// for instance — and `isNewServer` then reads it as "before the stop".
  nonisolated static func processStartedAt(pid: pid_t) -> Date? {
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    guard sysctl(&mib, 4, &info, &size, nil, 0) == 0,
      size == MemoryLayout<kinfo_proc>.stride
    else { return nil }
    let started = info.kp_proc.p_starttime
    return Date(
      timeIntervalSince1970:
        TimeInterval(started.tv_sec) + TimeInterval(started.tv_usec) / 1_000_000)
  }

  /// Exact argv of `pid` via sysctl KERN_PROCARGS2 (no shell splitting).
  nonisolated static func processArgs(pid: pid_t) -> [String]? {
    var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var buf = [UInt8](repeating: 0, count: size)
    guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return nil }
    return parseProcArgs(Array(buf.prefix(size)))
  }

  /// Layout: Int32 argc, exec path, NUL padding, then argc NUL-terminated
  /// args.
  nonisolated static func parseProcArgs(_ buf: [UInt8]) -> [String]? {
    guard buf.count >= 4 else { return nil }
    let argc = Int32(
      UInt32(buf[0]) | UInt32(buf[1]) << 8 | UInt32(buf[2]) << 16 | UInt32(buf[3]) << 24)
    guard argc > 0 else { return nil }
    var i = 4
    while i < buf.count, buf[i] != 0 { i += 1 }  // exec path
    guard i < buf.count else { return nil }
    while i < buf.count, buf[i] == 0 { i += 1 }  // padding
    var args: [String] = []
    while args.count < Int(argc) {
      var j = i
      while j < buf.count, buf[j] != 0 { j += 1 }
      guard j < buf.count else { return nil }  // truncated
      args.append(String(decoding: buf[i..<j], as: UTF8.self))
      i = j + 1
    }
    return args
  }

  /// Resolved splash binary version ("1.2.0" from `splash --version`).
  @Published private(set) var splashVersion: String?

  /// Long flags the resolved binary's `serve --help` advertises, probed
  /// synchronously by `start()` immediately before the argv is built.
  ///
  /// Empty when the binary advertises nothing we asked about — and empty if
  /// the probe fails. Both mean "pass no optional flag", which is the
  /// conservative answer: an unknown flag makes strict `parse_args` refuse to
  /// start, so a failed probe must never widen the command line.
  ///
  /// Deliberately *not* filled by the launch-time `--version` probe. That one
  /// is asynchronous, and `autoStart` races it: the flag set would arrive
  /// after the argv was built, so a gated flag the user configured would be
  /// dropped on exactly the spawn where they set it. The only consumer is
  /// `buildLaunchArgs`, so the only correct place to resolve it is the spawn.
  private(set) var serveFlags: Set<String> = []
  /// `--kv-format` exists in older releases too, so the flag name alone cannot
  /// prove NVFP4 support. The value appears only in 1.8.0's `serve --help`.
  private var serveSupportsNVFP4 = false
  /// `--kv-format q4_gs32_zpf16` is Muse Glimmer-only and 1.9.1-only; like
  /// nvfp4, the value appears only in that release's `serve --help`.
  private var serveSupportsQ4KV = false
  /// 1.8.1 widened `--strict-thinking` to `[auto|on|off]`; the help synopsis
  /// spells that form, so its presence is the capability probe.
  private var serveSupportsStrictThinkingModes = false

  private var process: Process?
  private var config: SplashConfig
  /// Whether the managed server reached `.running` since it was started or
  /// adopted. A server that never became ready is a broken setting, never
  /// recovered by itself.
  private var serverEverRunning = false
  /// Whether the current server is the one the recovery started. Its end before
  /// it is ready counts as the next attempt instead of `never_ran` — a start the
  /// recovery made that dies early would otherwise end the story silently.
  private var startedByRecovery = false
  /// When a stop was asked for in the app (`stop()`, `stopListener()`,
  /// `stopForQuit()`); nil when none was. Cleared when the app starts, restarts
  /// or adopts a new server. Never cleared by a healthy poll: a server that got
  /// SIGTERM can still answer one more poll, and it must not come back
  /// afterwards. The time is kept with the flag because only a listener that
  /// started after it is a new server (`isNewServer`).
  private var stopRequestedAt: Date?
  private var stopRequested: Bool { stopRequestedAt != nil }
  /// One ended server is acted on once, whichever caller comes first
  /// (termination handler or reconcile).
  private var serverEndedHandled = false
  /// The pid of the adopted server, remembered at adoption so the recovery
  /// can prove it is really gone before starting another one.
  private var adoptedPid: pid_t?
  /// How often the app may start an ended server again (3 in 10 minutes).
  /// Internal so tests can consume the count without a real server.
  var recoveryLimit = RecoveryLimit()
  /// Rises at every `start()` and every newly recorded adoption: it marks
  /// the server story a scheduled recovery check belongs to. A check that
  /// fires after the counter moved is about a server gone from the story.
  private var recoveryGeneration = 0
  /// Tail of the restart queue. Restarts chain onto it instead of running on
  /// top of a restart that is still mid-kill: the bench run's LoRA restore
  /// (AppDelegate's phase sink) and a Coding-bench "Fresh server" click
  /// overlapped, spawning two servers and wiping the cache under a starting one.
  private var restartChain: Task<Void, Never>?

  init(config: SplashConfig) {
    self.config = config
    refreshSplashVersion()
  }

  func updateConfig(_ new: SplashConfig) {
    self.config = new
    refreshSplashVersion()
  }

  /// Testing seam: inject the capability set as if the binary's `serve --help`
  /// advertised it, so gated-argument tests need no real splash probe.
  func stubServeFlagsForTesting(_ flags: Set<String>) { serveFlags = flags }

  /// Testing seam: enter a state directly, so the restart state transitions
  /// (`start()` keeping `.restarting`, `reconcile` fallbacks) are assertable
  /// without spawning a server.
  func enterStateForTesting(_ newState: State) { state = newState }

  /// Testing seam: register a live child as ours, so `start()`'s stop and the
  /// restart paths are assertable without `SPLASH_CONTROL_NO_SPAWN` allowing
  /// a real spawn.
  func setOwnedProcessForTesting(_ proc: Process?) { process = proc }

  /// Testing seam: the pid the recovery checks before starting another
  /// server, without a real adoption.
  func setAdoptedPidForTesting(_ pid: pid_t?) { adoptedPid = pid }

  /// Testing seam: the argv a recovery parses the served model from, so the
  /// recovery's serving model is assertable without a spawn.
  func setLaunchedArgsForTesting(_ args: [String]?) { launchedArgs = args }

  /// Testing seam: replaces the restart a recovery performs. The capture is
  /// the recovery's whole side effect in a test — no queue, no spawn.
  var recoveryRestartForTesting: ((String?) -> Void)?

  /// Testing seam: the pause before a recovery re-check (production: 1 s).
  var recoveryDelayForTesting: TimeInterval?

  /// Testing seam: whether a restart is still in the queue, so a test waits for
  /// the queue to drain instead of guessing how long one unit takes.
  var isRestartQueuedForTesting: Bool { restartChain != nil }

  /// Testing seams for the synchronous probes; nil means the production
  /// value. Instance values, so tests running in parallel cannot see each
  /// other's. Set only by tests, before the call under test.
  var lsofPathForTesting: String?
  var splashBinaryForTesting: String?
  var probeTimeoutForTesting: TimeInterval?

  /// The probe limit: 10 s per check (the owner's decision). A check that
  /// gets no answer within it throws, never guesses.
  private var probeLimit: TimeInterval { probeTimeoutForTesting ?? 10 }

  /// Runs `<binary> --version` off the main thread; publishes the parsed version.
  func refreshSplashVersion() {
    let binary = resolveBinary()
    let args: [String] = binary == "/usr/bin/env" ? ["splash", "--version"] : ["--version"]
    Task.detached {
      let version = Self.capture(binary: binary, args: args, timeout: 10).flatMap(Self.parseVersion)
      guard let version else { return }  // No answer: keep the version already shown.
      await MainActor.run { self.splashVersion = version }
    }
  }

  /// Synchronous subprocess capture with the launcher's PATH resolved, so the
  /// `splash` launcher can find its Python runtime from a launchd-spawned GUI.
  /// Nil when the program cannot launch, ends without output, or — only with
  /// a `timeout` — gets no answer; callers that must tell "no answer" from
  /// "no output" use `captureThrowing`.
  nonisolated static func capture(
    binary: String, args: [String], timeout: TimeInterval? = nil
  ) -> String? {
    try? captureThrowing(binary: binary, args: args, timeout: timeout)
  }

  /// `capture`, but a program that does not end within `timeout` throws
  /// `ToolRunner.NoAnswer`: no answer is not a verdict, and the start path
  /// must not read it as "no flags" or "port free".
  nonisolated static func captureThrowing(
    binary: String, args: [String], timeout: TimeInterval? = nil
  ) throws -> String? {
    var env = ProcessInfo.processInfo.environment
    let inherited = env["PATH"] ?? ""
    env["PATH"] =
      "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
      + (inherited.isEmpty ? "" : ":\(inherited)")
    guard let result = try ToolRunner.run(binary, args, environment: env, timeout: timeout)
    else { return nil }
    return result.output.isEmpty ? nil : result.output
  }

  /// "Splash 1.2.0" → "1.2.0", or the whole trimmed output as fallback.
  nonisolated static func parseVersion(_ output: String) -> String? {
    for token in output.split(whereSeparator: { $0.isWhitespace || $0 == "\n" }) {
      let t = String(token)
      if t.first?.isNumber == true, t.contains(".") { return t }
    }
    return output.isEmpty ? nil : output
  }

  /// Every long flag `splash serve --help` lists, used to gate optional flags.
  /// Only a token at the start of a line counts: argparse prints each option
  /// there, while prose that merely mentions a flag ("needs --max-cache-disk")
  /// does not. Scanning every token would pick up mentions of flags the parser
  /// does not accept — which is the crash-loop this whole mechanism avoids.
  nonisolated static func longFlags(_ help: String) -> Set<String> {
    var out: Set<String> = []
    for line in help.split(separator: "\n", omittingEmptySubsequences: false) {
      var rest = Substring(line)
      while let first = rest.first, first == " " || first == "\t" { rest = rest.dropFirst() }
      guard rest.hasPrefix("--") else { continue }
      let token = rest.prefix { $0.isLetter || $0.isNumber || $0 == "-" }
      if token.count > 2 { out.insert(String(token)) }
    }
    return out
  }

  /// The flags `buildLaunchArgs` gates on. A flag absent from this list is
  /// never passed, whatever the config says.
  nonisolated static let gatedFlags = [
    "--persistent-cache", "--cache-dir", "--idle-release", "--served-model-name",
    "--announce-served-name",
    "--default-reasoning-effort", "--disable-ane", "--state-format", "--cached-states", "--weights",
    "--max-concurrent-requests", "--allow-idle-sleep", "--expert-memory", "--ple-memory",
    "--sparse-kv-memory", "--verify-rows", "--activations", "--model-dir", "--loop-adapter",
    "--strict-thinking", "--ple-file-cache", "--expert-file-cache", "--gpu-share", "--lora",
  ]

  /// Fills `serveFlags` from the binary about to be exec'd. Runs once per spawn
  /// and blocks for the length of one `--help` (at most `probeLimit`), which
  /// is inside the cost `start()` already pays: it calls `stop()`, which waits
  /// on a process. A `--help` that gets no answer throws before anything is
  /// assigned: the known flags and both booleans stay untouched.
  private func probeServeFlags(binary: String) throws {
    let args: [String] =
      binary == "/usr/bin/env" ? ["splash", "serve", "--help"] : ["serve", "--help"]
    let help = try Self.captureThrowing(binary: binary, args: args, timeout: probeLimit)
    serveFlags = help.map(Self.longFlags) ?? []
    serveSupportsNVFP4 = help?.contains("nvfp4") ?? false
    serveSupportsQ4KV = help?.contains("q4_gs32_zpf16") ?? false
    serveSupportsStrictThinkingModes = help?.contains("auto|on|off") ?? false
  }

  /// Which gated flags this config wants *and* the binary advertises. Logged so
  /// a silently-omitted flag is diagnosable from the tray log rather than only
  /// by reading `ps` output.
  private func gatedFlags(_ binary: String) -> [String] {
    var want: [String] = []
    if config.persistentCache { want.append("--persistent-cache") }
    if LaunchArguments.sanitizedCacheDir(config.cacheDir) != nil { want.append("--cache-dir") }
    if let idle = config.idleRelease, !idle.isEmpty { want.append("--idle-release") }
    if let name = config.servedModelName?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
      want.append("--served-model-name")
    }
    if config.announceServedName { want.append("--announce-served-name") }
    if let e = config.reasoningEffort, !e.isEmpty { want.append("--default-reasoning-effort") }
    if config.disableAne { want.append("--disable-ane") }
    if config.allowIdleSleep { want.append("--allow-idle-sleep") }
    if let sf = config.stateFormat, !sf.isEmpty { want.append("--state-format") }
    if let cs = config.cachedStates, !cs.isEmpty { want.append("--cached-states") }
    if let w = config.weights, !w.isEmpty { want.append("--weights") }
    if config.maxConcurrentRequests != nil { want.append("--max-concurrent-requests") }
    if let v = config.expertMemory, !v.isEmpty { want.append("--expert-memory") }
    if let v = config.pleMemory, !v.isEmpty { want.append("--ple-memory") }
    if let v = config.sparseKvMemory, !v.isEmpty { want.append("--sparse-kv-memory") }
    if let v = config.verifyRows, !v.isEmpty { want.append("--verify-rows") }
    if let a = config.activations, !a.isEmpty { want.append("--activations") }
    if config.loopAdapterEnabled, LaunchArguments.sanitizedLoopAdapter(config.loopAdapter) != nil {
      want.append("--loop-adapter")
    }
    return want.filter { serveFlags.contains($0) }
  }

  // MARK: - Launch

  /// Split a PATH value and drop duplicates (GUI launch inherits the shell's
  /// PATH, which on this machine carries repeated entries).
  private static func pathDirs(_ path: String) -> [String] {
    var seen = Set<String>()
    return path.split(separator: ":").map(String.init).filter {
      !$0.isEmpty && seen.insert($0).inserted
    }
  }

  func resolveBinary() -> String {
    if let override = config.splashPath, !override.isEmpty,
      FileManager.default.isExecutableFile(atPath: override)
    {
      return override
    }
    for candidate in ["/opt/homebrew/bin/splash", "/usr/local/bin/splash"] {
      if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
    }
    return "/usr/bin/env"  // + "splash" appended to args
  }

  /// Coding bench: LoRA for one run, replacing config.loraAdapter while active.
  /// Published because the restart bar hides its buttons while a run holds the
  /// override (a Discard would write the run's adapter into the saved config).
  @Published var benchLoRAOverrideActive = false
  var benchLoRAOverride: String? = nil

  /// Mirrors `splash serve --help`; nil/empty config values are omitted
  /// so the server's own defaults (SPLASH_PORT, SPLASH_API_KEY, …) apply.
  var launchArgs: [String] {
    var cfg = config
    if benchLoRAOverrideActive { cfg.loraAdapter = benchLoRAOverride }
    return Self.buildLaunchArgs(
      cfg, supports: serveFlags, supportsNVFP4: serveSupportsNVFP4,
      supportsQ4KV: serveSupportsQ4KV,
      supportsStrictThinkingModes: serveSupportsStrictThinkingModes)
  }

  /// The environment the child gets: PATH widened for a GUI launch (launchd
  /// hands apps a minimal one), the user's `envVars` lines, plus the API key.
  /// The key travels here and not on argv, which `ps` shows to every account
  /// on the machine; the dedicated key field wins over a line naming it.
  nonisolated static func buildLaunchEnvironment(
    _ cfg: SplashConfig, base: [String: String] = ProcessInfo.processInfo.environment
  ) -> [String: String] {
    var env = base
    let inherited = env["PATH"] ?? ""
    env["PATH"] =
      "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
      + (inherited.isEmpty ? "" : ":\(inherited)")
    for pair in parseEnvironment(cfg.envVars).pairs { env[pair.name] = pair.value }
    if let k = cfg.apiKey, !k.isEmpty { env["SPLASH_API_KEY"] = k }
    return env
  }

  /// Parse the free-form environment field, one `KEY=VALUE` per line.
  /// Pairs keep the user's order (the preview shows it); a line without `=`,
  /// an empty key, or a key with whitespace is skipped and its 1-based line
  /// number returned, so Settings can name it instead of half-forwarding it.
  nonisolated static func parseEnvironment(_ raw: String?)
    -> (pairs: [(name: String, value: String)], invalidLines: [Int])
  {
    var pairs: [(name: String, value: String)] = []
    var invalid: [Int] = []
    for (index, line) in (raw ?? "").split(separator: "\n", omittingEmptySubsequences: false)
      .enumerated()
    {
      let text = line.trimmingCharacters(in: .whitespaces)
      if text.isEmpty { continue }
      guard let equals = text.firstIndex(of: "=") else {
        invalid.append(index + 1)
        continue
      }
      let name = text[..<equals].trimmingCharacters(in: .whitespaces)
      guard !name.isEmpty, !name.contains(where: \.isWhitespace) else {
        invalid.append(index + 1)
        continue
      }
      pairs.append(
        (name, String(text[text.index(after: equals)...]).trimmingCharacters(in: .whitespaces)))
    }
    return (pairs, invalid)
  }

  /// The preview's `KEY=VALUE` words, with secret-looking values masked: the
  /// command is on screen and one click from the pasteboard, while the child
  /// still receives the real value.
  nonisolated static func environmentPreview(_ raw: String?) -> [String] {
    parseEnvironment(raw).pairs.map { pair in
      isSecretEnvironmentName(pair.name)
        ? "\(pair.name)=\(maskedValue)" : "\(pair.name)=\(pair.value)"
    }
  }

  /// Whether a preview hides a value, so Settings can say the copy is masked.
  nonisolated static func masksEnvironment(_ raw: String?) -> Bool {
    parseEnvironment(raw).pairs.contains { isSecretEnvironmentName($0.name) }
  }

  nonisolated static let maskedValue = "••••••"
  nonisolated static func isSecretEnvironmentName(_ name: String) -> Bool {
    let upper = name.uppercased()
    return ["TOKEN", "KEY", "SECRET", "PASSWORD"].contains { upper.contains($0) }
  }

  /// Whether the probed binary accepts `--disable-ane` (splash 1.3.0+).
  var supportsDisableAne: Bool { serveFlags.contains("--disable-ane") }
  var supportsNVFP4: Bool { serveSupportsNVFP4 }
  var supportsQ4KV: Bool { serveSupportsQ4KV }
  /// Whether the probed binary accepts `--loop-adapter` (splash 1.7.7+).
  var supportsLoopAdapter: Bool { serveFlags.contains("--loop-adapter") }

  /// The exact command `start()` will run — surfaced in Settings so the user
  /// can see (and copy) what the app applies.
  var launchCommandPreview: String {
    let binary = resolveBinary()
    // Plain shell form: `splash serve --…` (or the configured full path).
    let command =
      binary == "/usr/bin/env" || binary.hasSuffix("/splash")
      ? ["splash"]
      : [binary]
    return (Self.environmentPreview(config.envVars) + command + launchArgs)
      .joined(separator: " ")
  }

  /// The address a client on another device must use: `lan` and `all` both mean
  /// this Mac's own LAN address, and with none of those loopback is the only
  /// honest answer. Display-only — the app's own client always uses 127.0.0.1.
  var endpointHost: String {
    guard config.bindScope != "loopback" else { return "127.0.0.1" }
    let lan = Self.lanIPv4Address()
    if config.bindScope == "all" { return lan ?? "127.0.0.1" }
    return LaunchArguments.bindHost(config.bindScope, custom: config.bindHost, lan: lan)
      ?? "127.0.0.1"
  }

  /// The OpenAI-compatible base URL clients are pointed at. The thing a user
  /// configures Cline / OpenCode / Aider with, and the reason the menu has a
  /// "copy endpoint" action at all.
  var endpointURL: String { "http://\(endpointHost):\(config.port)/v1" }

  /// A runnable request against the *serving* model, falling back to the
  /// configured one when `/status` has not answered yet. Uses the configured
  /// API key when there is one, so the snippet is copy-pasteable as-is rather
  /// than needing a second edit.
  ///
  /// `serving` is passed in rather than read, because the tray holds two model
  /// facts (`config.model` and what `/status` reports) and a snippet naming the
  /// wrong one is the exact confusion the menu's mismatch row warns about.
  func curlSnippet(serving: String?) -> String {
    let model = (serving?.isEmpty == false ? serving : nil) ?? config.model
    var fields = [
      "\"model\": \"\(model)\"",
      "\"messages\": [{\"role\": \"user\", \"content\": \"Say hello in one sentence.\"}]",
    ]
    if let key = config.apiKey, !key.isEmpty { fields.append("\"api_key\": \"\(key)\"") }
    return "curl \(endpointURL)/chat/completions \\\n"
      + "  -H 'Content-Type: application/json' \\\n"
      + "  -d '{" + fields.joined(separator: ", ") + "}'"
  }

  /// The exact `splash serve` command line for a config. The rules live in the
  /// kit's `LaunchArguments`; this is the app's one-line adapter, supplying the
  /// two facts only the app has — this Mac's LAN address and the log sink.
  /// Scripts/check_core.sh asserts the result, because a wrong flag here is
  /// invisible until the server refuses to start.
  nonisolated static func buildLaunchArgs(
    _ cfg: SplashConfig, supports: Set<String> = [], supportsNVFP4: Bool = false,
    supportsQ4KV: Bool = false, supportsStrictThinkingModes: Bool = false
  ) -> [String] {
    LaunchArguments.buildLaunchArgs(
      cfg, supports: supports, supportsNVFP4: supportsNVFP4, supportsQ4KV: supportsQ4KV,
      supportsStrictThinkingModes: supportsStrictThinkingModes, lan: lanIPv4Address(),
      log: { SplashLog.shared.log($0) })
  }

  /// The Hub cache a config's env lines name, if any: `HF_HUB_CACHE` first,
  /// else `HF_HOME` + `/hub` (huggingface_hub's own rule; an explicit
  /// `HF_HUB_CACHE` outranks it). Points the app's model scan at the folder
  /// the server will read. Nil = no usable value: nothing set, a relative
  /// path, or an empty value.
  nonisolated static func hubCacheDirectory(_ raw: String?) -> String? {
    let pairs = parseEnvironment(raw).pairs
    func value(_ name: String) -> String? {
      guard let pair = pairs.first(where: { $0.name == name }), !pair.value.isEmpty else {
        return nil
      }
      let expanded = (pair.value as NSString).expandingTildeInPath
      return expanded.hasPrefix("/") ? expanded : nil
    }
    if let hub = value("HF_HUB_CACHE") { return hub }
    guard let home = value("HF_HOME") else { return nil }
    return (home as NSString).appendingPathComponent("hub")
  }

  /// This Mac's first non-loopback IPv4 address, preferring a routable one over
  /// a self-assigned 169.254 lease. nil when the Mac has no LAN IPv4 address at
  /// all; IPv6 is not offered because `--host` cannot bind it.
  nonisolated static func lanIPv4Address() -> String? {
    var head: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&head) == 0, let first = head else { return nil }
    defer { freeifaddrs(head) }
    var linkLocal: String?
    for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
      let flags = Int32(entry.pointee.ifa_flags)
      guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0,
        let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET)
      else { continue }
      var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
      guard
        getnameinfo(
          address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0,
          NI_NUMERICHOST) == 0
      else { continue }
      let text = String(cString: buffer)
      if text.hasPrefix("169.254.") {
        linkLocal = linkLocal ?? text
      } else {
        return text
      }
    }
    return linkLocal
  }

  // The no-answer messages: the operation ends, the user is told, nothing is
  // guessed ("no answer" is not "port free", not "no flags").
  private static func noAnswerPort(_ port: Int, note: String = "Nothing was changed. ") -> String {
    "Server not started. macOS did not answer whether port \(port) is free. \(note)Please try again."
  }

  private static let oldServerStopped = "The old server was stopped. "

  private static let noAnswerHelp =
    "Server not started. splash did not answer within 10 seconds. Try again, or check your splash installation."

  /// A probe that got no answer ends the operation here: the failure is
  /// shown, the user is told once, and the message goes back to the caller.
  @discardableResult
  private func blocked(_ message: String) -> String {
    state = .failed(message)
    SplashLog.shared.log("blocked reason=no_answer port=\(config.port)")
    onBlocked?(message)
    return message
  }

  @discardableResult
  func start() -> String? { start(note: "Nothing was changed. ") }

  /// `note`: what the caller already did, for the message of a blocked start.
  /// `resetRecoveryLimit` false marks the start a recovery restart performs.
  private func start(note: String, resetRecoveryLimit: Bool = true) -> String? {
    // Resolve the capability set synchronously at the top of every start path,
    // before anything is stopped: a `--help` that gets no answer must end the
    // start with the user told, not with the old server stopped and nothing
    // replacing it. Doing it at launch time raced `autoStart` and silently
    // dropped the gated flags on the first spawn after a boot, and an adopted
    // server never reaches the spawn below at all.
    let binary = splashBinaryForTesting ?? resolveBinary()
    do {
      try probeServeFlags(binary: binary)
    } catch {
      return blocked(Self.noAnswerHelp)
    }
    SplashLog.shared.log(
      "serve_flags_probe n=\(serveFlags.count) gated=\(gatedFlags(binary).joined(separator: ","))")
    // Only stop a process we already own; when stopped, adopt a live listener
    // below instead of killing a server that is already running. The port
    // check stays *after* this stop: run first, it would adopt the app's own
    // still-running process and start nothing.
    let ownsServer = process != nil
    if ownsServer {
      stop()
    }
    // A start the app performs ends every previous "stopped" story: a stop
    // is no longer asked for (the internal stop() above must not leave the
    // flag set), one ended server is no longer pending, and the server has
    // not run yet. A start the user asked for begins the recovery count
    // fresh; a recovery's own restart keeps it.
    stopRequestedAt = nil
    serverEndedHandled = false
    serverEverRunning = false
    // The start the recovery performs owns the next end: a server it started
    // that ends before it is ready is the next attempt, not `never_ran`.
    startedByRecovery = !resetRecoveryLimit
    recoveryGeneration += 1
    if resetRecoveryLimit { recoveryLimit.reset() }
    console = []
    let listeners: [pid_t]
    do {
      listeners = try listenerPids(port: config.port)
    } catch {
      return blocked(
        Self.noAnswerPort(config.port, note: ownsServer ? Self.oldServerStopped : note))
    }
    if !listeners.isEmpty {
      SplashLog.shared.log("adopt_listener port=\(config.port) pids=\(listeners)")
      recordAdoption(pids: listeners)
      // The adopted server runs now — even when its pid is the one already
      // remembered (recordAdoption then records nothing new).
      serverEverRunning = true
      state = .running
      return "splash already listening on port \(config.port)"
    }
    // Port free (or lsof unavailable) -> fall through to launch.

    // Every server run starts with an empty server log. Rotating here, before
    // the spawn, is what makes the file a *session* log: the `$ splash serve
    // …` echo and the first `Loading ·` line are its first two lines, and
    // nothing from the previous run is mixed in. `start()` is the only place
    // that spawns, so restart, sleep/wake recovery and the memory guard all
    // get it. Recorded in the tray channel because the server log it resets
    // cannot say so itself.
    // `make test` sets SPLASH_CONTROL_NO_SPAWN: a test that reaches here must
    // never launch the real splash binary (it loads the user's model).
    if ProcessInfo.processInfo.environment["SPLASH_CONTROL_NO_SPAWN"] != nil {
      SplashLog.shared.log("spawn_refused SPLASH_CONTROL_NO_SPAWN")
      return "spawn disabled (SPLASH_CONTROL_NO_SPAWN)"
    }
    SplashLog.shared.rotateNow(.server)
    SplashLog.shared.log("server_log_reset before_start port=\(config.port)")

    let proc = Process()
    // `serve` is a splash subcommand — invoke via the `splash` launcher.
    // `serve` is already launchArgs[0] — the executable name supplies the rest.
    let args = launchArgs
    proc.executableURL = URL(fileURLWithPath: binary)
    proc.arguments = args
    // GUI apps inherit a minimal PATH (launchd); ensure Homebrew + standard
    // dirs are visible so the `splash` launcher can find its Python runtime.
    let env = Self.buildLaunchEnvironment(config)
    proc.environment = env
    let pipe = Pipe()
    proc.standardOutput = pipe
    proc.standardError = pipe
    proc.standardInput = FileHandle.nullDevice
    pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
      let available = handle.availableData
      guard !available.isEmpty else { return }
      let text = String(data: available, encoding: .utf8) ?? ""
      let lines = text.split(separator: "\n").map(String.init)
      Task { @MainActor in
        self?.appendConsole(lines)
      }
    }

    proc.terminationHandler = { [weak self, pipe, proc] _ in
      // Break the pipe ↔ readabilityHandler retain cycle.
      pipe.fileHandleForReading.readabilityHandler = nil
      let status = proc.terminationStatus
      let reason: String?
      switch proc.terminationReason {
      case .exit: reason = "exit"
      case .uncaughtSignal: reason = "signal"
      @unknown default: reason = nil
      }
      SplashLog.shared.log("process_exited status=\(status)")
      Task { @MainActor in
        guard let self, self.process === proc else { return }
        if self.state != .stopped { self.state = .stopped }
        self.serverEnded(status: status, reason: reason)
      }
    }

    let pathDirs = Self.pathDirs(env["PATH"] ?? "")
    do {
      try proc.run()
      self.process = proc
      self.startTimestamp = Date()
      self.readyTimestamp = nil
      // Anything recorded about a previous adoption is stale now: this
      // process is ours, and its command line is `launchCommandPreview`.
      adoptedArgs = nil
      adoptedPid = nil
      launchedArgs = args
      SplashLog.shared.log(
        "startup_start model=\(config.model) binary=\(binary) port=\(config.port) PATH=\(pathDirs.count) dirs"
      )
      // A restart keeps its own state: `performRestart` sets `.restarting` and
      // calls `start()`, which used to overwrite it with `.starting` — the
      // restart bar and the tray then said "Starting" for a restart.
      self.state = self.state == .restarting ? .restarting : .starting
      appendConsole(["$ \(binary) \(args.joined(separator: " "))"])
    } catch {
      self.state = .failed("Could not launch splash: \(error.localizedDescription)")
      // Full deduped PATH on failure — this is where PATH matters.
      SplashLog.shared.log(
        "startup_failed error=\(error.localizedDescription) PATH=\(pathDirs.joined(separator: ":"))"
      )
    }
    return nil
  }

  func stop(hard: Bool = false) {
    // A stop asked for in the app: the ended server must not come back by
    // itself. Cleared when the app starts, restarts or adopts.
    let askedBefore = stopRequestedAt
    stopRequestedAt = Date()
    if let proc = process {
      if proc.isRunning {
        if hard {
          kill(proc.processIdentifier, SIGKILL)
        } else {
          proc.terminate()  // SIGTERM: let the engine flush and unmap
        }
      }
      process = nil
      state = .stopped
      appendConsole(["(stopped)"])
    } else if isPortListening(port: config.port) {
      if stopListener() {
        appendConsole(["(stopped)"])
      } else {
        // The port check got no answer: nothing was stopped and the server
        // lives on, so this stop asked for nothing — a later end of it is still
        // recovered, unless an earlier stop is still ending it.
        stopRequestedAt = askedBefore
      }
    }
  }

  /// Two-stage shutdown: SIGTERM, and SIGKILL only if the process is still
  /// alive after `grace`.
  ///
  /// SIGKILL skips `atexit` handlers, the destructor cascade and every disk
  /// flush, so with `--max-cache-disk` enabled it can leave cached KV blocks on
  /// disk half-written. SIGTERM lets splash unmap its Metal allocations and
  /// close its sockets cleanly. The timeout exceeds splash 1.7.4+'s 5 s default
  /// `--shutdown-timeout` while staying bounded if an engine wedges.
  private nonisolated static func terminate(pid: pid_t, grace: TimeInterval = 6.0) async {
    guard pid > 0 else { return }
    kill(pid, SIGTERM)
    var waited = 0.0
    while kill(pid, 0) == 0 && waited < grace {
      try? await Task.sleep(for: .milliseconds(100))
      waited += 0.1
    }
    if kill(pid, 0) == 0 {
      SplashLog.shared.log("terminate_escalated pid=\(pid) after \(grace)s of SIGTERM")
      kill(pid, SIGKILL)
    }
  }

  /// Await `terminate` for every pid in the list.
  ///
  /// Deliberately takes pids instead of discovering them from the port, so
  /// the wait itself is testable without a listener or a splash binary
  /// (issue #59).
  nonisolated static func terminateAndWait(pids: [pid_t]) async {
    for pid in pids { await terminate(pid: pid) }
  }

  /// Kill whatever is listening on the configured port (`start()` always
  /// adopts instead).
  ///
  /// Fire-and-forget on purpose: its callers (the tray stop, the quit flow)
  /// never spawn afterwards, so nothing can race the shutdown it starts.
  /// Restarts use `terminateAndWait(pids:)` before spawning.
  ///
  /// Returns false when the port check gets no answer: nothing was stopped,
  /// the state is untouched and the user is told to try again — never a
  /// "(stopped)" line over a possibly live server.
  @discardableResult
  func stopListener() -> Bool {
    let askedBefore = stopRequestedAt
    let pids: [pid_t]
    do {
      pids = try listenerPids(port: config.port)
    } catch {
      SplashLog.shared.log("stop_listener no_answer port=\(config.port)")
      // Nothing was stopped: the flag goes back to what it was before this call,
      // so a server that lives on is still recovered when it ends.
      stopRequestedAt = askedBefore
      onBlocked?(
        "Server not stopped. macOS did not answer which program uses port \(config.port). Please try again."
      )
      return false
    }
    if !pids.isEmpty {
      stopRequestedAt = Date()
      SplashLog.shared.log("stop_listener pids=\(pids) port=\(config.port)")
      for pid in pids { kill(pid, SIGTERM) }
    } else {
      SplashLog.shared.log("stop_listener pids=none port=\(config.port) (no listener found)")
    }
    state = .stopped
    return true
  }

  /// Quit path: stop everything and WAIT for exit. SIGTERM, then SIGKILL
  /// after `terminate`'s grace. Unlike `stop()`/`stopListener()`, this is
  /// async and returns only once the server is gone.
  ///
  /// Returns false when the port check gets no answer: nothing was stopped
  /// and the state is untouched — the caller must not terminate over a
  /// possibly live server (AppDelegate asks again, or lets the user quit
  /// anyway). A server the app started itself is stopped without that check.
  func stopForQuit() async -> Bool {
    let askedBefore = stopRequestedAt
    stopRequestedAt = Date()
    if let proc = process, proc.isRunning {
      let pid = proc.processIdentifier
      process = nil
      proc.terminate()  // SIGTERM; splash flushes
      await Self.waitForChildExit(pid)  // bounded wait + reap; SIGKILL only past grace
      state = .stopped
      appendConsole(["(stopped)"])
      return true
    }
    let splashPids: [pid_t]
    do {
      splashPids = try listenerPids(port: config.port).filter { Self.isSplashProcess($0) }
    } catch {
      SplashLog.shared.log("stop_for_quit no_answer port=\(config.port)")
      // Nothing was stopped: the flag goes back to what it was before this call.
      stopRequestedAt = askedBefore
      return false
    }
    for pid in splashPids { await Self.terminate(pid: pid) }  // SIGTERM + SIGKILL fallback
    state = .stopped
    appendConsole(["(stopped)"])
    return true
  }

  /// Startup reconciliation: adopt an existing listener or spawn when
  /// `autoStart` is enabled.
  func runStartupSequence(autoStart: Bool) async {
    if autoStart { _ = start() }
  }

  /// Wait for an app-launched child to exit and reap it. `kill(pid,0)` on a
  /// zombie child always succeeds, so use `waitpid(WNOHANG)`. Bounded;
  /// SIGTERM first, SIGKILL only as last resort past `grace`, then reap.
  nonisolated static func waitForChildExit(_ pid: pid_t, grace: TimeInterval = 6.0) async {
    var waited = 0.0
    var status: Int32 = 0
    while waited < grace {
      if waitpid(pid, &status, WNOHANG) == pid { return }
      if kill(pid, 0) != 0 {
        _ = waitpid(pid, &status, WNOHANG)
        return
      }
      try? await Task.sleep(for: .milliseconds(100))
      waited += 0.1
    }
    // Reap what exited. If truly still running past the grace, don't orphan
    // it while the app quits: SIGKILL last resort, then blocking reap.
    _ = waitpid(pid, &status, WNOHANG)
    if kill(pid, 0) == 0 {
      SplashLog.shared.log(
        "terminate_escalated pid=\(pid) after \(grace)s of SIGTERM (app-launched)")
      kill(pid, SIGKILL)
      var waitedKill = 0.0
      while kill(pid, 0) == 0, waitedKill < 1.0 {
        try? await Task.sleep(for: .milliseconds(50))
        waitedKill += 0.05
      }
      _ = waitpid(pid, &status, 0)
    }
  }

  /// Whether `pid`'s command line is splash (not some other listener on the
  /// port). `listenerPids` stays unfiltered so `start()` still sees an
  /// occupied port; filtering happens only at kill sites.
  nonisolated static func isSplashProcess(_ pid: pid_t) -> Bool {
    guard let cmd = runTool("/bin/ps", ["-p", String(pid), "-o", "args="]) else { return false }
    return commandIsSplash(cmd)
  }

  /// Pure command-line match, separated for testing.
  nonisolated static func commandIsSplash(_ command: String) -> Bool {
    let tokens = command.lowercased().split { $0 == " " || $0 == "\t" }.map(String.init)
    // executable named splash (launcher, native engine, or a Homebrew path to it)
    if tokens.contains(where: { ($0 as NSString).lastPathComponent == "splash" }) { return true }
    // python server: `python3 -m server.server …` (module token, not any "splash" in a path)
    if tokens.contains("server.server") { return true }
    return false
  }

  /// Restarts the server, launching `config.model`.
  ///
  /// `serving` is the model `/status` reports, when known. A restart always
  /// launches the **configured** model, so restarting a server that is
  /// serving something else would substitute a different model without being
  /// asked — the swap that destroyed a Bonsai session on this machine.
  /// Unless `force` (the user confirmed it), that is refused and logged. The
  /// guard runs inside the queued restart unit, against the config as it is
  /// when the unit runs (see `enqueueRestart`).
  func hardRestart(serving: String? = nil, force: Bool = false) async {
    await enqueueRestart(serving: serving, wipeCache: false, force: force)
  }

  /// The recovery's restart: the same queue, but the count survives it —
  /// only a start or restart the user asked for resets `RecoveryLimit`.
  fileprivate func hardRestart(
    serving: String?, force: Bool, resetRecoveryLimit: Bool
  ) async {
    await enqueueRestart(
      serving: serving, wipeCache: false, force: force, resetRecoveryLimit: resetRecoveryLimit)
  }

  /// The two probes a restart depends on, run before anything changes. Nil
  /// when both answer; otherwise the no-answer message of the one that did
  /// not. State is untouched by design: only `performRestart` sets
  /// `.restarting`, and this gates it.
  private func restartPreflight() -> String? {
    do {
      try probeServeFlags(binary: splashBinaryForTesting ?? resolveBinary())
    } catch {
      return Self.noAnswerHelp
    }
    do {
      _ = try listenerPids(port: config.port)
    } catch {
      return Self.noAnswerPort(config.port)
    }
    return nil
  }

  /// Queues one restart behind every restart already in flight, and lets later
  /// callers queue behind this one. The tail is assigned before the first
  /// suspension, so no second call can slip between two queued restarts.
  /// `wipeCache` rides in the same queued unit: a wipe running beside a restart
  /// would delete the tier under the server that restart just spawned. The
  /// model-mismatch guard and `cacheDir` are read inside the unit, after the
  /// queue drains: a restart that waited behind another must judge against the
  /// config the user has when it runs, not the one at enqueue time.
  ///
  /// `resetRecoveryLimit` false marks a restart the automatic recovery
  /// performs: its `start()` keeps the count instead of resetting it.
  private func enqueueRestart(
    serving: String?, wipeCache: Bool, force: Bool, resetRecoveryLimit: Bool = true
  ) async {
    let previous = restartChain
    let work = Task { @MainActor in
      await previous?.value
      let configured = config.model
      if let serving, !configured.isEmpty, serving != configured, !force {
        SplashLog.shared.log(
          "restart_refused model_mismatch serving=\(serving) configured=\(configured) wipeCache=\(wipeCache)"
        )
        return
      }
      if let serving, !configured.isEmpty, serving != configured {
        SplashLog.shared.log(
          "hard_restart_model_change serving=\(serving) configured=\(configured)")
      }
      // Both probes once, before the wipe and before anything is stopped: a
      // no-answer here must leave the old server, the cache and the state
      // exactly as they are — the restart simply does not happen, and the
      // user is told. One attempt never calls `onBlocked` twice: every gate
      // below returns right after it.
      if let message = restartPreflight() {
        SplashLog.shared.log("restart_blocked reason=no_answer port=\(config.port)")
        onBlocked?(message)
        return
      }
      if wipeCache {
        let cacheDir = config.cacheDir
        await Task.detached { Self.wipeDiskCache(cacheDir: cacheDir) }.value
      }
      await self.performRestart(serving: serving, resetRecoveryLimit: resetRecoveryLimit)
    }
    restartChain = work
    await work.value
    if restartChain == work { restartChain = nil }
  }

  private func performRestart(serving: String?, resetRecoveryLimit: Bool = true) async {
    state = .restarting
    startTimestamp = Date()
    readyTimestamp = nil
    SplashLog.shared.log("hard_restart_begin")
    // Empty until a server was stopped: the cache may be wiped already.
    var note = ""
    if let proc = process, proc.isRunning {
      SplashLog.shared.log("hard_reset mode=launched pid=\(proc.processIdentifier)")
      let pid = proc.processIdentifier
      process = nil
      await Self.terminate(pid: pid)
      note = Self.oldServerStopped
    } else {
      let pids: [pid_t]
      do {
        pids = try listenerPids(port: config.port)
      } catch {
        // No answer: end the restart here, without start() — never stop
        // nothing and spawn a second server over a possibly live one.
        blocked(Self.noAnswerPort(config.port, note: note))
        return
      }
      if !pids.isEmpty {
        SplashLog.shared.log("hard_reset mode=listener pids=\(pids) port=\(config.port)")
        await Self.terminateAndWait(pids: pids)
        note = Self.oldServerStopped
      } else {
        SplashLog.shared.log(
          "hard_reset mode=listener pids=none port=\(config.port) (no listener; plain restart)")
      }
    }
    // kill(2) is async: give the kernel a moment to release the LISTEN
    // socket so the immediate start() port check doesn't re-trip.
    // `Task.sleep`, not `RunLoop.current.run(until:)` — pumping the run loop
    // from a main-actor method re-enters event delivery, so menu clicks and
    // timers kept firing while the app sat in this half-finished state.
    var waited = 0.0
    while waited < 3.0 {
      let pids: [pid_t]
      do {
        pids = try listenerPids(port: config.port)
      } catch {
        blocked(Self.noAnswerPort(config.port, note: note))
        return
      }
      guard !pids.isEmpty else { break }
      try? await Task.sleep(for: .milliseconds(100))
      waited += 0.1
    }
    let remaining: [pid_t]
    do {
      remaining = try listenerPids(port: config.port)
    } catch {
      blocked(Self.noAnswerPort(config.port, note: note))
      return
    }
    if !remaining.isEmpty {
      SplashLog.shared.log(
        "hard_reset port=\(config.port) still occupied after wait pids=\(remaining)")
    }
    SplashLog.shared.log("hard_restart_wait_complete")
    // The awaits above let `reconcile` run, and it flips `.restarting` to
    // `.stopped` as soon as the server stops answering. Re-assert the state we
    // are actually in so the menu and dot do not read "stopped" during a
    // restart that is in fact still running.
    if case .failed = state {} else { state = .restarting }
    _ = start(note: note, resetRecoveryLimit: resetRecoveryLimit)
  }

  /// Wipe the SSD tier's on-disk tree. `nonisolated` on purpose: unlinking a
  /// 16 GiB tree takes seconds and must not run on the main actor. The
  /// weights and models caches are sibling trees and are never touched.
  /// `cacheDir` is the configured `--cache-dir`; when it is unset the server's
  /// own default is used, so the reset never wipes a tree the server is not
  /// writing.
  nonisolated static func wipeDiskCache(cacheDir: String? = nil) {
    let fm = FileManager.default
    let dir: URL
    if let raw = cacheDir?.trimmingCharacters(in: .whitespaces), !raw.isEmpty {
      dir = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
    } else {
      dir = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Splash/prefix-cache")
    }
    do {
      try fm.removeItem(at: dir)
      SplashLog.shared.log("disk_cache_reset removed dir=\(dir.path)")
    } catch {
      SplashLog.shared.log("disk_cache_reset dir=\(dir.path) error=\(error.localizedDescription)")
    }
  }

  /// Reset the SSD cache: wipe the on-disk tier, then restart the server.
  ///
  /// The restart is load-bearing, not ceremony: macOS keeps unlinked files
  /// alive until the process that held them exits, so deleting alone would
  /// free nothing, and the fresh start opens an empty tier. The
  /// model-mismatch guard from `hardRestart` runs inside the queued unit,
  /// before the wipe, because the wipe is one-way: a refusal *after* deleting
  /// would leave a running server whose tier files have vanished.
  func resetDiskCache(serving: String?) async {
    await enqueueRestart(serving: serving, wipeCache: true, force: false)
  }

  /// Reconcile against a fresh /health result.
  func reconcile(healthy: Bool) {
    if let proc = process, proc.isRunning {
      // An answer proves it ran, even when no "Ready ·" line came.
      if healthy { serverEverRunning = true }
      if healthy && state != .running {
        state = .running
      } else if !healthy && state == .running {
        state = .starting
      }
    } else {
      if healthy {
        if state != .running { state = .running }
        serverEverRunning = true
        // Adoption can be detected by reconciliation rather than by a
        // failed `start()`, so record the command line here too. A no-answer
        // skips the record: today's nil recorded nothing either.
        if let pids = try? listenerPids(port: config.port) {
          recordAdoption(pids: pids)
        }
      } else if state != .stopped {
        // Only fall back to stopped if we never launched it ourselves.
        if case .running = state { state = .stopped }
        if case .starting = state { state = .stopped }
        // Mid-restart the old process is already gone (process == nil) while
        // the port frees up: only a restart whose new process died is stopped.
        if case .restarting = state, process != nil { state = .stopped }
      }
      // No own process and no health answer: the managed server ended. One
      // ended server is acted on once — `serverEnded` decides, so the order
      // of the two callers (handler first or poll first) does not matter.
      // A server that never ran is not an ended server: no log, no recovery.
      // A living pid is a slow or busy server, not a dead one: wait for the
      // next poll — no log, nothing marked as handled. A restart in flight
      // owns the state: a poll must not schedule a check that would act on
      // the newer server.
      if process == nil, !healthy, serverEverRunning || startedByRecovery,
        restartChain == nil, state != .restarting,
        Self.isPidGone(adoptedPid)
      {
        serverEnded(status: nil, reason: nil)
      }
    }
  }

  // MARK: - Automatic recovery

  /// The facts the recovery decision is made of. Pure inputs, so every
  /// condition is testable on its own — each one alone turns recovery off.
  struct RecoveryDecisionInput: Equatable {
    var autoRecover: Bool
    var serverWasRunning: Bool
    /// True when the ending server is the one the recovery started: its end
    /// before it is ready is the next attempt, not "never ran".
    var startedByRecovery: Bool
    var stopRequested: Bool
    var restartInFlight: Bool
    /// True when the remembered pid is really gone (ESRCH), or when there
    /// is no pid to check.
    var pidGone: Bool
    var attemptsAllowed: Bool
  }

  enum RecoveryDecision: Equatable {
    case recover
    case skip(String)
    case limitReached
  }

  /// The whole decision in one place: the first condition that fails names
  /// the reason recovery did not happen.
  nonisolated static func recoveryDecision(_ input: RecoveryDecisionInput) -> RecoveryDecision {
    guard input.autoRecover else { return .skip("setting_off") }
    // A server that never became ready is a broken setting; the one the
    // recovery started is the exception, or its own early end ends the story.
    guard input.serverWasRunning || input.startedByRecovery else { return .skip("never_ran") }
    guard !input.stopRequested else { return .skip("stop_requested") }
    guard !input.restartInFlight else { return .skip("restart_in_flight") }
    guard input.pidGone else { return .skip("pid_alive") }
    guard input.attemptsAllowed else { return .limitReached }
    return .recover
  }

  /// Whether `pid` is really gone: `kill(pid, 0)` failing with ESRCH. A
  /// living server is never a reason to start a second one — a missed
  /// health answer from it must not spawn over it.
  nonisolated static func isPidGone(_ pid: pid_t?) -> Bool {
    guard let pid, pid > 0 else { return true }
    return kill(pid, 0) == -1 && errno == ESRCH
  }

  /// The managed server ended. Called from the termination handler (with
  /// the exit status) and from `reconcile(healthy: false)` without an own
  /// process (status nil); acts once per ended server, whichever comes
  /// first. Internal so tests can play both callers.
  func serverEnded(status: Int32?, reason: String?) {
    guard !serverEndedHandled else { return }
    serverEndedHandled = true
    let pid = process?.processIdentifier ?? adoptedPid
    SplashLog.shared.log(
      "server_ended pid=\(pid.map(String.init) ?? "unknown") "
        + "status=\(status.map(String.init) ?? "unknown") "
        + "reason=\(reason ?? "unknown") requested=\(stopRequested)")
    onServerEnded?(stopRequested)
    // The model the server served when it ended: the recovery must not put
    // a different one in its place. Taken now, before the restart queue can
    // change `launchedArgs`.
    let serving = ServerArguments.parseModel(launchedArgs ?? adoptedArgs)
    scheduleRecovery(pid: pid, serving: serving)
  }

  /// Waits a second, re-checks every condition (a stop clicked, a restart
  /// started or a setting changed in the meantime cancels it), then goes
  /// through the existing restart queue: the state shows "Restarting", an
  /// existing listener is never doubled, and the model guard refuses a
  /// substitution (the state then stays `.stopped`).
  private func scheduleRecovery(pid: pid_t?, serving: String?) {
    let delay = recoveryDelayForTesting ?? 1.0
    let generation = recoveryGeneration
    Task { @MainActor in
      if delay > 0 {
        try? await Task.sleep(for: .seconds(delay))
      }
      // A newer server story began during the wait (a start or a new
      // adoption): this check is about a server gone from the story.
      guard generation == recoveryGeneration else { return }
      let decision = Self.recoveryDecision(
        RecoveryDecisionInput(
          autoRecover: config.autoRecover,
          serverWasRunning: serverEverRunning,
          startedByRecovery: startedByRecovery,
          stopRequested: stopRequested,
          restartInFlight: restartChain != nil || state == .restarting,
          pidGone: Self.isPidGone(pid ?? adoptedPid),
          attemptsAllowed:
            recoveryLimit.attemptsInWindow(now: Date()) < RecoveryLimit.maxAttempts))
      switch decision {
      case .skip(let why):
        // The caller already left the server stopped; a skip must never
        // write the state over .starting, .restarting or .failed.
        SplashLog.shared.log("recovery_skipped reason=\(why)")
      case .limitReached:
        let message =
          "Splash ended 3 times in 10 minutes and was not started again. Check the Logs tab, then press Start."
        SplashLog.shared.log("recovery_limit_reached")
        state = .failed(message)
        onBlocked?(message)
      case .recover:
        guard recoveryLimit.allow(now: Date()) else { return }
        SplashLog.shared.log(
          "recovery_start attempt=\(recoveryLimit.attemptCount) of \(RecoveryLimit.maxAttempts)")
        // A recovery restart must not reset the count — only a start or
        // restart the user asked for does (`start()`).
        if let restart = recoveryRestartForTesting {
          restart(serving)
          return
        }
        await hardRestart(serving: serving, force: false, resetRecoveryLimit: false)
      }
    }
  }

  // MARK: - Console

  private func appendConsole(_ new: [String]) {
    console.append(contentsOf: new)
    if console.count > 200 { console.removeFirst(console.count - 200) }
    // Every line the server prints is persisted to splash-server.log, not
    // just the loading window. The gate that used to sit here (and only
    // wrote while `.starting`) meant per-request output was never recorded:
    // 0 `Done ·` lines in the log against 58 startup lines on this machine.
    // The 200-line array above is a UI convenience; the file is the record.
    for line in new {
      SplashLog.shared.log(line, .server)
    }
    for line in new {
      if line.hasPrefix("Ready ·") {
        self.readyTimestamp = Date()
        self.serverEverRunning = true
        let duration = startupDuration
        if let d = duration {
          SplashLog.shared.log("startup_ready duration=\(d)s model=\(config.model)")
        } else {
          SplashLog.shared.log("startup_ready model=\(config.model)")
        }
        state = .running
      } else if line.hasPrefix("Error ·") {
        state = .failed(line)
      }
    }
  }

  /// Whether this splash instance (managed or adopted) is actively running on `port`.
  func isActivelyServing(on port: Int) -> Bool {
    guard port == config.port else { return false }
    switch state {
    case .running: return true
    default: return false
    }
  }

  // MARK: - Port helpers

  func isPortListening(port: Int) -> Bool {
    do {
      let pids = try listenerPids(port: port)
      return !pids.isEmpty
    } catch {
      // No answer: assume in use — nobody takes the port as free.
      return true
    }
  }

  /// Cached "something is listening on the configured port", refreshed once
  /// per poll tick — never from a view getter. `runTool` blocks
  /// until `lsof` ends, which would stall rendering; its earlier
  /// `waitUntilExit()` even re-entered it and crashed the app (BUG-17).
  /// Views read this; the verdict lags the editable port field by at most
  /// one tick, which is irrelevant for a warning badge.
  @Published private(set) var portListening = false

  /// Re-probe the listener set off the main thread and publish the result.
  /// A no-answer keeps the last published value: the badge must not flip to
  /// "port free" on a probe that never came back.
  func refreshPortListening(port: Int) async {
    let lsof = lsofPathForTesting ?? "/usr/sbin/lsof"
    let limit = probeLimit
    let inUse = await Task.detached(priority: .utility) { () -> Bool? in
      do {
        let pids = try Self.listenerPids(port: port, lsof: lsof, timeout: limit)
        return !pids.isEmpty
      } catch {
        return nil
      }
    }.value
    guard let inUse else { return }
    portListening = inUse
  }

  /// The configured port's listeners, through the test seam if set. Empty
  /// means nobody listens or lsof could not launch, as before.
  private func listenerPids(port: Int) throws -> [pid_t] {
    try Self.listenerPids(
      port: port, lsof: lsofPathForTesting ?? "/usr/sbin/lsof", timeout: probeLimit)
  }

  private nonisolated static func listenerPids(
    port: Int, lsof: String, timeout: TimeInterval
  ) throws -> [pid_t] {
    // Note: the port needs a colon (`-i :8000`). A bare number makes lsof
    // fail with "unknown protocol name" and print nothing.
    let result = try ToolRunner.run(
      lsof, ["-nP", "-i", ":\(port)", "-t", "-sTCP:LISTEN"], timeout: timeout)
    guard let output = result?.output, !output.isEmpty else {
      return []
    }
    return output.split(separator: "\n").compactMap {
      pid_t($0.trimmingCharacters(in: .whitespaces))
    }
  }

  /// Run a /usr tool, capture trimmed stdout (stderr discarded). Nil on failure.
  private nonisolated static func runTool(_ path: String, _ args: [String]) -> String? {
    guard let text = try? ToolRunner.run(path, args)?.output, !text.isEmpty else { return nil }
    return text
  }
}
