import Foundation

// The pure half of the results comparison: grouping a run's rows into
// measurement-point blocks, the "held/changed" labels of a two-axis run, the
// baseline matching and the delta math behind the Δ columns. No SwiftUI here,
// so every rule is unit-testable (BenchCompareTests).

enum BenchCompare {
  // MARK: - Measurement-point blocks

  /// One results block of a multi-config run: every row measured under one
  /// (model, config) — one cell of the models × configs grid.
  struct PointBlock: Identifiable {
    /// The point's run order, `BenchResult.order`. Unique within a run.
    var id: Int { order }
    let order: Int
    let model: String
    /// The config stamp the block's rows carry. Nil only if a run mixes
    /// stamped and unstamped rows, which the engine never produces.
    let config: BenchmarkParamKey?
    /// Mutable only so `pointBlocks` can append a point's rows in one pass.
    var rows: [BenchResult]
  }

  /// Group a run's rows into measurement-point blocks, in run order. The
  /// engine appends one point's rows back to back, so a single pass suffices.
  /// A single-config run carries no config stamps; the view renders those per
  /// model as before and never calls this.
  nonisolated static func pointBlocks(_ results: [BenchResult]) -> [PointBlock] {
    var blocks: [PointBlock] = []
    for r in results {
      if var last = blocks.last, last.order == r.order {
        last.rows.append(r)
        blocks[blocks.count - 1] = last
      } else {
        blocks.append(PointBlock(order: r.order, model: r.model, config: r.config, rows: [r]))
      }
    }
    return blocks
  }

  /// The scenario ids one measurement point of long-context size `k` is
  /// expected to produce, from the run's issued prompt ids: the shared
  /// scenarios plus that point's own long-context id. A multi-config run
  /// issues one long-context id per config, so the run-wide prompt set is
  /// larger than any single point's — a block is complete only when its own
  /// set is covered, not the run's.
  nonisolated static func pointScenarioIDs(
    runScenarioIDs: [String], longContextK: Int
  ) -> [String] {
    runScenarioIDs.filter {
      $0 == "long_ctx_\(longContextK)k" || !$0.hasPrefix("long_ctx_")
    }
  }

  /// Whether a measurement-point block is complete enough to chart: every
  /// scenario its own config issued has a row, and the point is not the one
  /// in flight. A partial block's mean would sit beside full points as if
  /// comparable — the same honesty rule the per-model comparison applies.
  nonisolated static func pointBlockComplete(
    _ block: PointBlock, expected: [String], inFlightOrder: Int?, runDone: Bool
  ) -> Bool {
    if inFlightOrder == block.order { return false }
    if runDone { return true }
    let measured = Set(block.rows.map(\.promptID))
    return !expected.isEmpty && expected.allSatisfy(measured.contains)
  }

  // MARK: - Held / changed labels

  /// The "held: … / changed: …" labels a measurement-point block's header
  /// shows, relative to the run's first (baseline) config. Pure over the
  /// config's two varying fields: a run gains a third knob by extending both
  /// lists here.
  nonisolated static func configChangeLabels(
    base: BenchConfig, to other: BenchConfig
  ) -> (held: String, changed: String) {
    var held: [String] = []
    var changed: [String] = []
    if base.longContextK == other.longContextK {
      held += ["\(other.longContextK)K"]
    } else {
      changed += ["\(other.longContextK)K"]
    }
    let ane = other.aneEnabled ? "ane on" : "ane off"
    if base.aneEnabled == other.aneEnabled { held += [ane] } else { changed += [ane] }
    return (held.joined(separator: " · "), changed.joined(separator: " · "))
  }

  // MARK: - Baseline matching

  /// The baseline row a shown row is compared against: same model, same
  /// scenario, and — when **both** runs record a config — the same measured
  /// knobs (long-context size + ANE state). A row without a config comes
  /// from a pre-two-axis archive, which cannot know the knobs; it matches on
  /// model + scenario alone rather than being refused outright.
  nonisolated static func baselineMatch(
    for result: BenchResult, in baseline: BenchHistory
  ) -> BenchResult? {
    baseline.results.first {
      $0.model == result.model && $0.promptID == result.promptID
        && configMatch(result.config, $0.config)
    }
  }

