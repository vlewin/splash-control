import Foundation
import Testing

@testable import SplashControl

// bench-report.txt over a synthetic history: a single-config run keeps the
// per-model shape, and a multi-config run groups by (model, config) with the
// hottest-machine check counting measurement points instead of models.

private let presetA = BenchPreset(id: "pa", name: "A", lanes: 2)
private let presetB = BenchPreset(id: "pb", name: "B", lanes: 4, kvFormat: "int8")

private func stamp(_ preset: BenchPreset) -> BenchmarkParamKey {
  BenchmarkParamKey(
    plan: ["alpha", "beta"], longContextK: 32, visionMode: "none",
    kvFormat: "q8_0", maxMemory: "auto", maxCacheDisk: "off",
    powerMode: "balanced", aneEnabled: true, preset: preset)
}

private func row(
  _ model: String, _ promptID: String, order: Int, config: BenchmarkParamKey? = nil
) -> BenchResult {
  BenchResult(
    model: model, promptID: promptID, effort: "low", config: config, order: order,
    metrics: BenchMetrics(outputTps: 100))
}

/// Writes one report to a fresh temp dir and returns its text.
private func reportText(
  _ results: [BenchResult], plan: [String], longContextK: Int,
  aneStates: [String: String] = [:], totalPoints: Int? = nil
) throws -> String {
  let dir = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("benchreport-test-\(UUID().uuidString)")
  defer { try? FileManager.default.removeItem(at: dir) }
  BenchReport.write(
    results, plan: plan, longContextK: longContextK, aneStates: aneStates,
    totalPoints: totalPoints, to: dir)
  return try String(
    contentsOf: dir.appendingPathComponent(BenchReport.filename), encoding: .utf8)
}

/// How many times `needle` occurs in `text`.
private func occurrences(_ text: String, _ needle: String) -> Int {
  text.components(separatedBy: needle).count - 1
}

@Test("single-config report: one block per model, the hottest flag on the last only")
func singleConfigReport() throws {
  let text = try reportText(
    [row("alpha", "instruction", order: 0), row("beta", "instruction", order: 1)],
    plan: ["alpha", "beta"], longContextK: 32)
  // The pre-two-axis shape, unchanged: one context size in the header, one
  // table per model, no config suffix on any block.
  #expect(text.contains("long context 32K, prompts nonced"))
  #expect(occurrences(text, "\n  prompt") == 2)
  #expect(!text.contains("· 32K · ane"))
  // The hottest flag names the last model's block and nothing else.
  #expect(occurrences(text, "ran last (hottest)") == 1)
  #expect(text.contains("beta  mean 100.0 tok/s  ran last (hottest)"))
}

@Test("multi-config report: one block per (model, config), each with its own ANE verdict")
func multiConfigReport() throws {
  let text = try reportText(
    [
      row("alpha", "instruction", order: 0, config: stamp(presetA)),
      row("alpha", "instruction", order: 1, config: stamp(presetB)),
      row("beta", "instruction", order: 2, config: stamp(presetA)),
      row("beta", "instruction", order: 3, config: stamp(presetB)),
    ],
    plan: ["alpha", "beta"], longContextK: 32,
    // Per-point verdicts keyed model|preset id (`aneStateKey`'s multi shape).
    aneStates: [
      "alpha|pa": "split 41%", "alpha|pb": "off",
      "beta|pa": "on", "beta|pb": "stopped",
    ],
    totalPoints: 4)
  // The header names the config set, not one context size.
  #expect(text.contains("2 configs, prompts nonced"))
  #expect(!text.contains("long context 32K"))
  // One block per measurement point, headed model · preset label.
  #expect(occurrences(text, "\n  prompt") == 4)
  #expect(text.contains("alpha · A · 2 lanes  mean 100.0 tok/s  ANE split 41%"))
  #expect(text.contains("alpha · B · 4 lanes · kv int8  mean 100.0 tok/s  ANE off"))
  #expect(text.contains("beta · A · 2 lanes  mean 100.0 tok/s  ANE on"))
  // The hottest check counts points: with 4 points the flag lands on the
  // order-3 block — a plan.count-based check would have looked for order 1
  // and flagged the wrong point (or none).
  #expect(occurrences(text, "ran last (hottest)") == 1)
  #expect(
    text.contains(
      "beta · B · 4 lanes · kv int8  mean 100.0 tok/s  ran last (hottest)  ANE stopped"))
  #expect(text.contains("(last in order ran on the hottest machine)"))
}

@Test("multi-config report: a cancelled run flags no block unless its true last point ran")
func multiConfigReportCancelled() throws {
  // Cancelled after the first point: the run's true last point (order 1)
  // carries no rows, so no block may claim "ran last (hottest)".
  let text = try reportText(
    [row("alpha", "instruction", order: 0, config: stamp(presetA))],
    plan: ["alpha"], longContextK: 32, totalPoints: 2)
  #expect(occurrences(text, "ran last (hottest)") == 0)
  #expect(!text.contains("(last in order ran on the hottest machine)"))
  // The single point that did run still gets its own verdict and config.
  #expect(text.contains("alpha · A · 2 lanes  mean 100.0 tok/s"))
}
