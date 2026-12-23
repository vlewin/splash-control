import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

// Two-axis plan: the ordered measurement points of a per-model variant run,
// the stamping rule that keeps single-preset runs byte-identical with the
// pre-preset shape, the "Re-run with…" pre-fill mapping, and the Baseline
// point's summary wording.

private let presetA = BenchPreset(id: "pa", name: "kv int8", kvFormat: "int8")
private let presetB = BenchPreset(
  id: "pb", name: "loop on", loopAdapterEnabled: true, loopAdapter: "OWNER/REPO:mlx/default_t3")

// Loop is Qwen4-only, so the loop variant needs a Qwen4-family model.
private let qwen4 = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"

private func point(_ model: String, _ config: BenchPreset) -> BenchPoint {
  BenchPoint(model: model, config: config)
}

@Test("points: each model's Baseline comes first, then its variants, models in order")
func pointsBaselineFirst() {
  let built = BenchmarkEngine.points(
    modelPlan: [("m1", [presetA]), (qwen4, [presetA, presetB])])
  #expect(
    built.points
      == [
        point("m1", .defaultPreset), point("m1", presetA),
        point(qwen4, .defaultPreset), point(qwen4, presetA), point(qwen4, presetB),
      ])
  #expect(built.rejected.isEmpty)
}

@Test("points: a variant duplicating the Baseline is not measured twice")
func pointsDedupeDefault() {
  let built = BenchmarkEngine.points(modelPlan: [("m1", [.defaultPreset, presetA])])
  #expect(built.points == [point("m1", .defaultPreset), point("m1", presetA)])
  #expect(built.rejected.isEmpty)
}

@Test("points: a variant the model cannot honour is rejected, never a crash")
func pointsRejectUnsupported() {
  // Qwen4-only knobs on a foreign model; ANE knob on a non-Qwen3.8-27B.
  let nvfp4 = BenchPreset(id: "pv", name: "kv nvfp4", kvFormat: "nvfp4")
  let ane = BenchPreset(id: "pan", name: "ane off", aneEnabled: false)
  let built = BenchmarkEngine.points(
    modelPlan: [
      ("llama", [presetA, presetB, nvfp4, ane]),
      ("mlx-community/Qwen4-35B-A3B", [presetB, ane]),
      ("mlx-community/Qwen3.8-27B-4bit", [ane]),
    ])
  // llama keeps kv (universal); loop/nvfp4/ane drop out. The Qwen4 target
  // honours the loop variant but has no ANE knob; the 27B honours ANE.
  #expect(
    built.points
      == [
        point("llama", .defaultPreset), point("llama", presetA),
        point("mlx-community/Qwen4-35B-A3B", .defaultPreset),
        point("mlx-community/Qwen4-35B-A3B", presetB),
        point("mlx-community/Qwen3.8-27B-4bit", .defaultPreset),
        point("mlx-community/Qwen3.8-27B-4bit", ane),
      ])
  // The rejections come back beside the points, with the model they were
  // built for — a dropped point, not a failed run.
  #expect(
    built.rejected.map { "\($0.model)|\($0.preset.id)" }
      == ["llama|pb", "llama|pv", "llama|pan", "mlx-community/Qwen4-35B-A3B|pan"])
}

@Test("single-config runs stamp no config, multi-config runs stamp every row")
func stampingRule() {
  #expect(BenchmarkEngine.stampsConfigs(configCount: 1) == false)
  #expect(BenchmarkEngine.stampsConfigs(configCount: 2) == true)
}

// MARK: - Baseline summary

private var summaryConfig: SplashConfig {
  var config = SplashConfig()
  config.loopAdapterEnabled = false
  config.kvFormat = "int8"
  return config
}

@Test("baselineSummary: the current settings in the preset summary's wording")
func baselineSummaryDerives() {
  // Qwen4: loop in, ANE out — the model has no ANE knob.
  #expect(
    BenchmarkEngine.baselineSummary(
      for: "mlx-community/Looped-Qwen4-35B-A3B-4bit", config: summaryConfig)
      == "loop off · kv int8")
  // Qwen3.8-27B: no loop knob, ANE in — "ane on" while the config disables
  // nothing, "ane off" once it does.
  var config = summaryConfig
  #expect(
    BenchmarkEngine.baselineSummary(for: "mlx-community/Qwen3.8-27B-4bit", config: config)
      == "kv int8 · ane on")
  config.disableAne = true
  #expect(
    BenchmarkEngine.baselineSummary(for: "mlx-community/Qwen3.8-27B-4bit", config: config)
      == "kv int8 · ane off")
  // A foreign model: only the universal knobs; unset ones read the server
  // default — kv int8 — because that is what it runs with.
  config.kvFormat = nil
  #expect(BenchmarkEngine.baselineSummary(for: "Inkling-small", config: config) == "kv int8")
}

@Test("baselineSummary: the per-model profile speaks for the model")
func baselineSummaryProfileWins() {
  var config = summaryConfig
  var profile = ModelProfile()
  profile.kvFormat = "nvfp4"
  profile.loopAdapterEnabled = true
  profile.loopAdapter = "mlx/default_t3"
  config.profilesByModel["mlx-community/Looped-Qwen4-35B-A3B-4bit"] = profile
  #expect(
    BenchmarkEngine.baselineSummary(
      for: "mlx-community/Looped-Qwen4-35B-A3B-4bit", config: config)
      == "loop on · t3 · kv nvfp4")
  // The profile of one model never leaks into another row's summary.
  #expect(
    BenchmarkEngine.baselineSummary(for: "mlx-community/Qwen3.6-35B-A3B-4bit", config: config)
      == "kv int8")
}

