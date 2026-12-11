import Foundation
import Testing

@testable import SplashControl

// Baseline comparison — the pure half of the results comparison: the
// measurement-point grouping, the held/changed labels of a two-axis run, the
// baseline matching rules, and the delta math with its direction-aware tone
// decision. The views only render what these decide.

private func key(
  _ longContextK: Int, aneEnabled: Bool? = true, plan: [String] = ["m1"]
) -> BenchmarkParamKey {
  BenchmarkParamKey(
    plan: plan, longContextK: longContextK, visionMode: "none",
    kvFormat: "q8_0", maxMemory: "auto", maxCacheDisk: "off",
    powerMode: "balanced", aneEnabled: aneEnabled)
}

private func row(
  _ model: String, _ promptID: String, order: Int = 0,
  config: BenchmarkParamKey? = nil,
  outputTps: Double? = nil, promptTps: Double? = nil,
  ttft: Double? = nil, memoryGiB: Double? = nil,
  skipped: String? = nil, error: String? = nil
) -> BenchResult {
  BenchResult(
    model: model, promptID: promptID, effort: "low",
    config: config, order: order,
    metrics: BenchMetrics(
      ttft: ttft, promptTps: promptTps, outputTps: outputTps,
      skipped: skipped, error: error, memoryGiB: memoryGiB))
}

private func run(_ results: [BenchResult], at seconds: TimeInterval = 100) -> BenchHistory {
  BenchHistory(
    finishedAt: Date(timeIntervalSinceReferenceDate: seconds),
    plan: ["m1"], longContextK: 32, results: results, prompts: [:], params: nil)
}

// MARK: - Point grouping

@Test("pointBlocks: contiguous rows of one point form one block, in run order")
func pointBlocksGroupContiguousRows() {
  let c1 = key(32)
  let c2 = key(64)
  let results = [
    row("m1", "instruction", order: 0, config: c1, outputTps: 231),
    row("m1", "reasoning", order: 0, config: c1, outputTps: 220),
    row("m1", "instruction", order: 1, config: c2, outputTps: 178),
    row("m1", "reasoning", order: 1, config: c2, outputTps: 170),
  ]
  let blocks = BenchCompare.pointBlocks(results)
  #expect(blocks.count == 2)
  #expect(blocks[0].order == 0)
  #expect(blocks[0].model == "m1")
  #expect(blocks[0].config == c1)
  #expect(blocks[0].rows.count == 2)
  #expect(blocks[1].order == 1)
  #expect(blocks[1].config == c2)
  #expect(blocks[1].rows.map(\.promptID) == ["instruction", "reasoning"])
}

@Test("pointBlocks: an empty run has no blocks")
func pointBlocksEmptyRun() {
  #expect(BenchCompare.pointBlocks([]).isEmpty)
}

@Test("pointScenarioIDs: shared scenarios plus the point's own long-context id")
func pointScenarioIdsFilter() {
  // A 32K + 64K run issues both long-context ids; one point only covers its
  // own, so the run-wide set must not be the point's completeness bar.
  let issued = ["instruction", "reasoning", "code_gen", "long_ctx_32k", "long_ctx_64k", "vision"]
  #expect(
    BenchCompare.pointScenarioIDs(runScenarioIDs: issued, longContextK: 32)
      == ["instruction", "reasoning", "code_gen", "long_ctx_32k", "vision"])
  #expect(
    BenchCompare.pointScenarioIDs(runScenarioIDs: issued, longContextK: 64)
      == ["instruction", "reasoning", "code_gen", "long_ctx_64k", "vision"])
  // A single-config run's set is the whole issued set.
  #expect(
    BenchCompare.pointScenarioIDs(
      runScenarioIDs: ["instruction", "long_ctx_32k"], longContextK: 32)
      == ["instruction", "long_ctx_32k"])
}

// MARK: - Held / changed labels

@Test("held/changed: the baseline config holds everything, changes nothing")
func configChangeLabelsBaseline() {
  let base = BenchConfig(longContextK: 32, aneEnabled: true)
  let labels = BenchCompare.configChangeLabels(base: base, to: base)
  #expect(labels.held == "32K · ane on")
  #expect(labels.changed == "")
}

@Test("held/changed: each knob is held or changed on its own")
func configChangeLabelsPerKnob() {
  let base = BenchConfig(longContextK: 32, aneEnabled: true)
  // Only the long-context size moved.
  let ctx = BenchCompare.configChangeLabels(
    base: base, to: BenchConfig(longContextK: 64, aneEnabled: true))
  #expect(ctx.held == "ane on")
  #expect(ctx.changed == "64K")
  // Only the ANE state moved.
  let ane = BenchCompare.configChangeLabels(
    base: base, to: BenchConfig(longContextK: 32, aneEnabled: false))
  #expect(ane.held == "32K")
  #expect(ane.changed == "ane off")
  // Both moved.
  let both = BenchCompare.configChangeLabels(
    base: base, to: BenchConfig(longContextK: 256, aneEnabled: false))
  #expect(both.held == "")
  #expect(both.changed == "256K · ane off")
}

