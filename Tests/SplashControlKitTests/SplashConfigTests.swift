import Foundation
import SplashControlKit
import Testing

// Regression guard for the 1.0.0 breaking change: the default port follows
// splash's own default (8000, `splash serve --port`'s fallback) so a vanilla
// server and the app agree, while a saved config keeps the port it chose.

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

@Test("q4_gs32_zpf16 is captured per model, survives a save, and never reaches another target")
func q4ProfileRoundTrip() throws {
  var cfg = SplashConfig()
  cfg.model = "acme/Muse-Glimmer-7B"
  cfg.kvFormat = "q4_gs32_zpf16"
  let muse = ModelProfile.capturing(cfg)
  let decoded = try JSONDecoder().decode(ModelProfile.self, from: JSONEncoder().encode(muse))
  #expect(decoded.kvFormat == "q4_gs32_zpf16")
  cfg.model = "other/model"
  cfg.kvFormat = nil
  #expect(ModelProfile.capturing(cfg).kvFormat == nil)
}

@Test("new server flags default off in an older config")
func newServeFlagDefaults() throws {
  let cfg = try JSONDecoder().decode(SplashConfig.self, from: Data("{}".utf8))
  #expect(cfg.strictThinking == "off")
  #expect(!cfg.pleFileCache)
  #expect(!cfg.expertFileCache)
}

