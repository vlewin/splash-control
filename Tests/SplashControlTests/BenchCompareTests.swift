import Foundation
import Testing

@testable import SplashControl

// Baseline comparison — the pure half of the results comparison: the
// measurement-point grouping, the held/changed labels of a two-axis run, the
// baseline matching rules, and the delta math with its direction-aware tone
// decision. The views only render what these decide.

private func key(
  _ longContextK: Int, aneEnabled: Bool? = true, plan: [String] = ["m1"],
  preset: BenchPreset? = nil
) -> BenchmarkParamKey {
  BenchmarkParamKey(
    plan: plan, longContextK: longContextK, visionMode: "none",
    kvFormat: "q8_0", maxMemory: "auto", maxCacheDisk: "off",
    powerMode: "balanced", aneEnabled: aneEnabled, preset: preset)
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

@Test("pointScenarioIDs: the run's scenarios survive the filter")
func pointScenarioIdsFilter() {
  // Every point issues the run's prompt set (context is a run-wide picker),
  // so the filter over the run's own long-context id keeps it whole. A
  // foreign long-context id — one the run never issued — drops out.
  let issued = ["instruction", "reasoning", "code_gen", "long_ctx_32k", "long_ctx_64k", "vision"]
  #expect(
    BenchCompare.pointScenarioIDs(runScenarioIDs: issued, longContextK: 32)
      == ["instruction", "reasoning", "code_gen", "long_ctx_32k", "vision"])
  #expect(
    BenchCompare.pointScenarioIDs(runScenarioIDs: issued, longContextK: 64)
      == ["instruction", "reasoning", "code_gen", "long_ctx_64k", "vision"])
}

// MARK: - Held / changed labels

private let basePreset = BenchPreset(
  id: "p1", name: "Base", loopAdapterEnabled: false, lanes: 4, kvFormat: "int8")

@Test("held/changed: the baseline preset holds everything, changes nothing")
func configChangeLabelsBaseline() {
  let labels = BenchCompare.configChangeLabels(base: basePreset, to: basePreset)
  #expect(labels.held == "loop off · 4 lanes · kv int8")
  #expect(labels.changed == "")
}

@Test("held/changed: each knob is held or changed on its own")
func configChangeLabelsPerKnob() {
  // Only the lanes moved.
  let lanes = BenchCompare.configChangeLabels(
    base: basePreset,
    to: BenchPreset(id: "p2", name: "X", loopAdapterEnabled: false, lanes: 2, kvFormat: "int8"))
  #expect(lanes.held == "loop off · kv int8")
  #expect(lanes.changed == "2 lanes")
  // The loop moved on, to the folder's t3 variant.
  let loop = BenchCompare.configChangeLabels(
    base: basePreset,
    to: BenchPreset(
      id: "p3", name: "X", loopAdapterEnabled: true, loopAdapter: "OWNER/REPO:mlx/default_t3",
      lanes: 4, kvFormat: "int8"))
  #expect(loop.held == "4 lanes · kv int8")
  #expect(loop.changed == "loop on · t3")
  // A knob the preset leaves unset carries no wording: "leave as current".
  let sparse = BenchCompare.configChangeLabels(
    base: basePreset, to: BenchPreset(id: "p4", name: "X", lanes: 4))
  #expect(sparse.held == "4 lanes")
  #expect(sparse.changed == "")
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

  // One side carries no config — a pre-preset row that cannot know the
  // knobs: it matches on model + scenario alone rather than being refused.
  let bare = run([row("m1", "instruction")])
  #expect(
    BenchCompare.baselineMatch(for: row("m1", "instruction", config: a32), in: bare) != nil)
  #expect(
    BenchCompare.baselineMatch(for: row("m1", "instruction"), in: run([row("m1", "instruction", config: a32)]))
      != nil)

  // Both sides carry the same run-wide knobs but different presets: the
  // preset id must match too, or the Δ would compare different measurements.
  let pa = key(32, preset: BenchPreset(id: "pa", name: "A"))
  let pb = key(32, preset: BenchPreset(id: "pb", name: "B"))
  let presetBaseline = run([row("m1", "instruction", config: pa)])
  #expect(
    BenchCompare.baselineMatch(for: row("m1", "instruction", config: pa), in: presetBaseline)
      != nil)
  #expect(
    BenchCompare.baselineMatch(for: row("m1", "instruction", config: pb), in: presetBaseline)
      == nil)
}

@Test("baselineMatch: no rows at all match nothing")
func baselineMatchMissingRows() {
  let baseline = run([])
  #expect(BenchCompare.baselineMatch(for: row("m1", "instruction"), in: baseline) == nil)
}

// MARK: - Per-model baseline and in-run Δ baseline

@Test("baselineBlock: a model's first point is its baseline; later points are not")
func baselineBlockPerModel() {
  let c1 = key(32)
  let c2 = key(64)
  let blocks = [
    BenchCompare.PointBlock(order: 0, model: "m1", config: c1, rows: []),
    BenchCompare.PointBlock(order: 1, model: "m2", config: c2, rows: []),
    BenchCompare.PointBlock(order: 2, model: "m1", config: c2, rows: []),
  ]
  // The baseline point is its own model's baseline block…
  #expect(BenchCompare.baselineBlock(for: blocks[0], in: blocks)?.order == 0)
  // …and so is every later point of the same model measured against it.
  #expect(BenchCompare.baselineBlock(for: blocks[2], in: blocks)?.order == 0)
  #expect(BenchCompare.baselineBlock(for: blocks[1], in: blocks)?.order == 1)
}