// MARK: - Baseline matching

@Test("baselineMatch: same model and scenario match; different model or scenario do not")
func baselineMatchIdentity() {
  let baseline = run([row("m1", "instruction"), row("m2", "instruction")])
  #expect(BenchCompare.baselineMatch(for: row("m1", "instruction"), in: baseline)?.model == "m1")
  #expect(BenchCompare.baselineMatch(for: row("m3", "instruction"), in: baseline) == nil)
  #expect(BenchCompare.baselineMatch(for: row("m1", "reasoning"), in: baseline) == nil)
}

@Test("baselineMatch: configs must agree when both sides carry one")
func baselineMatchConfigRules() {
  let a32 = key(32)
  let a64 = key(64)
  let a32Off = key(32, aneEnabled: false)

  // Both carry a config: the measured knobs must match.
  let baseline = run([row("m1", "instruction", config: a32), row("m1", "code_gen", config: a64)])
  #expect(
    BenchCompare.baselineMatch(for: row("m1", "instruction", config: a32), in: baseline)
      != nil)
  #expect(
    BenchCompare.baselineMatch(for: row("m1", "instruction", config: a64), in: baseline) == nil)
  #expect(
    BenchCompare.baselineMatch(for: row("m1", "instruction", config: a32Off), in: baseline)
      == nil)

  // One side carries no config — a pre-two-axis row that cannot know the
  // knobs: it matches on model + scenario alone rather than being refused.
  let bare = run([row("m1", "instruction")])
  #expect(
    BenchCompare.baselineMatch(for: row("m1", "instruction", config: a32), in: bare) != nil)
  #expect(
    BenchCompare.baselineMatch(for: row("m1", "instruction"), in: run([row("m1", "instruction", config: a32)]))
      != nil)
}

@Test("baselineMatch: no rows at all match nothing")
func baselineMatchMissingRows() {
  let baseline = run([])
  #expect(BenchCompare.baselineMatch(for: row("m1", "instruction"), in: baseline) == nil)
}

// MARK: - Delta math

@Test("delta: shown minus baseline, with the percent of the baseline")
func deltaMath() {
  let d = BenchCompare.delta(shown: 178, baseline: 231)
  #expect(d?.absolute == -53)
  #expect(d?.percent == -53.0 / 231.0 * 100)
}

@Test("delta: a missing value on either side leaves nothing to compare")
func deltaNilHandling() {
  // Skipped, errored or unmeasured rows carry nil metrics.
  #expect(BenchCompare.delta(shown: nil, baseline: 231) == nil)
  #expect(BenchCompare.delta(shown: 178, baseline: nil) == nil)
  #expect(BenchCompare.delta(shown: nil, baseline: nil) == nil)
  let skipped = row("m1", "vision", skipped: "no image chosen")
  #expect(BenchCompare.delta(shown: skipped.metrics.outputTps, baseline: 231) == nil)
}

@Test("delta: a zero baseline has no percent, but still has an absolute")
func deltaZeroBaseline() {
  let d = BenchCompare.delta(shown: 5, baseline: 0)
  #expect(d?.absolute == 5)
  #expect(d?.percent == nil)
  // Zero over zero is flat, not a division by zero.
  let flat = BenchCompare.delta(shown: 0, baseline: 0)
  #expect(flat?.absolute == 0)
}

@Test("tone: direction decides better or worse — decode/prefill up, TTFT/memory down")
func toneDirectionRules() {
  let up = BenchCompare.Delta(absolute: 20, percent: 10)
  let down = BenchCompare.Delta(absolute: -20, percent: -10)
  // Higher is better: up is better, down is worse.
  #expect(BenchCompare.tone(of: up, direction: .higherIsBetter) == .better)
  #expect(BenchCompare.tone(of: down, direction: .higherIsBetter) == .worse)
  // Lower is better: the verdict flips.
  #expect(BenchCompare.tone(of: down, direction: .lowerIsBetter) == .better)
  #expect(BenchCompare.tone(of: up, direction: .lowerIsBetter) == .worse)
}

@Test("tone: within one percent reads flat, however the direction runs")
func toneFlatBand() {
  #expect(BenchCompare.tone(of: .init(absolute: 1, percent: 0.4), direction: .higherIsBetter) == .flat)
  #expect(BenchCompare.tone(of: .init(absolute: -1, percent: -0.5), direction: .lowerIsBetter) == .flat)
  // Exactly one percent is still flat; just past it is a verdict.
  #expect(BenchCompare.tone(of: .init(absolute: 2, percent: 1), direction: .higherIsBetter) == .flat)
  #expect(BenchCompare.tone(of: .init(absolute: 3, percent: 1.5), direction: .higherIsBetter) == .better)
  // A zero absolute is flat even without a percent to judge.
  #expect(BenchCompare.tone(of: .init(absolute: 0, percent: nil), direction: .lowerIsBetter) == .flat)
  // A zero baseline has no percent band: the sign of the absolute decides.
  #expect(BenchCompare.tone(of: .init(absolute: 5, percent: nil), direction: .higherIsBetter) == .better)
  #expect(BenchCompare.tone(of: .init(absolute: -5, percent: nil), direction: .higherIsBetter) == .worse)
}