@Test("expert file cache survives a save and load")
func expertFileCacheRoundTrips() throws {
  var cfg = SplashConfig()
  cfg.expertFileCache = true
  let back = try JSONDecoder().decode(SplashConfig.self, from: try JSONEncoder().encode(cfg))
  #expect(back.expertFileCache == true)
  #expect(back == cfg)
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

@Test("an unknown bind scope decodes as loopback, never as exposure")
func bindScopeUnknownIsLoopback() throws {
  let cfg = try JSONDecoder().decode(
    SplashConfig.self, from: Data(#"{"bindScope":"everything"}"#.utf8))
  #expect(cfg.bindScope == "loopback")
}

@Test("lora adapter: stored per model, adopted from the listener argv")
func loraAdapterPerModel() throws {
  let cfg = try JSONDecoder().decode(
    SplashConfig.self,
    from: Data(#"{"profilesByModel":{"m1":{"loraAdapter":"/adapters/one"}}}"#.utf8))
  #expect(cfg.profilesByModel["m1"]?.loraAdapter == "/adapters/one")
  let adopted = ServerArguments.configDescribingServer(
    ["--lora", "/adapters/two", "--model", "m"], base: SplashConfig(), lan: nil)
  #expect(adopted.loraAdapter == "/adapters/two")
  #expect(adopted.extraArgs == nil)
}

@Test("a cached model launched from disk gets --model-dir, gated on the binary")
func buildLaunchArgsModelDir() {
  var cfg = SplashConfig()
  cfg.model = "mlx-community/Inkling-2-Mini-oQ4e-mtp"
  cfg.modelDir = "/models/inkling"
  let args = LaunchArguments.buildLaunchArgs(cfg, supports: ["--model-dir"], lan: nil, log: { _ in })
  #expect(args.contains("--model-dir"))
  #expect(args.contains("/models/inkling"))
  // A binary predating the flag refuses it outright, so it is never passed.
  #expect(!LaunchArguments.buildLaunchArgs(cfg, supports: [], lan: nil, log: { _ in }).contains("--model-dir"))
  cfg.modelDir = nil
  #expect(!LaunchArguments.buildLaunchArgs(cfg, supports: ["--model-dir"], lan: nil, log: { _ in }).contains("--model-dir"))
}

@Test("buildLaunchArgs passes --max-cache-disk for auto, explicit size, and 0")
func buildLaunchArgsMaxCacheDisk() {
  var cfg = SplashConfig()
  cfg.maxCacheDisk = "auto"
  #expect(LaunchArguments.buildLaunchArgs(cfg, lan: nil, log: { _ in }).contains("auto"))

  cfg.maxCacheDisk = "16G"
  #expect(LaunchArguments.buildLaunchArgs(cfg, lan: nil, log: { _ in }).contains("16G"))

  cfg.maxCacheDisk = "0"
  #expect(LaunchArguments.buildLaunchArgs(cfg, lan: nil, log: { _ in }).contains("0"))

  cfg.maxCacheDisk = ""
  #expect(!LaunchArguments.buildLaunchArgs(cfg, lan: nil, log: { _ in }).contains("--max-cache-disk"))
}

// splash 1.4.0: streaming stores (--expert-memory, --ple-memory,
// --sparse-kv-memory), draft verification, and the 1M context ceiling.
@Test("store sizes that splash accepts pass the launcher's sanitizer")
func storeSizesThatSplashAccepts() {
  #expect(LaunchArguments.sanitizedStoreSize("16G", allowOff: true) == "16G")
  #expect(LaunchArguments.sanitizedStoreSize("2.5G", allowOff: true) == "2.5G")
  #expect(LaunchArguments.sanitizedStoreSize("1200M", allowOff: false) == "1200M")
  #expect(LaunchArguments.sanitizedStoreSize("512K", allowOff: false) == "512K")
  #expect(LaunchArguments.sanitizedStoreSize("off", allowOff: true) == "off")
  #expect(LaunchArguments.sanitizedStoreSize("auto", allowOff: true) == nil)
}

@Test("store sizes splash would reject are dropped, not forwarded")
func storeSizesThatSplashRejects() {
  // Each of these is an argparse exit 2: a dead server, not a warning.
  #expect(LaunchArguments.sanitizedStoreSize("16Gx", allowOff: true) == nil)
  #expect(LaunchArguments.sanitizedStoreSize(".5G", allowOff: true) == nil)
  #expect(LaunchArguments.sanitizedStoreSize("0", allowOff: true) == nil)
  #expect(LaunchArguments.sanitizedStoreSize("16 G", allowOff: true) == nil)
  #expect(LaunchArguments.sanitizedStoreSize("off", allowOff: false) == nil)
}

@Test("the 1.4.0 flags are gated on the probed binary like every other one")
func streamingFlagsGate() {
  var cfg = SplashConfig()
  cfg.expertMemory = "16G"
  cfg.verifyRows = "all"
  let supports: Set<String> = ["--expert-memory", "--verify-rows"]
  let args = LaunchArguments.buildLaunchArgs(cfg, supports: supports, lan: nil, log: { _ in })
  #expect(args.contains("--expert-memory"))
  #expect(args.contains("16G"))
  #expect(args.contains("--verify-rows"))
  #expect(!LaunchArguments.buildLaunchArgs(cfg, supports: [], lan: nil, log: { _ in }).contains("--expert-memory"))
  cfg.verifyRows = "turbo"
  #expect(!LaunchArguments.buildLaunchArgs(cfg, supports: supports, lan: nil, log: { _ in }).contains("--verify-rows"))
}

@Test("1.7.x precision and concurrency flags gate and validate safely")
func splash175LaunchFlagsGate() throws {
  var cfg = SplashConfig()
  cfg.weights = "auto"
  cfg.cachedStates = "exact"
  cfg.maxConcurrentRequests = 6

  let supports: Set<String> = ["--weights", "--cached-states", "--max-concurrent-requests"]
  let args = LaunchArguments.buildLaunchArgs(cfg, supports: supports, lan: nil, log: { _ in })
  #expect(args.contains("--weights"))
  #expect(args.contains("auto"))
  #expect(args.contains("--cached-states"))
  #expect(args.contains("exact"))
  #expect(args.contains("--max-concurrent-requests"))
  #expect(args.contains("6"))

  let unsupported = LaunchArguments.buildLaunchArgs(cfg, supports: [], lan: nil, log: { _ in })
  #expect(!unsupported.contains("--weights"))
  #expect(!unsupported.contains("--cached-states"))
  #expect(!unsupported.contains("--max-concurrent-requests"))

  cfg.weights = "int4"
  cfg.cachedStates = "fp16"
  cfg.maxConcurrentRequests = 9
  let rejected = LaunchArguments.buildLaunchArgs(cfg, supports: supports, lan: nil, log: { _ in })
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
  let args = LaunchArguments.buildLaunchArgs(cfg, lan: nil, log: { _ in })
  let pairs = zip(args, args.dropFirst()).filter { $0.0 == "--allowed-host" }.map(\.1)
  #expect(pairs == ["localhost", "host.docker.internal", "Macbook.local"])
}

@Test("NVFP4 reaches argv only for Qwen4 on a binary that advertises it")
func nvfp4ArgGate() {
  var cfg = SplashConfig()
  cfg.model = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"
  cfg.kvFormat = "nvfp4"
  #expect(LaunchArguments.buildLaunchArgs(cfg, supportsNVFP4: true, lan: nil, log: { _ in }).contains("nvfp4"))
  #expect(!LaunchArguments.buildLaunchArgs(cfg, lan: nil, log: { _ in }).contains("nvfp4"))
  cfg.model = "other/model"
  #expect(!LaunchArguments.buildLaunchArgs(cfg, supportsNVFP4: true, lan: nil, log: { _ in }).contains("nvfp4"))
}

@Test("q4_gs32_zpf16 reaches argv only for Muse Glimmer on a binary that advertises it")
func q4ArgGate() {
  var cfg = SplashConfig()
  cfg.model = "acme/Muse-Glimmer-7B"
  cfg.kvFormat = "q4_gs32_zpf16"
  // Muse Glimmer on a binary that lists the value: it reaches argv.
  #expect(LaunchArguments.buildLaunchArgs(cfg, supportsQ4KV: true, lan: nil, log: { _ in }).contains("q4_gs32_zpf16"))
  // Not without the binary's support.
  #expect(!LaunchArguments.buildLaunchArgs(cfg, lan: nil, log: { _ in }).contains("q4_gs32_zpf16"))
  // Not for a target outside the family.
  cfg.model = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"
  #expect(!LaunchArguments.buildLaunchArgs(cfg, supportsQ4KV: true, lan: nil, log: { _ in }).contains("q4_gs32_zpf16"))
  // And nvfp4 stays Qwen4-only: it never reaches a Muse Glimmer target.
  cfg.kvFormat = "nvfp4"
  cfg.model = "acme/Muse-Glimmer-7B"
  #expect(!LaunchArguments.buildLaunchArgs(cfg, supportsNVFP4: true, lan: nil, log: { _ in }).contains("nvfp4"))
}

@Test("the KV menu shows int8 for a stored 4-bit value the target does not carry")
func displayedKVFormatThreeStates() {
  let muse = "acme/Muse-Glimmer-7B"
  let qwen4 = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"
  // None stored: the int8 default.
  #expect(SplashConfig.displayedKVFormat(nil, model: muse, supportsNVFP4: false, supportsQ4KV: true) == "int8")
  // Selected in list: the stored value stands when the target carries it.
  #expect(SplashConfig.displayedKVFormat("bf16", model: muse, supportsNVFP4: false, supportsQ4KV: true) == "bf16")
  #expect(SplashConfig.displayedKVFormat("q4_gs32_zpf16", model: muse, supportsNVFP4: false, supportsQ4KV: true) == "q4_gs32_zpf16")
  #expect(SplashConfig.displayedKVFormat("nvfp4", model: qwen4, supportsNVFP4: true, supportsQ4KV: false) == "nvfp4")
  // Selected but not offered: reads as int8.
  #expect(SplashConfig.displayedKVFormat("q4_gs32_zpf16", model: qwen4, supportsNVFP4: false, supportsQ4KV: true) == "int8")
  #expect(SplashConfig.displayedKVFormat("q4_gs32_zpf16", model: muse, supportsNVFP4: false, supportsQ4KV: false) == "int8")
  #expect(SplashConfig.displayedKVFormat("nvfp4", model: muse, supportsNVFP4: true, supportsQ4KV: false) == "int8")
}

@Test("strict thinking, PLE and expert file cache are gated on the binary's flags")
func newServeFlagGates() {
  var cfg = SplashConfig()
  cfg.strictThinking = "on"
  cfg.pleFileCache = true
  cfg.expertFileCache = true
  let plain = LaunchArguments.buildLaunchArgs(cfg, lan: nil, log: { _ in })
  #expect(!plain.contains("--strict-thinking"))
  #expect(!plain.contains("--ple-file-cache"))
  #expect(!plain.contains("--expert-file-cache"))
  let gated = LaunchArguments.buildLaunchArgs(
    cfg, supports: ["--strict-thinking", "--ple-file-cache", "--expert-file-cache"],
    lan: nil, log: { _ in })
  #expect(gated.contains("--strict-thinking"))
  #expect(gated.contains("--ple-file-cache"))
  #expect(gated.contains("--expert-file-cache"))
  #expect(gated.contains("on"))
}

@Test("strict thinking: off emits nothing, on emits the bare flag, auto needs 1.8.1")
func strictThinkingModes() {
  var cfg = SplashConfig()
  #expect(!LaunchArguments.buildLaunchArgs(cfg, supports: ["--strict-thinking"], lan: nil, log: { _ in }).contains("--strict-thinking"))
  cfg.strictThinking = "on"
  let on = LaunchArguments.buildLaunchArgs(cfg, supports: ["--strict-thinking"], lan: nil, log: { _ in })
  #expect(on.contains("--strict-thinking"))
  #expect(!on.contains("auto"))
  cfg.strictThinking = "auto"
  let legacy = LaunchArguments.buildLaunchArgs(cfg, supports: ["--strict-thinking"], lan: nil, log: { _ in })
  #expect(!legacy.contains("--strict-thinking"))
  let modern = LaunchArguments.buildLaunchArgs(
    cfg, supports: ["--strict-thinking"], supportsStrictThinkingModes: true, lan: nil, log: { _ in })
  #expect(modern.contains("--strict-thinking"))
  #expect(modern.contains("auto"))
}

@Test("gpu share: 100 emits nothing, 80 emits the flag only when the binary advertises it")
func gpuShareEmission() {
  var cfg = SplashConfig()
  #expect(cfg.gpuShare == 100)
  #expect(!LaunchArguments.buildLaunchArgs(cfg, supports: ["--gpu-share"], lan: nil, log: { _ in }).contains("--gpu-share"))
  cfg.gpuShare = 80
  #expect(!LaunchArguments.buildLaunchArgs(cfg, supports: [], lan: nil, log: { _ in }).contains("--gpu-share"))
  let args = LaunchArguments.buildLaunchArgs(cfg, supports: ["--gpu-share"], lan: nil, log: { _ in })
  #expect(args.contains("--gpu-share"))
  #expect(args.contains("80"))
}

@Test("lora adapter: only an existing folder, only on a binary that advertises the flag")
func loraAdapterGating() {
  var cfg = SplashConfig()
  #expect(!LaunchArguments.buildLaunchArgs(cfg, supports: ["--lora"], lan: nil, log: { _ in }).contains("--lora"))
  cfg.loraAdapter = "/nope/does-not-exist"
  #expect(!LaunchArguments.buildLaunchArgs(cfg, supports: ["--lora"], lan: nil, log: { _ in }).contains("--lora"))
  let dir = FileManager.default.temporaryDirectory.path
  cfg.loraAdapter = dir
  #expect(!LaunchArguments.buildLaunchArgs(cfg, supports: [], lan: nil, log: { _ in }).contains("--lora"))
  let args = LaunchArguments.buildLaunchArgs(cfg, supports: ["--lora"], lan: nil, log: { _ in })
  #expect(args.contains("--lora"))
  #expect(args.contains(dir))
  // Exactly once: a duplicated flag reaches strict parse_args twice.
  #expect(args.filter { $0 == "--lora" }.count == 1)
}

@Test("bind host: loopback passes nothing, all is 0.0.0.0, lan needs a live address")
func bindHostResolves() {
  #expect(LaunchArguments.bindHost("loopback", custom: nil, lan: "10.1.2.3") == nil)
  #expect(LaunchArguments.bindHost("all", custom: nil, lan: nil) == "0.0.0.0")
  #expect(LaunchArguments.bindHost("lan", custom: nil, lan: "10.1.2.3") == "10.1.2.3")
  // A stale lease must not become an exit-2 startup failure: no address, no flag.
  #expect(LaunchArguments.bindHost("lan", custom: nil, lan: nil) == nil)
  #expect(LaunchArguments.bindHost("custom", custom: "192.0.2.9", lan: nil) == "192.0.2.9")
  #expect(LaunchArguments.bindHost("custom", custom: "  ", lan: nil) == nil)
  #expect(LaunchArguments.bindHost("nonsense", custom: nil, lan: nil) == nil)
}

@Test("bind scope: all emits --host only when advertised, and adoption reads it back")
func bindScopeEmissionAndAdoption() {
  var cfg = SplashConfig()
  #expect(cfg.bindScope == "loopback")
  #expect(!LaunchArguments.buildLaunchArgs(cfg, supports: ["--host"], lan: nil, log: { _ in }).contains("--host"))
  cfg.bindScope = "all"
  #expect(!LaunchArguments.buildLaunchArgs(cfg, supports: [], lan: nil, log: { _ in }).contains("--host"))
  // No key is a warning, not a refusal: exposure is the user's call.
  let args = LaunchArguments.buildLaunchArgs(cfg, supports: ["--host"], lan: nil, log: { _ in })
  #expect(args.contains("--host"))
  #expect(args.contains("0.0.0.0"))
  let base = SplashConfig()
  #expect(
    ServerArguments.configDescribingServer(["--host", "0.0.0.0", "--model", "m"], base: base, lan: nil)
      .bindScope == "all")
  #expect(
    ServerArguments.configDescribingServer(["--model", "m"], base: base, lan: nil).bindScope == "loopback")
  let adopted = ServerArguments.configDescribingServer(
    ["--host", "192.0.2.9", "--model", "m"], base: base, lan: nil)
  #expect(adopted.bindScope == "custom")
  #expect(adopted.bindHost == "192.0.2.9")
}

@Test("autoRecover: missing key defaults on, saved value round-trips")
func autoRecoverDecodes() throws {
  func decode(_ json: String) throws -> SplashConfig {
    try JSONDecoder().decode(SplashConfig.self, from: Data(json.utf8))
  }
  #expect(try decode("{}").autoRecover == true)
  #expect(try decode(#"{"autoRecover":false}"#).autoRecover == false)
  #expect(try decode(#"{"autoRecover":true}"#).autoRecover == true)
  var cfg = SplashConfig()
  cfg.autoRecover = false
  let saved = try JSONEncoder().encode(cfg)
  #expect(try JSONDecoder().decode(SplashConfig.self, from: saved).autoRecover == false)
}
