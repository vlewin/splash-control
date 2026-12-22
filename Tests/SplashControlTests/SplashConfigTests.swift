import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

@Test("buildLaunchArgs passes --state-format when supported and config sets it")
func buildLaunchArgsStateFormat() {
  var cfg = SplashConfig()
  cfg.stateFormat = "bf16"
  let supports: Set<String> = ["--state-format"]
  let args = SplashProcess.buildLaunchArgs(cfg, supports: supports)
  #expect(args.contains("--state-format"))
  #expect(args.contains("bf16"))

  // When flag is not supported by probed binary, it is dropped
  let argsUnsupported = SplashProcess.buildLaunchArgs(cfg, supports: [])
  #expect(!argsUnsupported.contains("--state-format"))
}

@Test("a cached model launched from disk gets --model-dir, gated on the binary")
func buildLaunchArgsModelDir() {
  var cfg = SplashConfig()
  cfg.model = "mlx-community/Inkling-2-Mini-oQ4e-mtp"
  cfg.modelDir = "/models/inkling"
  let args = SplashProcess.buildLaunchArgs(cfg, supports: ["--model-dir"])
  #expect(args.contains("--model-dir"))
  #expect(args.contains("/models/inkling"))
  // A binary predating the flag refuses it outright, so it is never passed.
  #expect(!SplashProcess.buildLaunchArgs(cfg, supports: []).contains("--model-dir"))
  cfg.modelDir = nil
  #expect(!SplashProcess.buildLaunchArgs(cfg, supports: ["--model-dir"]).contains("--model-dir"))
}

@Test("buildLaunchArgs passes --max-cache-disk for auto, explicit size, and 0")
func buildLaunchArgsMaxCacheDisk() {
  var cfg = SplashConfig()
  cfg.maxCacheDisk = "auto"
  #expect(SplashProcess.buildLaunchArgs(cfg).contains("auto"))

  cfg.maxCacheDisk = "16G"
  #expect(SplashProcess.buildLaunchArgs(cfg).contains("16G"))

  cfg.maxCacheDisk = "0"
  #expect(SplashProcess.buildLaunchArgs(cfg).contains("0"))

  cfg.maxCacheDisk = ""
  #expect(!SplashProcess.buildLaunchArgs(cfg).contains("--max-cache-disk"))
}

// splash 1.4.0: streaming stores (--expert-memory, --ple-memory,
// --sparse-kv-memory), draft verification, and the 1M context ceiling.
@Test("store sizes that splash accepts pass the launcher's sanitizer")
func storeSizesThatSplashAccepts() {
  #expect(SplashProcess.sanitizedStoreSize("16G", allowOff: true) == "16G")
  #expect(SplashProcess.sanitizedStoreSize("2.5G", allowOff: true) == "2.5G")
  #expect(SplashProcess.sanitizedStoreSize("1200M", allowOff: false) == "1200M")
  #expect(SplashProcess.sanitizedStoreSize("512K", allowOff: false) == "512K")
  #expect(SplashProcess.sanitizedStoreSize("off", allowOff: true) == "off")
  #expect(SplashProcess.sanitizedStoreSize("auto", allowOff: true) == nil)
}

@Test("store sizes splash would reject are dropped, not forwarded")
func storeSizesThatSplashRejects() {
  // Each of these is an argparse exit 2: a dead server, not a warning.
  #expect(SplashProcess.sanitizedStoreSize("16Gx", allowOff: true) == nil)
  #expect(SplashProcess.sanitizedStoreSize(".5G", allowOff: true) == nil)
  #expect(SplashProcess.sanitizedStoreSize("0", allowOff: true) == nil)
  #expect(SplashProcess.sanitizedStoreSize("16 G", allowOff: true) == nil)
  #expect(SplashProcess.sanitizedStoreSize("off", allowOff: false) == nil)
}