  nonisolated static func configMatch(_ a: BenchmarkParamKey?, _ b: BenchmarkParamKey?) -> Bool {
    guard let a, let b else { return true }
    return a.longContextK == b.longContextK && a.aneEnabled == b.aneEnabled
  }

  // MARK: - Delta math

  /// Whether a metric moves toward or away from the better end when it rises:
  /// decode and prefill tok/s are higher-is-better, TTFT and memory are
  /// lower-is-better.
  enum Direction {
    case higherIsBetter
    case lowerIsBetter
  }

  /// One metric's move against the baseline: `absolute` is shown − baseline
  /// in the metric's own unit, `percent` its share of the baseline. `nil`
  /// percent when the baseline is zero — a share of zero is undefined.
  struct Delta: Equatable {
    let absolute: Double
    let percent: Double?
  }

  /// The colour decision: is this move an improvement, a regression, or flat?
  enum Tone: Equatable {
    case better
    case worse
    case flat
  }

  /// Shown − baseline for one metric, or nil when either side has no value
  /// (a skipped, errored or unmeasured row carries none — there is nothing
  /// to compare, and the view reads that as "—").
  nonisolated static func delta(shown: Double?, baseline: Double?) -> Delta? {
    guard let shown, let baseline else { return nil }
    let absolute = shown - baseline
    let percent = baseline == 0 ? nil : absolute / baseline * 100
    return Delta(absolute: absolute, percent: percent)
  }

  /// Flat band: a move within one percent reads as unchanged, so table noise
  /// is not painted as a verdict. A zero baseline has no percent to judge —
  /// the sign of the absolute decides there.
  nonisolated static func tone(of delta: Delta, direction: Direction) -> Tone {
    if delta.absolute == 0 { return .flat }
    if let percent = delta.percent, abs(percent) <= 1 { return .flat }
    switch direction {
    case .higherIsBetter: return delta.absolute > 0 ? .better : .worse
    case .lowerIsBetter: return delta.absolute < 0 ? .better : .worse
    }
  }

  // MARK: - Scenario × config decode table

  /// One model's scenario × config decode table: rows are the scenarios the
  /// model's rows carry, columns the configs it was measured under, cells the
  /// decode tok/s of each grid cell. Pure, so the view only renders what these
  /// decide (BenchCompareTests).
  struct DecodeTable: Identifiable, Equatable {
    var id: String { model }
    let model: String
    /// One column per config stamp the model's rows carry, first-appearance
    /// (run) order.
    let columns: [BenchmarkParamKey]
    let rows: [Row]

    struct Row: Identifiable, Equatable {
      var id: String { scenarioID }
      let scenarioID: String
      /// Parallel to `columns`; nil when no ok row covers the cell — the
      /// scenario is missing, skipped or errored for that config.
      let cells: [Cell?]
    }

    struct Cell: Equatable {
      let tps: Double
      /// The row's best (highest) decode — the table's emphasis. Ties all
      /// carry it: a dead heat is still a verdict.
      let best: Bool
    }
  }

  /// The run's decode tables: one per planned model that carries stamped rows,
  /// in plan order. Rows without a config stamp cannot be placed in a config
  /// column, so they contribute nothing — the engine never produces a run that
  /// mixes stamped and unstamped rows.
  nonisolated static func decodeTables(_ results: [BenchResult], plan: [String]) -> [DecodeTable] {
    plan.compactMap { model in
      let rows = results.filter { $0.model == model && $0.config != nil }
      guard !rows.isEmpty else { return nil }

      var columns: [BenchmarkParamKey] = []
      for r in rows {
        guard let config = r.config, !columns.contains(config) else { continue }
        columns.append(config)
      }
      var scenarioIDs: [String] = []
      for r in rows where !scenarioIDs.contains(r.promptID) { scenarioIDs.append(r.promptID) }

      let tableRows = scenarioIDs.map { scenarioID in
        let rawCells: [Double?] = columns.map { column in
          rows.first {
            $0.promptID == scenarioID && $0.config == column
              && $0.metrics.error == nil && $0.metrics.skipped == nil
          }?.metrics.outputTps
        }
        let best = rawCells.compactMap { $0 }.max()
        return DecodeTable.Row(
          scenarioID: scenarioID,
          cells: rawCells.map { value in value.map { DecodeTable.Cell(tps: $0, best: $0 == best) } }
        )
      }
      return DecodeTable(model: model, columns: columns, rows: tableRows)
    }
  }
}
