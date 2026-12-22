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

@Test("new server flags default off in an older config")
func newServeFlagDefaults() throws {
  let cfg = try JSONDecoder().decode(SplashConfig.self, from: Data("{}".utf8))
  #expect(cfg.strictThinking == "off")
  #expect(!cfg.pleFileCache)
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