@Test("the 1.4.0 flags are gated on the probed binary like every other one")
func streamingFlagsGate() {
  var cfg = SplashConfig()
  cfg.expertMemory = "16G"
  cfg.verifyRows = "all"
  let supports: Set<String> = ["--expert-memory", "--verify-rows"]
  let args = SplashProcess.buildLaunchArgs(cfg, supports: supports)
  #expect(args.contains("--expert-memory"))
  #expect(args.contains("16G"))
  #expect(args.contains("--verify-rows"))
  #expect(!SplashProcess.buildLaunchArgs(cfg, supports: []).contains("--expert-memory"))
  cfg.verifyRows = "turbo"
  #expect(!SplashProcess.buildLaunchArgs(cfg, supports: supports).contains("--verify-rows"))
}

@Test("the context validator reads M as a million, not a mebibyte")
func contextCeiling() {
  #expect(SettingsValidator.context("1M")?.text == "Window: 1000000 tokens")
  #expect(SettingsValidator.context("1024K")?.ok == true)
  #expect(SettingsValidator.context("1048576")?.ok == true)
  #expect(SettingsValidator.context("1048577")?.ok == false)
  #expect(SettingsValidator.context("1.1M")?.ok == false)
  #expect(SettingsValidator.context("512K")?.ok == true)
}

