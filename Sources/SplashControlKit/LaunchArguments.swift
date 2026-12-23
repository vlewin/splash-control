import Foundation

/// Building the `splash serve` command line: which flags a config earns, the
/// gate each one waits on, and the shape each value must take to survive the
/// server's strict `parse_args`. Pure and Foundation-only, so a wrong flag is
/// assertable here rather than at spawn time. The two facts only the app knows
/// — this Mac's LAN address and the log sink — are passed in.
public enum LaunchArguments {

  /// The exact `splash serve` command line for a config. Pure in its arguments,
  /// so Scripts/check_core.sh can assert it, because a wrong flag here is
  /// invisible until the server refuses to start.
  /// The API key is deliberately absent: it travels in the environment.
  /// `lan` is this Mac's LAN address and `log` receives the line about a
  /// dropped extra arg; only the app knows either.
  nonisolated public static func buildLaunchArgs(
    _ cfg: SplashConfig, supports: Set<String> = [], supportsNVFP4: Bool = false,
    supportsQ4KV: Bool = false, supportsStrictThinkingModes: Bool = false, lan: String?,
    log: (String) -> Void
  ) -> [String] {
    var args = ["serve", "--model", cfg.model, "--port", String(cfg.port)]
    // --host is the app's flag, not a pass-through: an older binary that does
    // not advertise it stays on loopback rather than exiting 2 at startup.
    if let host = bindHost(cfg.bindScope, custom: cfg.bindHost, lan: lan),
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
      // NVFP4 is Qwen4-35B-A3B-only and 1.8.0-only; q4_gs32_zpf16 is Muse
      // Glimmer-only and 1.9.1-only. The profile keeps each per model, but a
      // hand-edited file must not hand one to another target; int8/bf16 every
      // model.
      if f == "nvfp4" {
        if SplashConfig.isQwen4Family(cfg.model) && supportsNVFP4 {
          args += ["--kv-format", f]
        }
      } else if f == "q4_gs32_zpf16" {
        if SplashConfig.isMuseGlimmer(cfg.model) && supportsQ4KV {
          args += ["--kv-format", f]
        }
      } else {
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
    if cfg.loopAdapterEnabled, let adapter = sanitizedLoopAdapter(cfg.loopAdapter),
      supports.contains("--loop-adapter")
    {
      args += ["--loop-adapter", adapter]
    }
    // A LoRA adapter is applied at runtime, so a missing folder is the only
    // thing worth guarding: upstream refuses it at startup under strict
    // parse_args, which is a crash-loop rather than a warning.
    if let dir = sanitizedLoRA(cfg.loraAdapter), supports.contains("--lora") {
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
      if let dir = sanitizedCacheDir(cfg.cacheDir), supports.contains("--cache-dir") {
        args += ["--cache-dir", dir]
      }
    }
    if supports.contains("--idle-release"),
      let idle = ServerArguments.sanitizedIdleRelease(cfg.idleRelease)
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
    if let v = sanitizedStoreSize(cfg.expertMemory, allowOff: true),
      supports.contains("--expert-memory")
    {
      args += ["--expert-memory", v]
    }
    if let v = sanitizedStoreSize(cfg.pleMemory, allowOff: true),
      supports.contains("--ple-memory")
    {
      args += ["--ple-memory", v]
    }
    if let v = sanitizedStoreSize(cfg.sparseKvMemory, allowOff: false),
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
    if cfg.expertFileCache, supports.contains("--expert-file-cache") {
      args += ["--expert-file-cache", "on"]
    }
    if let extra = cfg.extraArgs, !extra.isEmpty {
      let tokens = extra.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
      args += verifiedExtraArgs(tokens, supports: supports, log: log)
    }
    return args
  }

  /// `extraArgs` is the escape hatch and bypasses the capability gate, so a flag
  /// the binary no longer advertises would crash-loop under strict `parse_args`
  /// after an upgrade. When the probe succeeded, drop such a flag and its value;
  /// keep positionals, and keep everything when the probe failed.
  /// `log` receives the line about what was dropped; only the app knows where
  /// that goes.
  nonisolated public static func verifiedExtraArgs(
    _ tokens: [String], supports: Set<String>, log: (String) -> Void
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
      log("extra_args_dropped unverified=\(dropped.joined(separator: ",")) reason=not in --help")
    }
    return kept
  }

  /// `--cache-dir` takes the persistent cache's root. The server expands `~`
  /// and makes a relative path absolute against its own cwd, so only an
  /// absolute path is passed; anything else drops the flag. The directory need
  /// not exist — the engine creates its root.
  nonisolated public static func sanitizedCacheDir(_ value: String?) -> String? {
    guard let value else { return nil }
    let raw = value.trimmingCharacters(in: .whitespaces)
    guard !raw.isEmpty else { return nil }
    let expanded = (raw as NSString).expandingTildeInPath
    return expanded.hasPrefix("/") ? expanded : nil
  }

  /// `--loop-adapter` takes a folder holding `loop_adapter_mlx.json`; the
  /// engine reads its `.safetensors` beside it. Refuse anything else here:
  /// upstream's parser exits 2 on a bad folder, which is a crash-loop.
  nonisolated public static func sanitizedLoopAdapter(_ value: String?) -> String? {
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
  nonisolated public static func sanitizedLoRA(_ value: String?) -> String? {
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

  /// The grammar `--expert-memory`, `--ple-memory` and `--sparse-kv-memory`
  /// take: auto, off (where the flag allows it), or a byte count with an
  /// optional K/M/G unit, with or without the B, and a fraction before the
  /// unit. Returns the value to pass, or nil when the server would refuse it
  /// — which under strict parse_args is a crash-loop, not a warning.
  nonisolated public static func sanitizedStoreSize(_ value: String?, allowOff: Bool) -> String? {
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

  /// The `--host` value a scope resolves to at launch, or nil for loopback.
  /// `lan` with no address must fall back to loopback: binding an address this
  /// Mac no longer has is an exit-2 startup failure the tray would restart into
  /// forever. Pure in its arguments so the fallback is testable.
  nonisolated public static func bindHost(_ scope: String, custom: String?, lan: String?) -> String?
  {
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

}