@Test("inRunBaseline: a later point's row matches its model's first point's row")
func inRunBaselineMatchesFirstPoint() {
  let c1 = key(32, preset: BenchPreset(id: "p1", name: "Base"))
  let c2 = key(32, preset: BenchPreset(id: "p2", name: "Loop"))
  let results = [
    row("m1", "instruction", order: 0, config: c1),
    row("m1", "code_gen", order: 0, config: c1),
    row("m1", "instruction", order: 1, config: c2),
    row("m1", "code_gen", order: 1, config: c2),
  ]
  let base = BenchCompare.inRunBaseline(for: results[2], in: results)
  #expect(base?.order == 0)
  #expect(base?.promptID == "instruction")
  // The baseline point's own rows are the reference, not the compared.
  #expect(BenchCompare.inRunBaseline(for: results[0], in: results) == nil)
  // A model with a single point has nothing to compare inside the run —
  // stamped or not.
  let single = [row("m2", "instruction", order: 0, config: c1)]
  #expect(BenchCompare.inRunBaseline(for: single[0], in: single) == nil)
  let plain = [row("m1", "instruction"), row("m1", "code_gen")]
  #expect(BenchCompare.inRunBaseline(for: plain[0], in: plain) == nil)
}

@Test("inRunBaseline: a scenario the baseline point never measured reads nil")
func inRunBaselineMissingScenario() {
  let c1 = key(32)
  let c2 = key(64)
  let results = [
    row("m1", "instruction", order: 0, config: c1),
    row("m1", "code_gen", order: 1, config: c2),
  ]
  #expect(BenchCompare.inRunBaseline(for: results[1], in: results) == nil)
}

@Test("comparisonBaseline: a stored run replaces the in-run baseline, no fallback")
func comparisonBaselineStoredReplaces() {
  let c1 = key(32, preset: BenchPreset(id: "p1", name: "Base"))
  let c2 = key(32, preset: BenchPreset(id: "p2", name: "Loop"))
  let results = [
    row("m1", "instruction", order: 0, config: c1),
    row("m1", "instruction", order: 1, config: c2),
  ]
  // No stored run: the in-run baseline.
  #expect(
    BenchCompare.comparisonBaseline(for: results[1], in: results, stored: nil)?.order == 0)
  // Stored and matching: the stored row wins over the in-run one.
  let storedRun = run([row("m1", "instruction", outputTps: 200)])
  #expect(
    BenchCompare.comparisonBaseline(for: results[1], in: results, stored: storedRun)
      != nil)
  // Stored and matching nothing: nil — the pick replaces the in-run
  // baseline, it does not fall back to it.
  #expect(
    BenchCompare.comparisonBaseline(for: results[1], in: results, stored: run([])) == nil)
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

@Test("tone per metric: decode/prefill up, TTFT down, memory never verdicts")
func tonePerMetric() {
  let up = BenchCompare.Delta(absolute: 20, percent: 10)
  let down = BenchCompare.Delta(absolute: -20, percent: -10)
  // Decode and prefill reward the higher number…
  #expect(BenchCompare.tone(of: up, metric: .decode) == .better)
  #expect(BenchCompare.tone(of: down, metric: .decode) == .worse)
  #expect(BenchCompare.tone(of: up, metric: .prefill) == .better)
  #expect(BenchCompare.tone(of: down, metric: .prefill) == .worse)
  // …TTFT the lower one.
  #expect(BenchCompare.tone(of: down, metric: .ttft) == .better)
  #expect(BenchCompare.tone(of: up, metric: .ttft) == .worse)
  // Memory carries no verdict: flat however the number moves.
  #expect(BenchCompare.tone(of: up, metric: .memory) == .flat)
  #expect(BenchCompare.tone(of: down, metric: .memory) == .flat)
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

@Test("decodeTables: deltas run against the row's baseline column, nil for it")
func decodeTableDeltas() {
  let c1 = key(32)
  let c2 = key(64)
  let results = [
    row("m1", "instruction", order: 0, config: c1, outputTps: 231),
    row("m1", "instruction", order: 1, config: c2, outputTps: 178),
    row("m1", "code_gen", order: 0, config: c1, outputTps: 229),
    // m1 · c2 carries no code_gen row — its delta stays nil.
  ]
  let rows = BenchCompare.decodeTables(results, plan: ["m1"]).first?.rows ?? []
  #expect(rows.map(\.scenarioID) == ["instruction", "code_gen"])
  let instruction = rows[0]
  // The baseline column carries no delta of its own…
  #expect(instruction.deltas[0] == nil)
  // …and the comparison column reads shown − baseline.
  let expectedDelta = Double(178) - Double(231)
  #expect(instruction.deltas[1]?.absolute == expectedDelta)
  let codeGen = rows[1]
  #expect(codeGen.deltas[0] == nil)
  #expect(codeGen.deltas[1] == nil)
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