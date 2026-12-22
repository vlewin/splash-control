import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

// Regression guard for the 1.0.0 breaking change: the default port follows
// splash's own default (8000, `splash serve --port`'s fallback) so a vanilla
// server and the app agree, while a saved config keeps the port it chose.
// The app is macOS-gated in Package.swift, so this target is too.

@Test("fresh config defaults to splash's port 8000")
func freshConfigDefaultsToSplashPort() {
  #expect(SplashConfig().port == 8000)
}

@Test("saved port survives decode (0.9.0 files keep 9000)")
func savedPortSurvivesDecode() throws {
  let cfg = try JSONDecoder().decode(SplashConfig.self, from: Data(#"{"port":9000}"#.utf8))
  #expect(cfg.port == 9000)
}

@Test("coding bench setup defaults and round-trips")
func codingBenchConfigRoundTrips() throws {
  let fresh = SplashConfig()
  #expect(fresh.codingDataset == "terminal-bench@2.0")
  #expect(fresh.codingAgent == "terminus-2")
  #expect(fresh.codingEffort == "none")
  #expect(fresh.codingJobsDir == "")
  #expect(fresh.codingTaskCount == 10)
  var cfg = fresh
  cfg.codingDataset = "terminal-bench@2.1"
  cfg.codingAgent = "codex"
  cfg.codingEffort = "high"
  cfg.codingJobsDir = "/tmp/jobs"
  cfg.codingTaskCount = 25
  let decoded = try JSONDecoder().decode(SplashConfig.self, from: JSONEncoder().encode(cfg))
  #expect(decoded.codingDataset == "terminal-bench@2.1")
  #expect(decoded.codingAgent == "codex")
  #expect(decoded.codingEffort == "high")
  #expect(decoded.codingJobsDir == "/tmp/jobs")
  #expect(decoded.codingTaskCount == 25)
}

@Test("codingEffort falls back to none when the key is missing or empty")
func codingEffortFallsBackToNone() throws {
  func decode(_ json: String) throws -> SplashConfig {
    try JSONDecoder().decode(SplashConfig.self, from: Data(json.utf8))
  }
  #expect(try decode("{}").codingEffort == "none")
  #expect(try decode(#"{"codingAgent":"codex"}"#).codingEffort == "none")
}

@Test("codingFreshStart: missing key defaults on, saved value round-trips")
func codingFreshStartDecodes() throws {
  func decode(_ json: String) throws -> SplashConfig {
    try JSONDecoder().decode(SplashConfig.self, from: Data(json.utf8))
  }
  #expect(try decode("{}").codingFreshStart == true)
  #expect(try decode(#"{"codingFreshStart":false}"#).codingFreshStart == false)
  #expect(try decode(#"{"codingFreshStart":true}"#).codingFreshStart == true)
}

@Test("codingTaskCount: a missing key is 10; a decoded 0 or less clamps to 1")
func codingTaskCountClamps() throws {
  func decode(_ json: String) throws -> SplashConfig {
    try JSONDecoder().decode(SplashConfig.self, from: Data(json.utf8))
  }
  #expect(try decode("{}").codingTaskCount == 10)
  #expect(try decode(#"{"codingTaskCount":0}"#).codingTaskCount == 1)
  #expect(try decode(#"{"codingTaskCount":-3}"#).codingTaskCount == 1)
  #expect(try decode(#"{"codingTaskCount":25}"#).codingTaskCount == 25)
}

@Test("missing port key falls back to the default")
func missingPortFallsBackToDefault() throws {
  let cfg = try JSONDecoder().decode(SplashConfig.self, from: Data("{}".utf8))
  #expect(cfg.port == 8000)
}

// Issue #102: every host is offered every context row; a configured window
// above 128K on a host under 64 GiB shows a warning instead of being hidden.

@Test("issue #102: every host is offered every context row")
func contextRowsAllHosts() {
  let all = ["32K", "64K", "128K", "256K", "512K", "1M"]
  for gib in [24.0, 48, 63.9, 64, 128] { #expect(SplashConfig.contextChoices(physicalGiB: gib) == all) }
  #expect(SplashConfig.contextChoices(physicalGiB: nil) == all)
}

@Test("issue #102: above 128K on a host under 64 GiB warns")
func contextHostWarning() {
  #expect(SplashConfig.contextHostWarning("256K", physicalGiB: 24) == "Above 128K needs 64 GiB+; this 24 GiB Mac may spill to SSD or fail to load")
  #expect(SplashConfig.contextHostWarning("1M", physicalGiB: 48) != nil)
  #expect(SplashConfig.contextHostWarning("262144", physicalGiB: 24) != nil)
  #expect(SplashConfig.contextHostWarning("128K", physicalGiB: 24) == nil)
  #expect(SplashConfig.contextHostWarning("131072", physicalGiB: 24) == nil)
  #expect(SplashConfig.contextHostWarning(nil, physicalGiB: 24) == nil)
  #expect(SplashConfig.contextHostWarning("1M", physicalGiB: 64) == nil)
  #expect(SplashConfig.contextHostWarning("1M", physicalGiB: nil) == nil)
  #expect(SplashConfig.contextHostWarning("junk", physicalGiB: 24) == nil)
}

@Test("fresh default follows the recommended preset tier")
func freshDefaultFollowsPresetTier() {
  #expect(SplashConfig.defaultMaxContext(physicalGiB: 24) == "64K")
  #expect(SplashConfig.defaultMaxContext(physicalGiB: 40) == "64K")
  #expect(SplashConfig.defaultMaxContext(physicalGiB: 52) == "128K")
  #expect(SplashConfig.defaultMaxContext(physicalGiB: 96) == "128K")
  #expect(SplashConfig.defaultMaxContext(physicalGiB: nil) == "64K")
}

@Test("saved context window survives decode")
func savedContextSurvivesDecode() throws {
  let cfg = try JSONDecoder().decode(SplashConfig.self, from: Data(#"{"maxContext":"64K"}"#.utf8))
  #expect(cfg.maxContext == "64K")
}

@Test("missing context key falls back to the host's tier")
func missingContextFallsBackToHostTier() throws {
  let cfg = try JSONDecoder().decode(SplashConfig.self, from: Data("{}".utf8))
  #expect(cfg.maxContext == SplashConfig.defaultMaxContext(physicalGiB: HostMemory.physicalGiB))
}

@Test("a saved byte memory limit decodes to its GiB form")
func savedByteMemoryDecodesAsGiB() throws {
  let cfg = try JSONDecoder().decode(
    SplashConfig.self, from: Data(#"{"maxMemory":"51539607552"}"#.utf8))
  #expect(cfg.maxMemory == "48G")
  let suffixed = try JSONDecoder().decode(
    SplashConfig.self, from: Data(#"{"maxMemory":"48G"}"#.utf8))
  #expect(suffixed.maxMemory == "48G")
}

@Test("saved stateFormat survives decode")
func savedStateFormatSurvivesDecode() throws {
  let cfg = try JSONDecoder().decode(SplashConfig.self, from: Data(#"{"stateFormat":"bf16"}"#.utf8))
  #expect(cfg.stateFormat == "bf16")
}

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

@Test("modelDir survives a saved config")
func savedModelDirSurvivesDecode() throws {
  let cfg = try JSONDecoder().decode(
    SplashConfig.self,
    from: Data(#"{"model":"a/b","modelDir":"/models/b"}"#.utf8)
  )
  #expect(cfg.modelDir == "/models/b")
  let absent = try JSONDecoder().decode(SplashConfig.self, from: Data("{}".utf8))
  #expect(absent.modelDir == nil)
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

@Test("a chosen activation precision survives a save and a load")
func activationsRoundTrips() throws {
  var cfg = SplashConfig()
  cfg.activations = "bf16"
  let data = try JSONEncoder().encode(cfg)
  let reloaded = try JSONDecoder().decode(SplashConfig.self, from: data)
  #expect(reloaded.activations == "bf16")
  let fresh = try JSONDecoder().decode(SplashConfig.self, from: JSONEncoder().encode(SplashConfig()))
  #expect(fresh.activations == nil)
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

@Test("reasoning effort off is an input alias for none")
func reasoningEffortOffAlias() {
  #expect(SplashConfig.canonicalReasoningEffort("off") == "none")
  #expect(SplashConfig.canonicalReasoningEffort("high") == "high")
  #expect(SplashConfig.canonicalReasoningEffort("turbo") == nil)
}

@Test("loop adapters decode per model")
func loopAdaptersDecodePerModel() throws {
  let cfg = try JSONDecoder().decode(
    SplashConfig.self,
    from: Data(
      #"{"loopAdapter":"/adapters/qwen4","loopAdaptersByModel":{"qwen4":"/adapters/qwen4"}}"#
        .utf8))
  #expect(cfg.loopAdapter == "/adapters/qwen4")
  #expect(cfg.loopAdaptersByModel["qwen4"] == "/adapters/qwen4")
}

@Test("profiles decode per model")
func profilesDecodePerModel() throws {
  let cfg = try JSONDecoder().decode(
    SplashConfig.self,
    from: Data(
      #"{"profilesByModel":{"qwen4":{"id":"flash","loopAdapter":"/adapters/qwen4"}}}"#.utf8))
  #expect(cfg.profilesByModel["qwen4"]?.id == "flash")
  #expect(cfg.profilesByModel["qwen4"]?.loopAdapter == "/adapters/qwen4")
}

@Test("a model profile keeps its fields across a model switch")
func modelProfileSwitchRoundTrip() {
  // Mirrors ConfigStore.setModel: capture the outgoing model's profile, swap
  // the id, apply the incoming one (fresh when unseen).
  var cfg = SplashConfig()
  cfg.model = "qwen4"
  cfg.activations = "bf16"
  cfg.loopAdapter = "/adapters/qwen4"
  cfg.loopAdapterEnabled = true
  cfg.profilesByModel["qwen4"] = ModelProfile.capturing(cfg)

  cfg.profilesByModel[cfg.model] = ModelProfile.capturing(cfg)
  cfg.model = "bonsai"
  (cfg.profilesByModel["bonsai"] ?? ModelProfile()).apply(to: &cfg)
  #expect(cfg.activations == nil)
  #expect(cfg.loopAdapter == nil)

  cfg.profilesByModel[cfg.model] = ModelProfile.capturing(cfg)
  cfg.model = "qwen4"
  (cfg.profilesByModel["qwen4"] ?? ModelProfile()).apply(to: &cfg)
  #expect(cfg.activations == "bf16")
  #expect(cfg.loopAdapter == "/adapters/qwen4")
  #expect(cfg.loopAdapterEnabled)
}

@Test("the capability fields of a profile decode and apply")
func flashProfileFields() {
  var profile = ModelProfile()
  profile.languageOnly = true
  profile.loopAdapter = "/adapters/qwen4"
  profile.loopAdapterEnabled = true
  #expect(profile.loopAdapterEnabled)
  var cfg = SplashConfig()
  profile.apply(to: &cfg)
  #expect(cfg.loopAdapter == "/adapters/qwen4")
  #expect(cfg.loopAdapterEnabled)
}

@Test("a set folder without the switch key means the loop is on")
func loopEnabledMigration() throws {
  let on = try JSONDecoder().decode(
    SplashConfig.self, from: Data(#"{"loopAdapter":"/adapters/qwen4"}"#.utf8))
  #expect(on.loopAdapterEnabled)
  let off = try JSONDecoder().decode(SplashConfig.self, from: Data("{}".utf8))
  #expect(!off.loopAdapterEnabled)
  let explicit = try JSONDecoder().decode(
    SplashConfig.self,
    from: Data(#"{"loopAdapter":"/a","loopAdapterEnabled":false}"#.utf8))
  #expect(!explicit.loopAdapterEnabled)
}

@Test("an old profile with a saved folder keeps the loop enabled")
func profileLoopMigration() throws {
  let old = try JSONDecoder().decode(
    ModelProfile.self,
    from: Data(#"{"id":"qwen4","loopAdapter":"/adapters/qwen4"}"#.utf8))
  #expect(old.loopAdapterEnabled)
  var cfg = SplashConfig()
  old.apply(to: &cfg)
  #expect(cfg.loopAdapterEnabled)

  let off = try JSONDecoder().decode(
    ModelProfile.self,
    from: Data(#"{"loopAdapter":"/a","loopAdapterEnabled":false}"#.utf8))
  #expect(!off.loopAdapterEnabled)
}

@Test("a fresh install takes the recommended preset's memory and disk tier")
func freshMemoryAndDiskFollowPreset() {
  let rec = HardwarePreset.recommended(physicalGiB: HostMemory.physicalGiB)
  #expect(SplashConfig().maxMemory == rec.maxMemory)
  #expect(SplashConfig().maxCacheDisk == rec.maxCacheDisk)
}

@Test("the recommended preset pins the host-sized tier values")
func recommendedPresetTierValues() {
  // The values the defaults read from, recorded before the preset UI was removed.
  let tiers: [(Double?, String, String, String?)] = [
    (16, "8G", "64K", nil),
    (32, "24G", "64K", nil),
    (64, "52G", "128K", nil),
    (128, "80G", "128K", nil),
    (nil, "16G", "64K", nil),
  ]
  for (gib, memory, context, disk) in tiers {
    let preset = HardwarePreset.recommended(physicalGiB: gib)
    #expect(preset.maxMemory == memory)
    #expect(preset.maxContext == context)
    #expect(preset.maxCacheDisk == disk)
  }
}

@Test("a saved auto disk tier (absent key) stays auto on decode")
func savedAutoDiskTierSurvivesDecode() throws {
  let cfg = try JSONDecoder().decode(SplashConfig.self, from: Data("{}".utf8))
  #expect(cfg.maxCacheDisk == nil)
}

// The tray's Zoom submenu: a closed percent set, tolerant decode like every
// other field, and a factor that refuses anything outside the set.

@Test("dashboard zoom defaults to 100%")
func dashboardZoomDefaultsToHundred() {
  #expect(SplashConfig().dashboardScale == 100)
  #expect(SplashConfig().dashboardScaleFactor == 1)
}

@Test("a saved dashboard scale survives decode, a foreign one reads as 1.0")
func savedDashboardScaleSurvivesDecode() throws {
  let cfg = try JSONDecoder().decode(SplashConfig.self, from: Data(#"{"dashboardScale":150}"#.utf8))
  #expect(cfg.dashboardScale == 150)
  #expect(cfg.dashboardScaleFactor == 1.5)
  // Decode itself stays tolerant (the raw value survives); only the factor
  // guards, so a future set change cannot divide by a nonsense scale.
  let odd = try JSONDecoder().decode(SplashConfig.self, from: Data(#"{"dashboardScale":110}"#.utf8))
  #expect(odd.dashboardScale == 110)
  #expect(odd.dashboardScaleFactor == 1)
}

@Test("the zoom steps are 100–200 in 25% increments")
func dashboardZoomSteps() {
  #expect(SplashConfig.dashboardScaleValues == [100, 125, 150, 175, 200])
}

// Fill Screen mode (issue #55): a persisted mode flag next to the step,
// tolerant like every other field so files without the key keep loading.

@Test("Fill Screen defaults off; an old config without the key decodes off")
func dashboardFillScreenDefaultsOff() throws {
  #expect(SplashConfig().dashboardFullScreen == false)
  let legacy = try JSONDecoder().decode(
    SplashConfig.self, from: Data(#"{"dashboardScale":150,"port":9000}"#.utf8))
  #expect(legacy.dashboardFullScreen == false)
  #expect(legacy.dashboardScale == 150)
  #expect(legacy.port == 9000)
}

@Test("a set Fill Screen flag round-trips encode/decode")
func dashboardFillScreenRoundTrips() throws {
  var cfg = SplashConfig()
  cfg.dashboardFullScreen = true
  let back = try JSONDecoder().decode(SplashConfig.self, from: try JSONEncoder().encode(cfg))
  #expect(back.dashboardFullScreen == true)
  #expect(back == cfg)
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

@Test("NVFP4 is captured per model, survives a save, and never reaches another target")
func nvfp4ProfileRoundTrip() throws {
  var cfg = SplashConfig()
  cfg.model = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"
  cfg.kvFormat = "nvfp4"
  let qwen = ModelProfile.capturing(cfg)
  let decoded = try JSONDecoder().decode(ModelProfile.self, from: JSONEncoder().encode(qwen))
  #expect(decoded.kvFormat == "nvfp4")
  cfg.model = "other/model"
  cfg.kvFormat = nil
  #expect(ModelProfile.capturing(cfg).kvFormat == nil)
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

@Test("new server flags default off in an older config")
func newServeFlagDefaults() throws {
  let cfg = try JSONDecoder().decode(SplashConfig.self, from: Data("{}".utf8))
  #expect(cfg.strictThinking == "off")
  #expect(!cfg.pleFileCache)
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

@Test("strict thinking: a legacy Bool config migrates, unknown values fall back to off")
func strictThinkingMigrates() throws {
  func decode(_ json: String) throws -> SplashConfig {
    try JSONDecoder().decode(SplashConfig.self, from: Data(json.utf8))
  }
  #expect(try decode(#"{"strictThinking":true}"#).strictThinking == "on")
  #expect(try decode(#"{"strictThinking":false}"#).strictThinking == "off")
  #expect(try decode(#"{"strictThinking":"auto"}"#).strictThinking == "auto")
  #expect(try decode(#"{"strictThinking":"yes"}"#).strictThinking == "off")
  #expect(try decode("{}").strictThinking == "off")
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

@Test("gpu share: a hand-edited percent is clamped to 50...100")
func gpuShareClamps() throws {
  func decode(_ json: String) throws -> SplashConfig {
    try JSONDecoder().decode(SplashConfig.self, from: Data(json.utf8))
  }
  #expect(try decode("{}").gpuShare == 100)
  #expect(try decode(#"{"gpuShare":30}"#).gpuShare == 50)
  #expect(try decode(#"{"gpuShare":140}"#).gpuShare == 100)
  #expect(try decode(#"{"gpuShare":85}"#).gpuShare == 85)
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

@Test("an unknown bind scope decodes as loopback, never as exposure")
func bindScopeUnknownIsLoopback() throws {
  let cfg = try JSONDecoder().decode(
    SplashConfig.self, from: Data(#"{"bindScope":"everything"}"#.utf8))
  #expect(cfg.bindScope == "loopback")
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
