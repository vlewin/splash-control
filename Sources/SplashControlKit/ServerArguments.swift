import Foundation

/// Reading a server's command line: which flags matter, how their values are
/// spelled, and how an argv becomes a `SplashConfig`. Pure and Foundation-only,
/// so the parse is testable off macOS.
public enum ServerArguments {

  /// Floor flags: they change what the server must keep resident. Budget,
  /// context, lanes and disk cache are calculator inputs and are not compared.
  nonisolated public static let memoryFlagNames: Set<String> = [
    "--model", "--expert-memory", "--ple-memory", "--sparse-kv-memory",
    "--kv-format", "--state-format", "--weights", "--language-only",
    "--loop-adapter",
  ]

  /// Memory-relevant flags as name → value, from any command line: our own
  /// `serve …` argv or an adopted `python3 -m server.server …` argv. Unrelated
  /// flags are ignored. Later duplicates win.
  nonisolated public static func memoryFlags(_ args: [String]) -> [String: String] {
    var flags: [String: String] = [:]
    for pair in flagPairs(args) where memoryFlagNames.contains(pair.name) {
      flags[pair.name] = pair.value ?? ""
    }
    return flags
  }

  /// Every `--flag value`, `--flag=value` and bare `--flag` in a command line,
  /// in argv order. Non-flag position arguments are skipped. Later duplicates
  /// are kept in order; callers decide which one wins.
  nonisolated public static func flagPairs(_ args: [String]) -> [(name: String, value: String?)] {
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
  nonisolated public static let serverConfigFlagNames: Set<String> = [
    "--model", "--model-dir", "--max-memory", "--max-context", "--kv-format",
    "--state-format", "--cached-states", "--weights", "--loop-adapter", "--lora",
    "--max-concurrent-requests", "--max-cache-disk", "--allowed-host",
    "--max-request-size", "--max-image-pixels", "--no-webui", "--language-only",
    "--persistent-cache", "--cache-dir", "--idle-release", "--disable-ane",
    "--allow-idle-sleep", "--served-model-name", "--announce-served-name",
    "--default-reasoning-effort", "--strict-thinking", "--expert-memory",
    "--ple-memory", "--sparse-kv-memory", "--verify-rows", "--activations",
    "--ple-file-cache", "--expert-file-cache", "--gpu-share", "--port", "--host", "--binary",
    "--serve-record",
  ]

  /// "1800.0" is how the server echoes an integer; the config should keep "1800".
  /// The server counts seconds; the config's vocabulary is `90s`, `30m`, `2h`
  /// (the Settings field's own examples), and a bare number is the trap the
  /// field warns about. Exact unit multiples are spelled in their unit;
  /// anything else passes through, `off` included.
  nonisolated public static func normalizedIdleRelease(_ raw: String) -> String {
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
  nonisolated public static func normalizedMaxContext(_ raw: String) -> String {
    let value = raw.trimmingCharacters(in: .whitespaces)
    guard let tokens = Int(value), tokens > 0 else { return raw }
    // `1M` is 1,000,000 tokens, which no 1024 multiple spells — and that decimal
    // count is exactly what the server echoes for `--max-context 1M`.
    if tokens == 1_000_000 { return "1M" }
    guard tokens % 1024 == 0, tokens < 1_048_576 else { return raw }
    return "\(tokens / 1024)K"
  }

  /// The flags `splash serve` consumes itself: the server's own command line
  /// never names them, so an adopted argv needs them put back, or the config
  /// synced from it loses the adapter. The served directory's `model.json`
  /// lists the adapter's files. A server without vision either ran with
  /// `--language-only` or has a text-only model, so only a saved flag is kept.
  nonisolated public static func launcherFlags(
    servedBy args: [String], savedLanguageOnly: Bool
  ) -> [String] {
    guard let module = args.firstIndex(of: "server.server"), module + 1 < args.count else {
      return []
    }
    let manifest = URL(fileURLWithPath: args[module + 1]).appendingPathComponent("model.json")
    guard let data = try? Data(contentsOf: manifest),
      let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    else { return [] }
    var flags: [String] = []
    let files = json["files"] as? [String: Any]
    if let adapter = files?["lora/adapter_config.json"] as? [String: Any],
      let path = adapter["path"] as? String
    {
      flags += ["--lora", (path as NSString).deletingLastPathComponent]
    }
    if savedLanguageOnly, json["vision_format"] as? String == "none" {
      flags.append("--language-only")
    }
    return flags
  }

  /// The config that describes the server this command line runs. Every field
  /// the app can emit is taken from the flag; a flag the server never received
  /// resets that field (the server is the truth, not the old config), and every
  /// other flag is preserved in `extraArgs`. App preferences (port, autoStart,
  /// stopOnQuit, dashboard, tray, bench) are copied from `base` untouched.
  /// `lan` is this Mac's LAN address, passed in rather than read here so the
  /// `--host` comparison stays pure and testable.
  nonisolated public static func configDescribingServer(
    _ args: [String], base: SplashConfig, lan: String?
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
    // Both carry a value (`off`/`auto`/`on`), so presence alone is not "on":
    // a server run with `off` must read back as off.
    cfg.pleFileCache = value("--ple-file-cache") == "on"
    cfg.expertFileCache = value("--expert-file-cache") == "on"
    cfg.gpuShare =
      value("--gpu-share").flatMap(Int.init).map(SplashConfig.clampedGpuShare) ?? 100
    let hosts = pairs.filter { $0.name == "--allowed-host" }.compactMap(\.value)
    cfg.allowedHost = hosts.isEmpty ? nil : hosts.joined(separator: " ")
    // --host is app-owned, so it never lands in extraArgs; read the bind back or
    // a restart would silently move an exposed server onto loopback.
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
  nonisolated public static func unmappedFlagNames(_ args: [String]) -> [String] {
    flagPairs(args).map(\.name).filter { !serverConfigFlagNames.contains($0) }
  }

  /// The value of one `--flag` in a command line: `--flag value` or
  /// `--flag=value`, later duplicates winning (argparse takes the last).
  nonisolated public static func flagValue(_ name: String, in args: [String]) -> String? {
    var found: String?
    for pair in flagPairs(args) where pair.name == name {
      if let value = pair.value { found = value }
    }
    return found
  }

  /// Pure so the parse is assertable: `--model X` may appear as two argv
  /// entries or as `--model=X`, and a model id may contain dashes, so the
  /// split cannot be a substring match.
  nonisolated public static func parseModel(_ args: [String]?) -> String? {
    guard let args else { return nil }
    for (i, arg) in args.enumerated() {
      if arg == "--model", i + 1 < args.count { return args[i + 1] }
      if arg.hasPrefix("--model=") { return String(arg.dropFirst("--model=".count)) }
    }
    return nil
  }

  /// `--idle-release` accepts `off`, a bare number of **seconds**, or a number
  /// with one `s`/`m`/`h` suffix — and nothing else. Its parser is strict:
  /// `abc`, `15x` and `1h30m` each abort startup with exit 2, so a typo here
  /// is a dead server, not a warning. Returns the value to pass, or nil when
  /// the server would refuse it. `buildLaunchArgs` drops a malformed value
  /// rather than forwarding it; `SettingsValidator.idleRelease` calls the same
  /// function so the UI cannot disagree with what gets launched.
  nonisolated public static func sanitizedIdleRelease(_ value: String?) -> String? {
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

  /// The same grammar as `sanitizedIdleRelease`, resolved to seconds, so a
  /// configured value can be compared against the interval the running server
  /// reports. `off` is nil because it has no interval — the server publishes
  /// null for it, and calling that "infinite" would invent a number.
  nonisolated public static func idleReleaseSeconds(_ value: String?) -> Double? {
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
}