@Test("expert RAM on auto warns only while the live store streams")
func expertAutoWarning() throws {
  var store = try JSONDecoder().decode(
    StatusDTO.StreamedExperts.self,
    from: Data(#"{"arena_bytes":28140158976,"slots":20356,"experts":24576}"#.utf8))
  #expect(SettingsValidator.expertAuto(nil, store: store)?.ok == false)
  #expect(SettingsValidator.expertAuto("auto", store: store)?.text.contains("83%") == true)
  #expect(SettingsValidator.expertAuto("24G", store: store) == nil)
  store.slots = 24576
  #expect(SettingsValidator.expertAuto(nil, store: store) == nil)
  #expect(SettingsValidator.expertAuto(nil, store: nil) == nil)
}

@Test("1.7.x precision and concurrency flags gate and validate safely")
func splash175LaunchFlagsGate() throws {
  var cfg = SplashConfig()
  cfg.weights = "auto"
  cfg.cachedStates = "exact"
  cfg.maxConcurrentRequests = 6

  let supports: Set<String> = ["--weights", "--cached-states", "--max-concurrent-requests"]
  let args = SplashProcess.buildLaunchArgs(cfg, supports: supports)
  #expect(args.contains("--weights"))
  #expect(args.contains("auto"))
  #expect(args.contains("--cached-states"))
  #expect(args.contains("exact"))
  #expect(args.contains("--max-concurrent-requests"))
  #expect(args.contains("6"))

  let unsupported = SplashProcess.buildLaunchArgs(cfg, supports: [])
  #expect(!unsupported.contains("--weights"))
  #expect(!unsupported.contains("--cached-states"))
  #expect(!unsupported.contains("--max-concurrent-requests"))

  cfg.weights = "int4"
  cfg.cachedStates = "fp16"
  cfg.maxConcurrentRequests = 9
  let rejected = SplashProcess.buildLaunchArgs(cfg, supports: supports)
  #expect(!rejected.contains("--weights"))
  #expect(!rejected.contains("--cached-states"))
  #expect(!rejected.contains("--max-concurrent-requests"))

  var saved = SplashConfig()
  saved.weights = "auto"
  saved.cachedStates = "exact"
  saved.maxConcurrentRequests = 6
  let back = try JSONDecoder().decode(SplashConfig.self, from: try JSONEncoder().encode(saved))
  #expect(back == saved)
}

@Test("allowedHost splits spaces, tabs, and newlines cleanly")
func allowedHostMultilineWhitespaceSplit() {
  var cfg = SplashConfig()
  cfg.allowedHost = "localhost  host.docker.internal\nMacbook.local\t"
  let args = SplashProcess.buildLaunchArgs(cfg)
  let pairs = zip(args, args.dropFirst()).filter { $0.0 == "--allowed-host" }.map(\.1)
  #expect(pairs == ["localhost", "host.docker.internal", "Macbook.local"])
}

@Test("a memory cap needs consecutive paused polls, not one")
func budgetPauseNeedsConsecutivePolls() {
  let paused = (0..<StatsModel.budgetPausePolls).map {
    Sample(date: Date().addingTimeInterval(Double($0)), growthAllowed: false)
  }
  #expect(!StatsModel.budgetPauseSustained(in: Array(paused.dropLast())))
  #expect(StatsModel.budgetPauseSustained(in: paused))

  var flapping = paused
  flapping[1].growthAllowed = true
  #expect(!StatsModel.budgetPauseSustained(in: flapping))
  #expect(!StatsModel.budgetPauseSustained(in: []))
}

@Test("a running shell tool yields its shellID, a completed one does not")
func shellIDFromRunningShellTool() throws {
  let running = #"{"data":[{"time":{"created":1},"content":[{"type":"tool","state":{"status":"running","metadata":{"shellID":"sh_1"}}}]}]}"#
  #expect(OpenCodeSessionAdapter.shellID(fromMessagesData: Data(running.utf8)) == "sh_1")
  let done = #"{"data":[{"time":{"created":1},"content":[{"type":"tool","state":{"status":"completed","metadata":{"exit":0,"truncated":false}}}]}]}"#
  #expect(OpenCodeSessionAdapter.shellID(fromMessagesData: Data(done.utf8)) == nil)
}

@Test("the shell registry maps a running shell id to its pid")
func shellPIDsFromRegistry() throws {
  let json = #"{"data":[{"id":"sh_1","pid":42,"status":"running"},{"id":"sh_2","pid":1,"status":"running"}]}"#
  let map = OpenCodeSessionAdapter.shellPIDs(fromShellsData: Data(json.utf8))
  #expect(map["sh_1"] == 42)
  #expect(map["sh_2"] == nil)
}

@Test("a caller inherits the session of its owning shell only")
func callerSessionLink() {
  let session = OpenCodeSession(
    id: "ses_1", title: "", directory: "", providerID: "p", modelID: "m",
    variant: nil, busyMs: nil, updatedMs: nil, state: .activeTurn,
    shellID: "sh_1", shellPID: 42)
  let child = CallerInfo(
    pid: 43, process: "", peer: "", connections: 1, parentPID: 42,
    ancestorPIDs: [42])
  #expect(CallerMonitor.sessionID(for: child, sessions: [session]) == "ses_1")
  let grandchild = CallerInfo(
    pid: 44, process: "", peer: "", connections: 1, parentPID: 42,
    ancestorPIDs: [42, 7])
  #expect(CallerMonitor.sessionID(for: grandchild, sessions: [session]) == "ses_1")
  let orphan = CallerInfo(
    pid: 99, process: "", peer: "", connections: 1, parentPID: 1)
  #expect(CallerMonitor.sessionID(for: orphan, sessions: [session]) == nil)
}

@Test("ancestor pids walk through wrappers and stop before launchd")
func ancestorPIDsWalk() {
  let parents: [pid_t: pid_t] = [42: 7, 7: 1]
  let pids = CallerMonitor.ancestorPIDs(from: 42) { pid in
    parents[pid].map { ($0, "") }
  }
  #expect(pids == [42, 7])
}

@Test("NVFP4 reaches argv only for Qwen4 on a binary that advertises it")
func nvfp4ArgGate() {
  var cfg = SplashConfig()
  cfg.model = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"
  cfg.kvFormat = "nvfp4"
  #expect(SplashProcess.buildLaunchArgs(cfg, supportsNVFP4: true).contains("nvfp4"))
  #expect(!SplashProcess.buildLaunchArgs(cfg).contains("nvfp4"))
  cfg.model = "other/model"
  #expect(!SplashProcess.buildLaunchArgs(cfg, supportsNVFP4: true).contains("nvfp4"))
}

@Test("strict thinking and PLE file cache are gated on the binary's flags")
func newServeFlagGates() {
  var cfg = SplashConfig()
  cfg.strictThinking = "on"
  cfg.pleFileCache = true
  let plain = SplashProcess.buildLaunchArgs(cfg)
  #expect(!plain.contains("--strict-thinking"))
  #expect(!plain.contains("--ple-file-cache"))
  let gated = SplashProcess.buildLaunchArgs(
    cfg, supports: ["--strict-thinking", "--ple-file-cache"])
  #expect(gated.contains("--strict-thinking"))
  #expect(gated.contains("--ple-file-cache"))
  #expect(gated.contains("on"))
}

@Test("disk tier: unset is Auto and enabled; 0, off and empty disable it")
func diskTierEnabledTreatsNilAsAuto() {
  #expect(SettingsValidator.diskTierEnabled(nil))
  #expect(SettingsValidator.diskTierEnabled("auto"))
  #expect(SettingsValidator.diskTierEnabled("48G"))
  #expect(!SettingsValidator.diskTierEnabled("0"))
  #expect(!SettingsValidator.diskTierEnabled("off"))
  #expect(!SettingsValidator.diskTierEnabled(""))
}

@Test("strict thinking: off emits nothing, on emits the bare flag, auto needs 1.8.1")
func strictThinkingModes() {
  var cfg = SplashConfig()
  #expect(!SplashProcess.buildLaunchArgs(cfg, supports: ["--strict-thinking"]).contains("--strict-thinking"))
  cfg.strictThinking = "on"
  let on = SplashProcess.buildLaunchArgs(cfg, supports: ["--strict-thinking"])
  #expect(on.contains("--strict-thinking"))
  #expect(!on.contains("auto"))
  cfg.strictThinking = "auto"
  let legacy = SplashProcess.buildLaunchArgs(cfg, supports: ["--strict-thinking"])
  #expect(!legacy.contains("--strict-thinking"))
  let modern = SplashProcess.buildLaunchArgs(
    cfg, supports: ["--strict-thinking"], supportsStrictThinkingModes: true)
  #expect(modern.contains("--strict-thinking"))
  #expect(modern.contains("auto"))
}

@Test("gpu share: 100 emits nothing, 80 emits the flag only when the binary advertises it")
func gpuShareEmission() {
  var cfg = SplashConfig()
  #expect(cfg.gpuShare == 100)
  #expect(!SplashProcess.buildLaunchArgs(cfg, supports: ["--gpu-share"]).contains("--gpu-share"))
  cfg.gpuShare = 80
  #expect(!SplashProcess.buildLaunchArgs(cfg, supports: []).contains("--gpu-share"))
  let args = SplashProcess.buildLaunchArgs(cfg, supports: ["--gpu-share"])
  #expect(args.contains("--gpu-share"))
  #expect(args.contains("80"))
}

@Test("lora adapter: only an existing folder, only on a binary that advertises the flag")
func loraAdapterGating() {
  var cfg = SplashConfig()
  #expect(!SplashProcess.buildLaunchArgs(cfg, supports: ["--lora"]).contains("--lora"))
  cfg.loraAdapter = "/nope/does-not-exist"
  #expect(!SplashProcess.buildLaunchArgs(cfg, supports: ["--lora"]).contains("--lora"))
  let dir = FileManager.default.temporaryDirectory.path
  cfg.loraAdapter = dir
  #expect(!SplashProcess.buildLaunchArgs(cfg, supports: []).contains("--lora"))
  let args = SplashProcess.buildLaunchArgs(cfg, supports: ["--lora"])
  #expect(args.contains("--lora"))
  #expect(args.contains(dir))
  // Exactly once: a duplicated flag reaches strict parse_args twice.
  #expect(args.filter { $0 == "--lora" }.count == 1)
}

@Test("lora adapter: stored per model, adopted from the listener argv")
func loraAdapterPerModel() throws {
  let cfg = try JSONDecoder().decode(
    SplashConfig.self,
    from: Data(#"{"profilesByModel":{"m1":{"loraAdapter":"/adapters/one"}}}"#.utf8))
  #expect(cfg.profilesByModel["m1"]?.loraAdapter == "/adapters/one")
  let adopted = SplashProcess.configDescribingServer(
    ["--lora", "/adapters/two", "--model", "m"], base: SplashConfig())
  #expect(adopted.loraAdapter == "/adapters/two")
  #expect(adopted.extraArgs == nil)
}

@MainActor
@Test("bench LoRA override: launchArgs swaps the everyday adapter for the run's")
func benchLoRAOverrideLaunchArgs() throws {
  let dir = FileManager.default.temporaryDirectory
    .appendingPathComponent("bench-lora-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: dir) }

  var cfg = SplashConfig()
  let process = SplashProcess(config: cfg)
  // --lora is capability-gated: stand in for a binary that advertises it
  // instead of probing the real splash.
  process.stubServeFlagsForTesting(["--lora"])

  // Override active, nothing stored: the run's adapter is the only LoRA.
  process.benchLoRAOverrideActive = true
  process.benchLoRAOverride = dir.path
  let args = process.launchArgs
  #expect(args.contains("--lora"))
  #expect(args.contains(dir.path))

  // Override active with nil: the everyday adapter drops for the run.
  cfg.loraAdapter = dir.path
  process.updateConfig(cfg)
  process.benchLoRAOverride = nil
  let overridden = process.launchArgs
  #expect(!overridden.contains("--lora"))
}

@Test("bind host: loopback passes nothing, all is 0.0.0.0, lan needs a live address")
func bindHostResolves() {
  #expect(SplashProcess.bindHost("loopback", custom: nil, lan: "10.1.2.3") == nil)
  #expect(SplashProcess.bindHost("all", custom: nil, lan: nil) == "0.0.0.0")
  #expect(SplashProcess.bindHost("lan", custom: nil, lan: "10.1.2.3") == "10.1.2.3")
  // A stale lease must not become an exit-2 startup failure: no address, no flag.
  #expect(SplashProcess.bindHost("lan", custom: nil, lan: nil) == nil)
  #expect(SplashProcess.bindHost("custom", custom: "192.0.2.9", lan: nil) == "192.0.2.9")
  #expect(SplashProcess.bindHost("custom", custom: "  ", lan: nil) == nil)
  #expect(SplashProcess.bindHost("nonsense", custom: nil, lan: nil) == nil)
}

@Test("bind scope: all emits --host only when advertised, and adoption reads it back")
func bindScopeEmissionAndAdoption() {
  var cfg = SplashConfig()
  #expect(cfg.bindScope == "loopback")
  #expect(!SplashProcess.buildLaunchArgs(cfg, supports: ["--host"]).contains("--host"))
  cfg.bindScope = "all"
  #expect(!SplashProcess.buildLaunchArgs(cfg, supports: []).contains("--host"))
  // No key is a warning, not a refusal: exposure is the user's call.
  let args = SplashProcess.buildLaunchArgs(cfg, supports: ["--host"])
  #expect(args.contains("--host"))
  #expect(args.contains("0.0.0.0"))
  let base = SplashConfig()
  #expect(
    SplashProcess.configDescribingServer(["--host", "0.0.0.0", "--model", "m"], base: base)
      .bindScope == "all")
  #expect(
    SplashProcess.configDescribingServer(["--model", "m"], base: base).bindScope == "loopback")
  let adopted = SplashProcess.configDescribingServer(
    ["--host", "192.0.2.9", "--model", "m"], base: base)
  #expect(adopted.bindScope == "custom")
  #expect(adopted.bindHost == "192.0.2.9")
}

@Test("a generated API key is sk- plus 32 base62 characters, and never repeats")
func newAPIKeyFormat() {
  let key = SplashConfig.newAPIKey()
  #expect(key.hasPrefix("sk-"))
  #expect(key.count == 35)
  #expect(
    key.dropFirst(3).allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) })
  #expect(key != SplashConfig.newAPIKey())
}

@Test("SPLASH_CONTROL_CONFIG overrides the config path; unset or empty keeps the normal one")
func configPathEnvOverride() {
  let override = ConfigStore.configURL(env: ["SPLASH_CONTROL_CONFIG": "/tmp/alt-config.json"])
  #expect(override.path == "/tmp/alt-config.json")
  let normal = ConfigStore.configURL(env: [:])
  #expect(normal.lastPathComponent == "splash-control-config.json")
  #expect(normal.path.hasSuffix("Application Support/SplashControl/splash-control-config.json"))
  #expect(ConfigStore.configURL(env: ["SPLASH_CONTROL_CONFIG": ""]).path == normal.path)
}