@Test("baselineSummary: a global nvfp4 never leaks to a model that does not carry it")
func baselineSummaryNoNvfp4Leak() {
  var config = summaryConfig
  config.kvFormat = "nvfp4"
  // Qwen3.6 and the Qwen3.8 Flash carry no nvfp4: the server default reads.
  #expect(
    BenchmarkEngine.baselineSummary(for: "mlx-community/Qwen3.6-35B-A3B-4bit", config: config)
      == "kv int8")
  #expect(
    BenchmarkEngine.baselineSummary(
      for: "ISTA-DASLab/Qwen3.8-Flash-Next-GSQ-RCO-GGUF:Q2_0", config: config)
      == "kv int8")
  // The Qwen4 target carries it, so its own row reads nvfp4.
  #expect(BenchmarkEngine.baselineSummary(for: qwen4, config: config) == "loop off · kv nvfp4")
}

@Test("baselineSummary: a global q4 never leaks to a model that does not carry it")
func baselineSummaryNoQ4Leak() {
  var config = summaryConfig
  config.kvFormat = "q4_gs32_zpf16"
  // A non-Muse model carries no q4: the server default reads.
  #expect(
    BenchmarkEngine.baselineSummary(for: "mlx-community/Qwen3.6-35B-A3B-4bit", config: config)
      == "kv int8")
  // The Muse Glimmer target carries it, so its own row reads q4.
  #expect(
    BenchmarkEngine.baselineSummary(for: "acme/Muse-Glimmer-7B", config: config)
      == "kv q4_gs32_zpf16")
}

@Test("baselineSummary: unset settings read the server defaults")
func baselineSummaryServerDefaults() {
  let config = SplashConfig()
  #expect(
    BenchmarkEngine.baselineSummary(for: "mlx-community/Qwen3.8-27B-4bit", config: config)
      == "kv int8 · ane on")
  #expect(
    BenchmarkEngine.baselineSummary(for: qwen4, config: config)
      == "loop off · kv int8")
}

// MARK: - "Re-run with…" pre-fill mapping

private func storedRun(
  results: [BenchResult], plan: [String] = ["m1", "m2"], longContextK: Int = 32,
  params: BenchmarkParamKey? = nil
) -> BenchHistory {
  BenchHistory(
    finishedAt: Date(timeIntervalSinceReferenceDate: 100), plan: plan,
    longContextK: longContextK, results: results, prompts: [:], params: params)
}

private func stamp(_ preset: BenchPreset) -> BenchmarkParamKey {
  BenchmarkParamKey(
    plan: ["m1", "m2"], longContextK: 32, visionMode: "none",
    kvFormat: "q8_0", maxMemory: "auto", maxCacheDisk: "off",
    powerMode: "balanced", aneEnabled: true, preset: preset)
}

private func stampedRow(_ model: String, _ preset: BenchPreset, order: Int) -> BenchResult {
  BenchResult(
    model: model, promptID: "instruction", effort: "low",
    config: stamp(preset), order: order, metrics: BenchMetrics())
}

@Test("rerunSetup: a multi-config run restores its models and the full preset set")
func rerunSetupRestoresMultiConfig() {
  let run = storedRun(
    results: [
      stampedRow("m1", presetA, order: 0), stampedRow("m1", presetB, order: 1),
      stampedRow("m2", presetA, order: 2), stampedRow("m2", presetB, order: 3),
    ])
  let setup = BenchmarkEngine.rerunSetup(from: run, presetsAvailable: [])
  #expect(setup.models == ["m1", "m2"])
  // The stamps carry the presets as measured — the store is not consulted.
  #expect(setup.presets == [presetA, presetB])
}

@Test("rerunSetup: repeated preset stamps dedupe, in first-appearance order")
func rerunSetupDedupesConfigs() {
  let run = storedRun(
    results: [
      stampedRow("m1", presetB, order: 0), stampedRow("m1", presetA, order: 1),
      stampedRow("m2", presetB, order: 2),
    ])
  #expect(BenchmarkEngine.rerunSetup(from: run, presetsAvailable: []).presets == [presetB, presetA])
}

@Test("rerunSetup: an unstamped run resolves its preset ids against the store")
func rerunSetupResolvesIds() {
  var params = stamp(BenchPreset.defaultPreset)
  params.configIds = ["pa", "gone"]
  let bare = BenchResult(
    model: "m1", promptID: "instruction", effort: "low", order: 0,
    metrics: BenchMetrics())
  let run = storedRun(results: [bare], params: params)
  let setup = BenchmarkEngine.rerunSetup(from: run, presetsAvailable: [presetA])
  // "gone" is no longer in the store: it drops out, and the run keeps the
  // presets that still resolve rather than measuring one that cannot.
  #expect(setup.presets == [presetA])
}

@Test("rerunSetup: a legacy run without params falls back to the Default preset")
func rerunSetupLegacyRun() {
  let run = storedRun(results: [], longContextK: 128, params: nil)
  let setup = BenchmarkEngine.rerunSetup(from: run, presetsAvailable: [presetA])
  #expect(setup.models == ["m1", "m2"])
  #expect(setup.presets == [BenchPreset.defaultPreset])
}

@Test("mismatch banner: names both models, live, with ? for an unreported server model")
func mismatchBannerText() {
  #expect(
    BenchmarkEngine.mismatchText(configured: "org/Model-B-4bit", serving: "org/Model-A-8bit")
      == "Config says Model B 4bit but the server is running Model A 8bit — use Hard Restart in the menu first.")
  #expect(
    BenchmarkEngine.mismatchText(configured: "org/Model-B", serving: nil)
      == "Config says Model B but the server is running ? — use Hard Restart in the menu first.")
}
