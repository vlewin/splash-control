import Foundation
import Testing

@testable import SplashControl

// Two-axis plan: the ordered measurement points of a models × configs run,
// and the stamping rule that keeps single-config runs byte-identical with
// the pre-two-axis shape.

private let cfg32 = BenchConfig(longContextK: 32, aneEnabled: true)
private let cfg64 = BenchConfig(longContextK: 64, aneEnabled: false)

private func point(_ model: String, _ config: BenchConfig) -> BenchPoint {
  BenchPoint(model: model, config: config)
}

@Test("points: 1 × 1 is the single point, in the given order")
func pointsOneByOne() {
  #expect(BenchmarkEngine.points(models: ["m1"], configs: [cfg32]) == [point("m1", cfg32)])
}

@Test("points: 2 × 1 keeps the model order, one point per model")
func pointsTwoByOne() {
  #expect(
    BenchmarkEngine.points(models: ["m1", "m2"], configs: [cfg32])
      == [point("m1", cfg32), point("m2", cfg32)])
}

@Test("points: 1 × 2 keeps the config order, one point per config")
func pointsOneByTwo() {
  #expect(
    BenchmarkEngine.points(models: ["m1"], configs: [cfg32, cfg64])
      == [point("m1", cfg32), point("m1", cfg64)])
}

@Test("points: 2 × 2 is model-major — every config of a model back to back")
func pointsTwoByTwo() {
  // Model-major moves the config axis inside one model's block: a config
  // comparison measures nearest thermal neighbours, and the model axis keeps
  // `plan`'s order — the model in service last, so the run ends on it.
  #expect(
    BenchmarkEngine.points(models: ["m1", "m2"], configs: [cfg32, cfg64])
      == [point("m1", cfg32), point("m1", cfg64), point("m2", cfg32), point("m2", cfg64)])
}

@Test("single-config runs stamp no config, multi-config runs stamp every row")
func stampingRule() {
  #expect(BenchmarkEngine.stampsConfigs(configCount: 1) == false)
  #expect(BenchmarkEngine.stampsConfigs(configCount: 2) == true)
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

private func stamp(_ config: BenchConfig) -> BenchmarkParamKey {
  BenchmarkParamKey(
    plan: ["m1", "m2"], longContextK: config.longContextK, visionMode: "none",
    kvFormat: "q8_0", maxMemory: "auto", maxCacheDisk: "off",
    powerMode: "balanced", aneEnabled: config.aneEnabled)
}

private func stampedRow(_ model: String, _ config: BenchConfig, order: Int) -> BenchResult {
  BenchResult(
    model: model, promptID: "instruction", effort: "low",
    config: stamp(config), order: order, metrics: BenchMetrics())
}

@Test("rerunSetup: a multi-config run restores its models and the full config set")
func rerunSetupRestoresMultiConfig() {
  let c32 = BenchConfig(longContextK: 32, aneEnabled: true)
  let c64 = BenchConfig(longContextK: 64, aneEnabled: false)
  let run = storedRun(
    results: [
      stampedRow("m1", c32, order: 0), stampedRow("m1", c64, order: 1),
      stampedRow("m2", c32, order: 2), stampedRow("m2", c64, order: 3),
    ])
  let setup = BenchmarkEngine.rerunSetup(from: run)
  #expect(setup.models == ["m1", "m2"])
  #expect(setup.configs == [c32, c64])
}

@Test("rerunSetup: repeated config stamps dedupe, in first-appearance order")
func rerunSetupDedupesConfigs() {
  let c32 = BenchConfig(longContextK: 32, aneEnabled: true)
  let c64 = BenchConfig(longContextK: 64, aneEnabled: true)
  let run = storedRun(
    results: [
      stampedRow("m1", c64, order: 0), stampedRow("m1", c32, order: 1),
      stampedRow("m2", c64, order: 2),
    ])
  #expect(BenchmarkEngine.rerunSetup(from: run).configs == [c64, c32])
}

@Test("rerunSetup: a single-config run restores one config from the run's params")
func rerunSetupSingleConfig() {
  let bare = BenchResult(
    model: "m1", promptID: "instruction", effort: "low", order: 0,
    metrics: BenchMetrics())
  let run = storedRun(
    results: [bare], longContextK: 64,
    params: stamp(BenchConfig(longContextK: 64, aneEnabled: false)))
  let setup = BenchmarkEngine.rerunSetup(from: run)
  #expect(setup.models == ["m1", "m2"])
  #expect(setup.configs == [BenchConfig(longContextK: 64, aneEnabled: false)])
}

@Test("rerunSetup: a legacy run without params falls back to the run's own fields")
func rerunSetupLegacyRun() {
  let run = storedRun(results: [], longContextK: 128, params: nil)
  let setup = BenchmarkEngine.rerunSetup(from: run)
  #expect(setup.models == ["m1", "m2"])
  // No recorded ANE intent anywhere: the picker's default, "on".
  #expect(setup.configs == [BenchConfig(longContextK: 128, aneEnabled: true)])
}