// MARK: - Point completeness

@Test("pointBlockComplete: full coverage completes; the in-flight point and shortfalls do not")
func pointBlockCompleteRules() {
  let c1 = key(32)
  let block = BenchCompare.PointBlock(
    order: 0, model: "m1", config: c1,
    rows: [row("m1", "instruction", config: c1), row("m1", "reasoning", config: c1)])
  let expected = ["instruction", "reasoning"]

  #expect(
    BenchCompare.pointBlockComplete(block, expected: expected, inFlightOrder: nil, runDone: false))
  // A scenario the point's own config issued is still missing.
  #expect(
    !BenchCompare.pointBlockComplete(
      block, expected: expected + ["code_gen"], inFlightOrder: nil, runDone: false))
  // The point in flight is never charted, however full its rows look.
  #expect(!BenchCompare.pointBlockComplete(block, expected: expected, inFlightOrder: 0, runDone: false))
  // A finished run completes every block that has rows.
  #expect(BenchCompare.pointBlockComplete(block, expected: [], inFlightOrder: nil, runDone: true))
  // An empty expected set never completes on coverage alone.
  #expect(!BenchCompare.pointBlockComplete(block, expected: [], inFlightOrder: nil, runDone: false))
}

// MARK: - Scenario × config decode table

@Test("decodeTables: cells line up with the config columns and scenario rows, in run order")
func decodeTableShape() {
  let c1 = key(32)
  let c2 = key(64)
  let results = [
    row("m1", "code_gen", order: 0, config: c1, outputTps: 229),
    row("m1", "instruction", order: 0, config: c1, outputTps: 231),
    row("m1", "instruction", order: 1, config: c2, outputTps: 178),
    // m1 · c2 carries no code_gen row — a missing cell.
  ]
  let tables = BenchCompare.decodeTables(results, plan: ["m1"])
  #expect(tables.count == 1)
  let table = tables[0]
  #expect(table.columns == [c1, c2])  // first appearance, not sorted
  #expect(table.rows.map(\.scenarioID) == ["code_gen", "instruction"])
  #expect(table.rows[0].cells[0]?.tps == 229)
  #expect(table.rows[0].cells[1] == nil)  // missing cell reads nil
  #expect(table.rows[1].cells[0]?.tps == 231)
  #expect(table.rows[1].cells[1]?.tps == 178)
}

@Test("decodeTables: skipped and errored rows leave no cell, even with a number")
func decodeTableSkippedAndErrored() {
  let c1 = key(32)
  let results = [
    row("m1", "instruction", order: 0, config: c1, outputTps: 231),
    row("m1", "vision", order: 0, config: c1, outputTps: 99, skipped: "no image chosen"),
    row("m1", "long_ctx_32k", order: 0, config: c1, outputTps: 88, error: "timeout"),
  ]
  let tables = BenchCompare.decodeTables(results, plan: ["m1"])
  #expect(tables.count == 1)
  let rows = tables[0].rows
  #expect(rows.map(\.scenarioID) == ["instruction", "vision", "long_ctx_32k"])
  #expect(rows[1].cells[0] == nil)
  #expect(rows[2].cells[0] == nil)
  // A row whose cells are all nil carries no best.
  #expect(rows[1].cells[0]?.best != true)
}

@Test("decodeTables: one table per planned model, in plan order; models without rows drop out")
func decodeTableMultipleModels() {
  let c1 = key(32)
  let results = [
    row("m2", "instruction", order: 0, config: c1, outputTps: 278),
    row("m1", "instruction", order: 0, config: c1, outputTps: 231),
  ]
  let tables = BenchCompare.decodeTables(results, plan: ["m1", "m2", "m3"])
  #expect(tables.map(\.model) == ["m1", "m2"])  // plan order; m3 has no rows
}

@Test("decodeTables: the row's best decode carries the emphasis, ties included")
func decodeTableBestEmphasis() {
  let c1 = key(32)
  let c2 = key(64)
  let c3 = key(128, aneEnabled: false)
  let results = [
    row("m1", "instruction", order: 0, config: c1, outputTps: 231),
    row("m1", "instruction", order: 1, config: c2, outputTps: 231),  // dead heat
    row("m1", "instruction", order: 2, config: c3, outputTps: 178),
  ]
  let cells = BenchCompare.decodeTables(results, plan: ["m1"]).first?.rows.first?.cells ?? []
  #expect(cells.count == 3)
  #expect(cells[0]?.best == true)
  #expect(cells[1]?.best == true)
  #expect(cells[2]?.best == false)
}

@Test("decodeTables: unstamped rows cannot be placed in a config column")
func decodeTableIgnoresUnstamped() {
  let results = [row("m1", "instruction", outputTps: 231)]
  #expect(BenchCompare.decodeTables(results, plan: ["m1"]).isEmpty)
}