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

@Test("disk tier: unset is Auto and enabled; 0, off and empty disable it")
func diskTierEnabledTreatsNilAsAuto() {
  #expect(SettingsValidator.diskTierEnabled(nil))
  #expect(SettingsValidator.diskTierEnabled("auto"))
  #expect(SettingsValidator.diskTierEnabled("48G"))
  #expect(!SettingsValidator.diskTierEnabled("0"))
  #expect(!SettingsValidator.diskTierEnabled("off"))
  #expect(!SettingsValidator.diskTierEnabled(""))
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
