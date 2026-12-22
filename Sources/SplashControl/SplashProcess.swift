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

  /// The command line of the adopted server, from
  /// `sysctl KERN_PROCARGS2` (exact argv; `ps` only as fallback). Recorded on
  /// adoption because "what is actually running" is otherwise invisible: the
  /// tray only ever sees its own config, which may name a different model
  /// entirely — and because that argv is what the config is synced from.
  @Published private(set) var adoptedArgs: [String]?
  /// The `--model` value parsed out of `adoptedArgs`, when there is one.
  var adoptedModel: String? { Self.parseModel(adoptedArgs) }
  /// The argv of a server **we** launched. `nil` until `start()` runs.
  @Published private(set) var launchedArgs: [String]?

  /// Floor flags: they change what the server must keep resident. Budget,
  /// context, lanes and disk cache are calculator inputs and are not compared.
  nonisolated static let memoryFlagNames: Set<String> = [
    "--model", "--expert-memory", "--ple-memory", "--sparse-kv-memory",
    "--kv-format", "--state-format", "--weights", "--language-only",
    "--loop-adapter",
  ]

  /// Memory-relevant flags as name → value, from any command line: our own
  /// `serve …` argv or an adopted `python3 -m server.server …` argv. Unrelated
  /// flags are ignored. Later duplicates win.
  nonisolated static func memoryFlags(_ args: [String]) -> [String: String] {
    var flags: [String: String] = [:]
    for pair in flagPairs(args) where memoryFlagNames.contains(pair.name) {
      flags[pair.name] = pair.value ?? ""
    }
    return flags
  }

  /// Every `--flag value`, `--flag=value` and bare `--flag` in a command line,
  /// in argv order. Non-flag position arguments are skipped. Later duplicates
  /// are kept in order; callers decide which one wins.
  nonisolated static func flagPairs(_ args: [String]) -> [(name: String, value: String?)] {
    var pairs: [(name: String, value: String?)] = []
    var i = 0
    while i < args.count {
      let arg = args[i]
      guard arg.hasPrefix("--") else {
        i += 1
        continue
      }
      if let eq = arg.firstIndex(of: "=") {
        pairs.append((String(arg[..<eq]), String(arg[arg.index(after: eq)...])))
        i += 1
        continue
      }
      if i + 1 < args.count, !args[i + 1].hasPrefix("--") {
        pairs.append((arg, args[i + 1]))
        i += 2
      } else {
        pairs.append((arg, nil))
        i += 1
      }
    }
    return pairs
  }

  /// Flags that belong to a config field, plus the runtime ones that must not be
  /// replayed from `extraArgs`: the port and host are the app's, `--binary` and
  /// `--serve-record` are the launcher's. Everything else the server received is
  /// kept, so a restart reproduces the same server.
  nonisolated static let serverConfigFlagNames: Set<String> = [
    "--model", "--model-dir", "--max-memory", "--max-context", "--kv-format",
    "--state-format", "--cached-states", "--weights", "--loop-adapter", "--lora",
    "--max-concurrent-requests", "--max-cache-disk", "--allowed-host",
    "--max-request-size", "--max-image-pixels", "--no-webui", "--language-only",
    "--persistent-cache", "--cache-dir", "--idle-release", "--disable-ane",
    "--allow-idle-sleep", "--served-model-name", "--announce-served-name",
    "--default-reasoning-effort", "--strict-thinking", "--expert-memory",
    "--ple-memory", "--sparse-kv-memory", "--verify-rows", "--activations",
    "--ple-file-cache", "--gpu-share", "--port", "--host", "--binary", "--serve-record",
  ]

  /// "1800.0" is how the server echoes an integer; the config should keep "1800".
  /// The server counts seconds; the config's vocabulary is `90s`, `30m`, `2h`
  /// (the Settings field's own examples), and a bare number is the trap the
  /// field warns about. Exact unit multiples are spelled in their unit;
  /// anything else passes through, `off` included.
  nonisolated static func normalizedIdleRelease(_ raw: String) -> String {
    let value = raw.trimmingCharacters(in: .whitespaces)
    guard let seconds = idleReleaseSeconds(value), seconds >= 1,
      seconds.rounded() == seconds
    else { return raw }
    if seconds >= 3600, seconds.truncatingRemainder(dividingBy: 3600) == 0 {
      return "\(Int(seconds / 3600))h"
    }
    if seconds >= 60, seconds.truncatingRemainder(dividingBy: 60) == 0 {
      return "\(Int(seconds / 60))m"
    }
    return "\(Int(seconds))s"
  }

  /// The server counts tokens; the config's vocabulary is `32K`…`1M`, and the
  /// tray's Context menu renders whatever the config holds. A plain token
  /// count becomes its K form when 1024 divides it and the result stays
  /// inside that vocabulary (`1M` is 1,000,000 tokens, not 1024K), so a raw
  /// count never becomes a stray menu row.
  nonisolated static func normalizedMaxContext(_ raw: String) -> String {
    let value = raw.trimmingCharacters(in: .whitespaces)
    guard let tokens = Int(value), tokens > 0, tokens % 1024 == 0, tokens < 1_048_576 else {
      return raw
    }
    return "\(tokens / 1024)K"
  }

  /// The config that describes the server this command line runs. Every field
  /// the app can emit is taken from the flag; a flag the server never received
  /// resets that field (the server is the truth, not the old config), and every
  /// other flag is preserved in `extraArgs`. App preferences (port, autoStart,
  /// stopOnQuit, dashboard, tray, bench) are copied from `base` untouched.
  nonisolated static func configDescribingServer(
    _ args: [String], base: SplashConfig
  ) -> SplashConfig {
    let pairs = flagPairs(args)
    var values: [String: String] = [:]
    for pair in pairs { if let v = pair.value, !v.isEmpty { values[pair.name] = v } }
    var flags: Set<String> = []
    for pair in pairs { flags.insert(pair.name) }
    func value(_ name: String) -> String? { values[name] }
    func on(_ name: String) -> Bool { flags.contains(name) }

    var cfg = base
    if let m = value("--model") { cfg.model = m }
    cfg.modelDir = value("--model-dir")
    cfg.maxMemory = value("--max-memory").map(SplashConfig.normalizedMaxMemory)
    cfg.maxContext = value("--max-context").map(normalizedMaxContext)
    cfg.kvFormat = value("--kv-format")
    cfg.stateFormat = value("--state-format")
    cfg.cachedStates = value("--cached-states")
    cfg.weights = value("--weights")
    cfg.loopAdapter = value("--loop-adapter")
    cfg.loraAdapter = value("--lora")
    cfg.loopAdapterEnabled = cfg.loopAdapter != nil
    cfg.maxConcurrentRequests = value("--max-concurrent-requests").flatMap(Int.init)
    cfg.maxCacheDisk = value("--max-cache-disk")
    cfg.maxRequestSize = value("--max-request-size")
    cfg.maxImagePixels = value("--max-image-pixels")
    cfg.noWebUI = on("--no-webui")
    cfg.languageOnly = on("--language-only")
    cfg.persistentCache = on("--persistent-cache")
    cfg.cacheDir = value("--cache-dir")
    cfg.idleRelease = value("--idle-release").map(normalizedIdleRelease)
    cfg.disableAne = on("--disable-ane")
    cfg.allowIdleSleep = on("--allow-idle-sleep")
    cfg.servedModelName = value("--served-model-name")
    cfg.announceServedName = on("--announce-served-name")
    cfg.reasoningEffort = value("--default-reasoning-effort")
    if let mode = value("--strict-thinking"), SplashConfig.strictThinkingValues.contains(mode) {
      cfg.strictThinking = mode
    } else {
      cfg.strictThinking = on("--strict-thinking") ? "on" : "off"
    }
    cfg.expertMemory = value("--expert-memory")
    cfg.pleMemory = value("--ple-memory")
    cfg.sparseKvMemory = value("--sparse-kv-memory")
    cfg.verifyRows = value("--verify-rows")
    cfg.activations = value("--activations")
    cfg.pleFileCache = on("--ple-file-cache")
    cfg.gpuShare =
      value("--gpu-share").flatMap(Int.init).map(SplashConfig.clampedGpuShare) ?? 100
    let hosts = pairs.filter { $0.name == "--allowed-host" }.compactMap(\.value)
    cfg.allowedHost = hosts.isEmpty ? nil : hosts.joined(separator: " ")
    // --host is app-owned, so it never lands in extraArgs; read the bind back or
    // a restart would silently move an exposed server onto loopback.
    let lan = Self.lanIPv4Address()
    if let host = value("--host") {
      if host == "0.0.0.0" {
        cfg.bindScope = "all"
        cfg.bindHost = nil
      } else if host == lan {
        cfg.bindScope = "lan"
        cfg.bindHost = nil
      } else {
        cfg.bindScope = "custom"
        cfg.bindHost = host
      }
    } else {
      cfg.bindScope = "loopback"
      cfg.bindHost = nil
    }
    let extra =
      pairs
      .filter { !serverConfigFlagNames.contains($0.name) }
      .map { pair in pair.value.map { "\(pair.name) \($0)" } ?? pair.name }
    cfg.extraArgs = extra.isEmpty ? nil : extra.joined(separator: " ")
    return cfg
  }

  /// Flags on the listener's command line that map to no config field: they end
  /// up in `extraArgs`, so they are worth naming in the log — a splash upgrade
  /// can rename or drop one.
  nonisolated static func unmappedFlagNames(_ args: [String]) -> [String] {
    flagPairs(args).map(\.name).filter { !serverConfigFlagNames.contains($0) }
  }

  /// `extraArgs` is the escape hatch and bypasses the capability gate, so a flag
  /// the binary no longer advertises would crash-loop under strict `parse_args`
  /// after an upgrade. When the probe succeeded, drop such a flag and its value;
  /// keep positionals, and keep everything when the probe failed.
  nonisolated static func verifiedExtraArgs(
    _ tokens: [String], supports: Set<String>
  ) -> [String] {
    guard !supports.isEmpty else { return tokens }
    var kept: [String] = []
    var dropped: [String] = []
    var i = 0
    while i < tokens.count {
      let token = tokens[i]
      guard token.hasPrefix("--") else {
        kept.append(token)
        i += 1
        continue
      }
      let name = token.firstIndex(of: "=").map { String(token[..<$0]) } ?? token
      guard supports.contains(name) else {
        dropped.append(name)
        // `--flag value`: the value is the next token and goes with it.
        if !token.contains("="), i + 1 < tokens.count, !tokens[i + 1].hasPrefix("--") {
          i += 2
        } else {
          i += 1
        }
        continue
      }
      kept.append(token)
      i += 1
    }
    if !dropped.isEmpty {
      SplashLog.shared.log(
        "extra_args_dropped unverified=\(dropped.joined(separator: ",")) reason=not in --help")
    }
    return kept
  }

  /// Does the process actually running use the same memory flags as the saved
  /// config? `nil` when neither the launched nor the adopted command line is
  /// known (nothing has started yet).
  var runningMatchesSaved: Bool? {
    guard let running = launchedArgs ?? adoptedArgs else { return nil }
    return Self.memoryFlags(running) == Self.memoryFlags(launchArgs)
  }

  /// The value of one `--flag` in a command line: `--flag value` or
  /// `--flag=value`, later duplicates winning (argparse takes the last).
  nonisolated static func flagValue(_ name: String, in args: [String]) -> String? {
    var found: String?
    for pair in flagPairs(args) where pair.name == name {
      if let value = pair.value { found = value }
    }
    return found
  }

  /// Pure so the parse is assertable: `--model X` may appear as two argv
  /// entries or as `--model=X`, and a model id may contain dashes, so the
  /// split cannot be a substring match.
  nonisolated static func parseModel(_ args: [String]?) -> String? {
    guard let args else { return nil }
    for (i, arg) in args.enumerated() {
      if arg == "--model", i + 1 < args.count { return args[i + 1] }
      if arg.hasPrefix("--model=") { return String(arg.dropFirst("--model=".count)) }
    }
    return nil
  }

  /// Records what an adopted server is actually running. Once per adoption —
  /// argv comes from sysctl, `ps` is only the fallback when that fails.
  private func recordAdoption(pids: [pid_t]) {
    guard adoptedArgs == nil else { return }
    guard let pid = pids.first else { return }
    let args =
      Self.processArgs(pid: pid)
      ?? Self.runTool("/bin/ps", ["-p", String(pid), "-o", "args="])?
      .split(separator: " ").map(String.init)
    adoptedArgs = args
    let shown = args?.map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " ")
    SplashLog.shared.log(
      "adopt_listener_args pid=\(pid) args=\(shown ?? "unknown")"
        + " model=\(adoptedModel ?? "unknown")")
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
  /// 1.8.1 widened `--strict-thinking` to `[auto|on|off]`; the help synopsis
  /// spells that form, so its presence is the capability probe.
  private var serveSupportsStrictThinkingModes = false

  private var process: Process?
  private var config: SplashConfig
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

  /// Runs `<binary> --version` off the main thread; publishes the parsed version.
  func refreshSplashVersion() {
    let binary = resolveBinary()
    let args: [String] = binary == "/usr/bin/env" ? ["splash", "--version"] : ["--version"]
    Task.detached {
      let version = Self.capture(binary: binary, args: args).flatMap(Self.parseVersion)
      await MainActor.run { self.splashVersion = version }
    }
  }

  /// Synchronous subprocess capture with the launcher's PATH resolved, so the
  /// `splash` launcher can find its Python runtime from a launchd-spawned GUI.
  nonisolated static func capture(binary: String, args: [String]) -> String? {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: binary)
    task.arguments = args
    var env = ProcessInfo.processInfo.environment
    let inherited = env["PATH"] ?? ""
    env["PATH"] =
      "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
      + (inherited.isEmpty ? "" : ":\(inherited)")
    task.environment = env
    let pipe = Pipe()
    task.standardOutput = pipe
    task.standardError = FileHandle.nullDevice
    do { try task.run() } catch { return nil }
    task.waitUntilExit()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    let output = String(data: data, encoding: .utf8)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return (output?.isEmpty ?? true) ? nil : output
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
    "--strict-thinking", "--ple-file-cache", "--gpu-share", "--lora",
  ]

  /// Fills `serveFlags` from the binary about to be exec'd. Runs once per spawn
  /// and blocks for the length of one `--help` (~100 ms), which is inside the
  /// cost `start()` already pays: it calls `stop()`, which waits on a process.
  private func probeServeFlags(binary: String) {
    let args: [String] =
      binary == "/usr/bin/env" ? ["splash", "serve", "--help"] : ["serve", "--help"]
    let help = Self.capture(binary: binary, args: args)
    serveFlags = help.map(Self.longFlags) ?? []
    serveSupportsNVFP4 = help?.contains("nvfp4") ?? false
    serveSupportsStrictThinkingModes = help?.contains("auto|on|off") ?? false
  }

  /// Which gated flags this config wants *and* the binary advertises. Logged so
  /// a silently-omitted flag is diagnosable from the tray log rather than only
  /// by reading `ps` output.
  private func gatedFlags(_ binary: String) -> [String] {
    var want: [String] = []
    if config.persistentCache { want.append("--persistent-cache") }
    if Self.sanitizedCacheDir(config.cacheDir) != nil { want.append("--cache-dir") }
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
    if config.loopAdapterEnabled, Self.sanitizedLoopAdapter(config.loopAdapter) != nil {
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
    return Self.bindHost(config.bindScope, custom: config.bindHost, lan: lan) ?? "127.0.0.1"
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

  /// The exact `splash serve` command line for a config. Pure in `cfg`, so it
  /// is `static` and internal: Scripts/check_core.sh asserts it, because a
  /// wrong flag here is invisible until the server refuses to start.
  /// The API key is deliberately absent: it travels in the environment.
  nonisolated static func buildLaunchArgs(
    _ cfg: SplashConfig, supports: Set<String> = [], supportsNVFP4: Bool = false,
    supportsStrictThinkingModes: Bool = false
  ) -> [String] {
    var args = ["serve", "--model", cfg.model, "--port", String(cfg.port)]
    // --host is the app's flag, not a pass-through: an older binary that does
    // not advertise it stays on loopback rather than exiting 2 at startup.
    if let host = Self.bindHost(cfg.bindScope, custom: cfg.bindHost, lan: Self.lanIPv4Address()),
      supports.contains("--host")
    {
      args += ["--host", host]
    }
    // A model in the Hugging Face cache that was never installed is served
    // from the files on disk; without this the same id re-downloads it.
    if let dir = cfg.modelDir, !dir.isEmpty, supports.contains("--model-dir") {
      args += ["--model-dir", dir]
    }
    if let m = cfg.maxMemory, !m.isEmpty { args += ["--max-memory", m] }
    if let c = cfg.maxContext, !c.isEmpty { args += ["--max-context", c] }
    if let f = cfg.kvFormat, !f.isEmpty {
      // NVFP4 is Qwen4-35B-A3B-only and 1.8.0-only. The profile keeps it per
      // model, but a hand-edited file must not hand it to another target.
      if f != "nvfp4" || (SplashConfig.isQwen4Family(cfg.model) && supportsNVFP4) {
        args += ["--kv-format", f]
      }
    }
    if let sf = cfg.stateFormat, !sf.isEmpty, supports.contains("--state-format") {
      args += ["--state-format", sf]
    }
    if let cs = cfg.cachedStates?.trimmingCharacters(in: .whitespaces).lowercased(),
      SplashConfig.cachedStatesValues.contains(cs),
      supports.contains("--cached-states")
    {
      args += ["--cached-states", cs]
    }
    if let w = cfg.weights?.trimmingCharacters(in: .whitespaces).lowercased(),
      SplashConfig.weightsValues.contains(w),
      supports.contains("--weights")
    {
      args += ["--weights", w]
    }
    // Looped Qwen4 (splash 1.7.7+). Same crash-loop gate as the other new
    // flags; a folder without the adapter manifest is refused here rather
    // than handed to strict parse_args.
    if cfg.loopAdapterEnabled, let adapter = Self.sanitizedLoopAdapter(cfg.loopAdapter),
      supports.contains("--loop-adapter")
    {
      args += ["--loop-adapter", adapter]
    }
    // A LoRA adapter is applied at runtime, so a missing folder is the only
    // thing worth guarding: upstream refuses it at startup under strict
    // parse_args, which is a crash-loop rather than a warning.
    if let dir = Self.sanitizedLoRA(cfg.loraAdapter), supports.contains("--lora") {
      args += ["--lora", dir]
    }
    if let mcr = cfg.maxConcurrentRequests,
      SplashConfig.maxConcurrentRequestsRange.contains(mcr),
      supports.contains("--max-concurrent-requests")
    {
      args += ["--max-concurrent-requests", String(mcr)]
    }
    if let d = cfg.maxCacheDisk, !d.isEmpty {
      args += ["--max-cache-disk", d]
    }
    if let h = cfg.allowedHost, !h.isEmpty {
      for host in h.split(whereSeparator: \.isWhitespace) {
        args += ["--allowed-host", String(host)]
      }
    }
    if let r = cfg.maxRequestSize, !r.isEmpty { args += ["--max-request-size", r] }
    if let p = cfg.maxImagePixels, !p.isEmpty { args += ["--max-image-pixels", p] }
    if cfg.noWebUI { args += ["--no-webui"] }
    if cfg.languageOnly { args += ["--language-only"] }
    // Gated flags: a release predating them rejects the flag outright, and
    // strict `parse_args` turns that into a crash-loop, not a warning. So a
    // flag the binary's own --help did not advertise is never passed.
    //
    // `--persistent-cache` only reaches the server when a tier is on. The
    // server defaults `--max-cache-disk` to auto (nil, up to 32G) and only
    // refuses an explicit `0`, so the toggle is withheld when the tier is off
    // rather than killing the spawn — the pairing is enforced here rather
    // than only by disabling the control in Settings.
    let tierOn = SplashConfig.diskTierIsOn(cfg.maxCacheDisk)
    if cfg.persistentCache, tierOn, supports.contains("--persistent-cache") {
      args += ["--persistent-cache"]
      // `--cache-dir` needs `--persistent-cache` (the server exits 2 without
      // it), so the two are emitted as one pair, never alone.
      if let dir = Self.sanitizedCacheDir(cfg.cacheDir), supports.contains("--cache-dir") {
        args += ["--cache-dir", dir]
      }
    }
    if supports.contains("--idle-release"),
      let idle = Self.sanitizedIdleRelease(cfg.idleRelease)
    {
      args += ["--idle-release", idle]
    }
    // Boolean gate, no value to sanitize: on means the flag, off means
    // nothing. `--disable-ane` is 1.3.0+; older binaries reject it outright.
    if cfg.disableAne, supports.contains("--disable-ane") {
      args += ["--disable-ane"]
    }
    // Same boolean gate: a binary predating 1.4.0 rejects it under strict
    // parse_args. Independent of `--idle-release`, which is about weights.
    if cfg.allowIdleSleep, supports.contains("--allow-idle-sleep") {
      args += ["--allow-idle-sleep"]
    }
    // `--announce-served-name` without a name is refused by the same logic:
    // it is only meaningful alongside `--served-model-name`, so the pairing
    // is enforced here rather than only by disabling the control in Settings.
    if let name = cfg.servedModelName?.trimmingCharacters(in: .whitespaces), !name.isEmpty,
      supports.contains("--served-model-name")
    {
      args += ["--served-model-name", name]
      if cfg.announceServedName, supports.contains("--announce-served-name") {
        args += ["--announce-served-name"]
      }
    }
    // Closed value set: a typo is a dead server under strict parse_args,
    // so anything outside it is refused here, like a malformed
    // --idle-release. `off` is upstream's alias for `none`; normalise it so
    // a binary predating 1.7.7 still gets a value it accepts.
    if let raw = cfg.reasoningEffort?.trimmingCharacters(in: .whitespaces), !raw.isEmpty,
      let e = SplashConfig.canonicalReasoningEffort(raw),
      supports.contains("--default-reasoning-effort")
    {
      args += ["--default-reasoning-effort", e]
    }
    // Bare flag == on (splash 1.7.8+); the value form is 1.8.1+.
    if cfg.strictThinking == "on", supports.contains("--strict-thinking") {
      args += ["--strict-thinking"]
    } else if cfg.strictThinking == "auto", supports.contains("--strict-thinking"),
      supportsStrictThinkingModes
    {
      args += ["--strict-thinking", "auto"]
    }
    // 100 is the server default and emits nothing: pacing only exists when it
    // is below 100. Gated like every other 1.8.1 flag; clamped so a hand-edited
    // config cannot reach strict parse_args out of range.
    if cfg.gpuShare < 100, supports.contains("--gpu-share") {
      args += ["--gpu-share", String(SplashConfig.clampedGpuShare(cfg.gpuShare))]
    }
    // Streaming stores and draft verification (splash 1.4.0+). Same gate as
    // the flags above: an older binary rejects them outright under strict
    // parse_args, and a malformed size is an exit 2 rather than a warning.
    if let v = Self.sanitizedStoreSize(cfg.expertMemory, allowOff: true),
      supports.contains("--expert-memory")
    {
      args += ["--expert-memory", v]
    }
    if let v = Self.sanitizedStoreSize(cfg.pleMemory, allowOff: true),
      supports.contains("--ple-memory")
    {
      args += ["--ple-memory", v]
    }
    if let v = Self.sanitizedStoreSize(cfg.sparseKvMemory, allowOff: false),
      supports.contains("--sparse-kv-memory")
    {
      args += ["--sparse-kv-memory", v]
    }
    if let rows = cfg.verifyRows?.trimmingCharacters(in: .whitespaces).lowercased(),
      SplashConfig.verifyRowsValues.contains(rows),
      supports.contains("--verify-rows")
    {
      args += ["--verify-rows", rows]
    }
    if let acts = cfg.activations?.trimmingCharacters(in: .whitespaces).lowercased(),
      SplashConfig.activationsValues.contains(acts),
      supports.contains("--activations")
    {
      args += ["--activations", acts]
    }
    if cfg.pleFileCache, supports.contains("--ple-file-cache") {
      args += ["--ple-file-cache", "on"]
    }
    if let extra = cfg.extraArgs, !extra.isEmpty {
      let tokens = extra.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
      args += Self.verifiedExtraArgs(tokens, supports: supports)
    }
    return args
  }

  /// `--idle-release` accepts `off`, a bare number of **seconds**, or a number
  /// with one `s`/`m`/`h` suffix — and nothing else. Its parser is strict:
  /// `abc`, `15x` and `1h30m` each abort startup with exit 2, so a typo here
  /// is a dead server, not a warning. Returns the value to pass, or nil when
  /// the server would refuse it. `buildLaunchArgs` drops a malformed value
  /// rather than forwarding it; `SettingsValidator.idleRelease` calls the same
  /// function so the UI cannot disagree with what gets launched.
  nonisolated static func sanitizedIdleRelease(_ value: String?) -> String? {
    guard let value else { return nil }
    let raw = value.trimmingCharacters(in: .whitespaces)
    guard !raw.isEmpty else { return nil }
    if raw == "off" { return raw }
    // An embedded space is accepted by the server and means nothing sensible,
    // so it is rejected here rather than forwarded as one argv token.
    guard !raw.contains(where: { $0.isWhitespace }) else { return nil }
    for suffix in ["s", "m", "h"] where raw.hasSuffix(suffix) {
      if let n = Double(raw.dropLast(suffix.count)), n > 0 { return raw }
    }
    if let n = Double(raw), n > 0 { return raw }
    return nil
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

  /// `--cache-dir` takes the persistent cache's root. The server expands `~`
  /// and makes a relative path absolute against its own cwd, so only an
  /// absolute path is passed; anything else drops the flag. The directory need
  /// not exist — the engine creates its root.
  nonisolated static func sanitizedCacheDir(_ value: String?) -> String? {
    guard let value else { return nil }
    let raw = value.trimmingCharacters(in: .whitespaces)
    guard !raw.isEmpty else { return nil }
    let expanded = (raw as NSString).expandingTildeInPath
    return expanded.hasPrefix("/") ? expanded : nil
  }

  /// `--loop-adapter` takes a folder holding `loop_adapter_mlx.json`; the
  /// engine reads its `.safetensors` beside it. Refuse anything else here:
  /// upstream's parser exits 2 on a bad folder, which is a crash-loop.
  nonisolated static func sanitizedLoopAdapter(_ value: String?) -> String? {
    guard let value else { return nil }
    let raw = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !raw.isEmpty else { return nil }
    let expanded = (raw as NSString).expandingTildeInPath
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDirectory),
      isDirectory.boolValue,
      FileManager.default.fileExists(
        atPath: (expanded as NSString).appendingPathComponent("loop_adapter_mlx.json"))
    else { return nil }
    return expanded
  }

  /// `--lora` takes an existing adapter directory. Returns the expanded path
  /// to pass, or nil when the folder is gone — the flag is then omitted rather
  /// than reaching the server, where it would be an exit-2 startup failure.
  nonisolated static func sanitizedLoRA(_ value: String?) -> String? {
    guard let value else { return nil }
    let raw = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !raw.isEmpty else { return nil }
    let expanded = (raw as NSString).expandingTildeInPath
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDirectory),
      isDirectory.boolValue
    else { return nil }
    return expanded
  }

  /// The `--host` value a scope resolves to at launch, or nil for loopback.
  /// `lan` with no address must fall back to loopback: binding an address this
  /// Mac no longer has is an exit-2 startup failure the tray would restart into
  /// forever. Pure in its arguments so the fallback is testable.
  nonisolated static func bindHost(_ scope: String, custom: String?, lan: String?) -> String? {
    switch scope {
    case "all":
      return "0.0.0.0"
    case "lan":
      return lan
    case "custom":
      guard let value = custom?.trimmingCharacters(in: .whitespacesAndNewlines),
        !value.isEmpty
      else { return nil }
      return value
    default:
      return nil
    }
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

  /// The grammar `--expert-memory`, `--ple-memory` and `--sparse-kv-memory`
  /// take: auto, off (where the flag allows it), or a byte count with an
  /// optional K/M/G unit, with or without the B, and a fraction before the
  /// unit. Returns the value to pass, or nil when the server would refuse it
  /// — which under strict parse_args is a crash-loop, not a warning.
  nonisolated static func sanitizedStoreSize(_ value: String?, allowOff: Bool) -> String? {
    guard let value else { return nil }
    let raw = value.trimmingCharacters(in: .whitespaces)
    guard !raw.isEmpty, !raw.contains(where: { $0.isWhitespace }) else { return nil }
    let lower = raw.lowercased()
    if lower == "auto" { return nil }
    if lower == "off" { return allowOff ? "off" : nil }
    var number = lower
    let units: [(String, Int)] = [
      ("gib", 1 << 30), ("gb", 1 << 30), ("mib", 1 << 20), ("mb", 1 << 20),
      ("kib", 1 << 10), ("kb", 1 << 10), ("g", 1 << 30), ("m", 1 << 20), ("k", 1 << 10),
    ]
    for (unit, _) in units where lower.hasSuffix(unit) {
      number = String(lower.dropLast(unit.count))
      break
    }
    guard !number.isEmpty, number.first!.isNumber else { return nil }
    var dots = 0
    for ch in number {
      if ch == "." {
        dots += 1
        if dots > 1 { return nil }
      } else if !ch.isNumber {
        return nil
      }
    }
    guard Double(number) ?? 0 > 0 else { return nil }
    return raw
  }

  /// The same grammar as `sanitizedIdleRelease`, resolved to seconds, so a
  /// configured value can be compared against the interval the running server
  /// reports. `off` is nil because it has no interval — the server publishes
  /// null for it, and calling that "infinite" would invent a number.
  nonisolated static func idleReleaseSeconds(_ value: String?) -> Double? {
    guard let raw = sanitizedIdleRelease(value), raw != "off" else { return nil }
    var scale = 1.0
    var digits = Substring(raw)
    if let last = raw.last, last != "0" && !"123456789".contains(last) {
      scale = ["s": 1.0, "m": 60.0, "h": 3600.0][String(last)] ?? 1.0
      digits = raw.dropLast()
    }
    guard let n = Double(digits), n > 0 else { return nil }
    return n * scale
  }

  @discardableResult
  func start() -> String? {
    // Only stop a process we already own; when stopped, adopt a live listener
    // below instead of killing a server that is already running.
    if process != nil {
      stop()
    }
    console = []
    // Resolve the capability set synchronously at the top of every start path,
    // including adopt-only restarts: doing it at launch time raced `autoStart`
    // and silently dropped the gated flags on the first spawn after a boot,
    // and an adopted server never reaches the spawn below at all.
    let binary = resolveBinary()
    probeServeFlags(binary: binary)
    SplashLog.shared.log(
      "serve_flags_probe n=\(serveFlags.count) gated=\(gatedFlags(binary).joined(separator: ","))")
    if let listeners = Self.listenerPids(port: config.port), !listeners.isEmpty {
      SplashLog.shared.log("adopt_listener port=\(config.port) pids=\(listeners)")
      recordAdoption(pids: listeners)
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
      SplashLog.shared.log("process_exited status=\(status)")
      Task { @MainActor in
        guard let self, self.process === proc else { return }
        if self.state != .stopped { self.state = .stopped }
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
      stopListener()
      appendConsole(["(stopped)"])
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
  func stopListener() {
    if let pids = Self.listenerPids(port: config.port), !pids.isEmpty {
      SplashLog.shared.log("stop_listener pids=\(pids) port=\(config.port)")
      for pid in pids { kill(pid, SIGTERM) }
    } else {
      SplashLog.shared.log("stop_listener pids=none port=\(config.port) (no listener found)")
    }
    state = .stopped
  }

  /// Quit path: stop everything and WAIT for exit. SIGTERM, then SIGKILL
  /// after `terminate`'s grace. Unlike `stop()`/`stopListener()`, this is
  /// async and returns only once the server is gone.
  func stopForQuit() async {
    if let proc = process, proc.isRunning {
      let pid = proc.processIdentifier
      process = nil
      proc.terminate()  // SIGTERM; splash flushes
      await Self.waitForChildExit(pid)  // bounded wait + reap; SIGKILL only past grace
    } else {
      let pids = (Self.listenerPids(port: config.port) ?? []).filter { Self.isSplashProcess($0) }
      for pid in pids { await Self.terminate(pid: pid) }  // SIGTERM + SIGKILL fallback
    }
    state = .stopped
    appendConsole(["(stopped)"])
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

  /// Queues one restart behind every restart already in flight, and lets later
  /// callers queue behind this one. The tail is assigned before the first
  /// suspension, so no second call can slip between two queued restarts.
  /// `wipeCache` rides in the same queued unit: a wipe running beside a restart
  /// would delete the tier under the server that restart just spawned. The
  /// model-mismatch guard and `cacheDir` are read inside the unit, after the
  /// queue drains: a restart that waited behind another must judge against the
  /// config the user has when it runs, not the one at enqueue time.
  private func enqueueRestart(serving: String?, wipeCache: Bool, force: Bool) async {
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
      if wipeCache {
        let cacheDir = config.cacheDir
        await Task.detached { Self.wipeDiskCache(cacheDir: cacheDir) }.value
      }
      await self.performRestart(serving: serving)
    }
    restartChain = work
    await work.value
    if restartChain == work { restartChain = nil }
  }

  private func performRestart(serving: String?) async {
    state = .restarting
    startTimestamp = Date()
    readyTimestamp = nil
    SplashLog.shared.log("hard_restart_begin")
    if let proc = process, proc.isRunning {
      SplashLog.shared.log("hard_reset mode=launched pid=\(proc.processIdentifier)")
      let pid = proc.processIdentifier
      process = nil
      await Self.terminate(pid: pid)
    } else if let pids = Self.listenerPids(port: config.port), !pids.isEmpty {
      SplashLog.shared.log("hard_reset mode=listener pids=\(pids) port=\(config.port)")
      await Self.terminateAndWait(pids: pids)
    } else {
      SplashLog.shared.log(
        "hard_reset mode=listener pids=none port=\(config.port) (no listener; plain restart)")
    }
    // kill(2) is async: give the kernel a moment to release the LISTEN
    // socket so the immediate start() port check doesn't re-trip.
    // `Task.sleep`, not `RunLoop.current.run(until:)` — pumping the run loop
    // from a main-actor method re-enters event delivery, so menu clicks and
    // timers kept firing while the app sat in this half-finished state.
    var waited = 0.0
    while let pids = Self.listenerPids(port: config.port), !pids.isEmpty, waited < 3.0 {
      try? await Task.sleep(for: .milliseconds(100))
      waited += 0.1
    }
    if let pids = Self.listenerPids(port: config.port), !pids.isEmpty {
      SplashLog.shared.log("hard_reset port=\(config.port) still occupied after wait pids=\(pids)")
    }
    SplashLog.shared.log("hard_restart_wait_complete")
    // The awaits above let `reconcile` run, and it flips `.restarting` to
    // `.stopped` as soon as the server stops answering. Re-assert the state we
    // are actually in so the menu and dot do not read "stopped" during a
    // restart that is in fact still running.
    if case .failed = state {} else { state = .restarting }
    _ = start()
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
      if healthy && state != .running {
        state = .running
      } else if !healthy && state == .running {
        state = .starting
      }
    } else {
      if healthy {
        if state != .running { state = .running }
        // Adoption can be detected by reconciliation rather than by a
        // failed `start()`, so record the command line here too.
        recordAdoption(pids: Self.listenerPids(port: config.port) ?? [])
      } else if state != .stopped {
        // Only fall back to stopped if we never launched it ourselves.
        if case .running = state { state = .stopped }
        if case .starting = state { state = .stopped }
        // Mid-restart the old process is already gone (process == nil) while
        // the port frees up: only a restart whose new process died is stopped.
        if case .restarting = state, process != nil { state = .stopped }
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
    return !(Self.listenerPids(port: port) ?? []).isEmpty
  }

  /// Cached "something is listening on the configured port", refreshed once
  /// per poll tick — never from a view getter. `runTool` blocks in
  /// `waitUntilExit()`, which pumps the CFRunLoop; forking it during SwiftUI
  /// view evaluation re-entered rendering and segfaulted the app (BUG-17).
  /// Views read this; the verdict lags the editable port field by at most
  /// one tick, which is irrelevant for a warning badge.
  @Published private(set) var portListening = false

  /// Re-probe the listener set off the main thread and publish the result.
  func refreshPortListening(port: Int) async {
    let inUse = await Task.detached(priority: .utility) {
      !(Self.listenerPids(port: port) ?? []).isEmpty
    }.value
    portListening = inUse
  }

  private nonisolated static func listenerPids(port: Int) -> [pid_t]? {
    // Note: the port needs a colon (`-i :8000`). A bare number makes lsof
    // fail with "unknown protocol name" and print nothing.
    guard let output = runTool("/usr/sbin/lsof", ["-nP", "-i", ":\(port)", "-t", "-sTCP:LISTEN"])
    else {
      return nil
    }
    return output.split(separator: "\n").compactMap {
      pid_t($0.trimmingCharacters(in: .whitespaces))
    }
  }

  /// Run a /usr tool, capture trimmed stdout (stderr discarded). Nil on failure.
  private nonisolated static func runTool(_ path: String, _ args: [String]) -> String? {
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
