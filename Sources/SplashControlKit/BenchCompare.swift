import Foundation

// The pure half of the results comparison: grouping a run's rows into
// measurement-point blocks, the "held/changed" labels of a two-axis run, the
// baseline matching and the delta math behind the Δ columns. No SwiftUI here,
// so every rule is unit-testable (BenchCompareTests).

public enum BenchCompare {
  // MARK: - Measurement-point blocks

  /// One results block of a multi-config run: every row measured under one
  /// (model, config) — one cell of the models × configs grid.
  public struct PointBlock: Identifiable {
    /// The point's run order, `BenchResult.order`. Unique within a run.
    public var id: Int { order }
    public let order: Int
    public let model: String
    /// The config stamp the block's rows carry. Nil only if a run mixes
    /// stamped and unstamped rows, which the engine never produces.
    public let config: BenchmarkParamKey?
    /// Mutable only so `pointBlocks` can append a point's rows in one pass.
    public var rows: [BenchResult]

    // Explicit: the synthesized memberwise init is internal, so cross-module
    // callers need this one.
    public init(order: Int, model: String, config: BenchmarkParamKey?, rows: [BenchResult]) {
      self.order = order
      self.model = model
      self.config = config
      self.rows = rows
    }
  }

  /// Group a run's rows into measurement-point blocks, in run order. The
  /// engine appends one point's rows back to back, so a single pass suffices.
  /// A single-config run carries no config stamps; the view renders those per
  /// model as before and never calls this.
  nonisolated public static func pointBlocks(_ results: [BenchResult]) -> [PointBlock] {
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

  /// The scenario ids one measurement point is expected to produce, from the
  /// run's issued prompt ids: the shared scenarios plus the run's own
  /// long-context id. Every point issues the run's set — the context size is
  /// a run-wide picker — so this filters to exactly what the run issued.
  nonisolated public static func pointScenarioIDs(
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
  nonisolated public static func pointBlockComplete(
    _ block: PointBlock, expected: [String], inFlightOrder: Int?, runDone: Bool
  ) -> Bool {
    if inFlightOrder == block.order { return false }
    if runDone { return true }
    let measured = Set(block.rows.map(\.promptID))
    return !expected.isEmpty && expected.allSatisfy(measured.contains)
  }

  /// The point block a model's labels and in-run Δ columns measure against:
  /// the model's first point in run order — the run's "Baseline" for that
  /// model. For the baseline point itself this is the block, so `order`
  /// equality is how a caller asks "is this the model's baseline point?".
  nonisolated public static func baselineBlock(
    for block: PointBlock, in blocks: [PointBlock]
  ) -> PointBlock? {
    blocks.first { $0.model == block.model }
  }

  // MARK: - Held / changed labels

  /// The "held: … / changed: …" labels a measurement-point block's header
  /// shows, relative to the run's first (baseline) preset. Pure over the
  /// preset's knobs: a knob the point's preset leaves unset is left to the
  /// current settings and carries no wording here — the run-wide held values
  /// (context, ANE) are the view's to compose.
  nonisolated public static func configChangeLabels(
    base: BenchPreset, to other: BenchPreset
  ) -> (held: String, changed: String) {
    var held: [String] = []
    var changed: [String] = []
    func place(_ text: String, _ same: Bool) {
      if same { held.append(text) } else { changed.append(text) }
    }
    if let on = other.loopAdapterEnabled {
      let text = BenchPreset.loopWord(enabled: on, adapter: other.loopAdapter)
      let same = base.loopAdapterEnabled == on && base.loopAdapter == other.loopAdapter
      place(text, same)
    }
    if let kv = other.kvFormat {
      place("kv \(kv)", base.kvFormat == kv)
    }
    return (held.joined(separator: " · "), changed.joined(separator: " · "))
  }

  // MARK: - Baseline matching

  /// The baseline row a shown row is compared against: same model, same
  /// scenario, and — when **both** runs record a config — the same measured
  /// knobs (run-wide context + ANE, and the same preset by id: a rename must
  /// not break the match). A row without a config comes from a pre-preset
  /// archive, which cannot know the knobs; it matches on model + scenario
  /// alone rather than being refused outright.
  nonisolated public static func baselineMatch(
    for result: BenchResult, in baseline: BenchHistory
  ) -> BenchResult? {
    baseline.results.first {
      $0.model == result.model && $0.promptID == result.promptID
        && configMatch(result.config, $0.config)
    }
  }

  nonisolated public static func configMatch(_ a: BenchmarkParamKey?, _ b: BenchmarkParamKey?)
    -> Bool
  {
    guard let a, let b else { return true }
    return a.longContextK == b.longContextK && a.aneEnabled == b.aneEnabled
      && a.preset?.id == b.preset?.id
  }

  // MARK: - In-run baseline

  /// The row a shown row's in-run Δ measures against: the same model's first
  /// (baseline) point's row for the same scenario. Nil when the model carries
  /// a single point — the run holds no second measurement of it — nil for the
  /// baseline point's own rows (they are the reference, not the compared),
  /// and nil when the baseline point has no row for the scenario.
  nonisolated public static func inRunBaseline(
    for result: BenchResult, in results: [BenchResult]
  ) -> BenchResult? {
    let modelRows = results.filter { $0.model == result.model }
    guard let baselineOrder = modelRows.map(\.order).min(),
      baselineOrder != result.order
    else { return nil }
    return modelRows.first { $0.order == baselineOrder && $0.promptID == result.promptID }
  }

  /// The row a shown row's Δ measures against, whichever baseline is in play:
  /// the stored run's match when one is chosen — it **replaces** the in-run
  /// baseline entirely, so a chosen run that lacks the row reads as no Δ
  /// rather than falling back — else the row's model's first point's row for
  /// the same scenario.
  nonisolated public static func comparisonBaseline(
    for result: BenchResult, in results: [BenchResult], stored: BenchHistory?
  ) -> BenchResult? {
    if let stored { return baselineMatch(for: result, in: stored) }
    return inRunBaseline(for: result, in: results)
  }

  // MARK: - Delta math

  /// Whether a metric moves toward or away from the better end when it rises:
  /// decode and prefill tok/s are higher-is-better, TTFT is lower-is-better.
  /// (Memory carries no direction at all — see `DeltaMetric`.)
  public enum Direction {
    case higherIsBetter
    case lowerIsBetter
  }

  /// One metric's move against the baseline: `absolute` is shown − baseline
  /// in the metric's own unit, `percent` its share of the baseline. `nil`
  /// percent when the baseline is zero — a share of zero is undefined.
  public struct Delta: Equatable {
    public let absolute: Double
    public let percent: Double?

    // Explicit: the synthesized memberwise init is internal, so cross-module
    // callers need this one.
    public init(absolute: Double, percent: Double?) {
      self.absolute = absolute
      self.percent = percent
    }
  }

  /// The colour decision: is this move an improvement, a regression, or flat?
  public enum Tone: Equatable {
    case better
    case worse
    case flat
  }

  /// Shown − baseline for one metric, or nil when either side has no value
  /// (a skipped, errored or unmeasured row carries none — there is nothing
  /// to compare, and the view reads that as "—").
  nonisolated public static func delta(shown: Double?, baseline: Double?) -> Delta? {
    guard let shown, let baseline else { return nil }
    let absolute = shown - baseline
    let percent = baseline == 0 ? nil : absolute / baseline * 100
    return Delta(absolute: absolute, percent: percent)
  }

  /// Flat band: a move within one percent reads as unchanged, so table noise
  /// is not painted as a verdict. A zero baseline has no percent to judge —
  /// the sign of the absolute decides there.
  nonisolated public static func tone(of delta: Delta, direction: Direction) -> Tone {
    if delta.absolute == 0 { return .flat }
    if let percent = delta.percent, abs(percent) <= 1 { return .flat }
    switch direction {
    case .higherIsBetter: return delta.absolute > 0 ? .better : .worse
    case .lowerIsBetter: return delta.absolute < 0 ? .better : .worse
    }
  }

  /// The four metrics the Δ columns carry, and the verdict each earns:
  /// decode and prefill reward higher tok/s, TTFT rewards lower seconds, and
  /// memory earns no verdict — extra resident memory is not a regression, so
  /// its Δ stays neutral ink whatever the move (the mockup's `delta-flat`).
  public enum DeltaMetric: Hashable {
    case decode, prefill, ttft, memory

    /// The row metric the Δ reads — the view and the tests name the same
    /// column.
    public var keyPath: KeyPath<BenchResult, Double?> {
      switch self {
      case .decode: return \.metrics.outputTps
      case .prefill: return \.metrics.promptTps
      case .ttft: return \.metrics.ttft
      case .memory: return \.metrics.memoryGiB
      }
    }

    /// The direction the metric's verdict runs in; nil = neutral, no verdict.
    public var direction: Direction? {
      switch self {
      case .decode, .prefill: return .higherIsBetter
      case .ttft: return .lowerIsBetter
      case .memory: return nil
      }
    }
  }

  /// The Δ column's tone for one metric: a neutral metric (memory) is always
  /// flat — no verdict — however the number moves.
  nonisolated public static func tone(of delta: Delta, metric: DeltaMetric) -> Tone {
    guard let direction = metric.direction else { return .flat }
    return tone(of: delta, direction: direction)
  }

  // MARK: - Scenario × config decode table

  /// One model's scenario × config decode table: rows are the scenarios the
  /// model's rows carry, columns the configs it was measured under, cells the
  /// decode tok/s of each grid cell. Pure, so the view only renders what these
  /// decide (BenchCompareTests).
  public struct DecodeTable: Identifiable, Equatable {
    public var id: String { model }
    public let model: String
    /// One column per config stamp the model's rows carry, first-appearance
    /// (run) order.
    public let columns: [BenchmarkParamKey]
    public let rows: [Row]

    public struct Row: Identifiable, Equatable {
      public var id: String { scenarioID }
      public let scenarioID: String
      /// Parallel to `columns`; nil when no ok row covers the cell — the
      /// scenario is missing, skipped or errored for that config.
      public let cells: [Cell?]
      /// Parallel to `cells`: the row's decode Δ against its baseline column
      /// (the first config). Nil for the baseline column itself — it is the
      /// reference — and wherever either side has no number.
      public let deltas: [Delta?]
    }

    public struct Cell: Equatable {
      public let tps: Double
      /// The row's best (highest) decode — the table's emphasis. Ties all
      /// carry it: a dead heat is still a verdict.
      public let best: Bool
    }
  }

  /// The run's decode tables: one per planned model that carries stamped rows,
  /// in plan order. Rows without a config stamp cannot be placed in a config
  /// column, so they contribute nothing — the engine never produces a run that
  /// mixes stamped and unstamped rows.
  nonisolated public static func decodeTables(_ results: [BenchResult], plan: [String])
    -> [DecodeTable]
  {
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

      let tableRows = scenarioIDs.map {
        decodeTableRow($0, columns: columns, rows: rows)
      }
      return DecodeTable(model: model, columns: columns, rows: tableRows)
    }
  }

  /// One scenario row of a decode table: its cells and their Δ against the
  /// row's baseline column (the first config). Split out of `decodeTables` —
  /// the type checker needs the smaller body.
  private nonisolated static func decodeTableRow(
    _ scenarioID: String, columns: [BenchmarkParamKey], rows: [BenchResult]
  ) -> DecodeTable.Row {
    let rawCells: [Double?] = columns.map { column in
      rows.first {
        $0.promptID == scenarioID && $0.config == column
          && $0.metrics.error == nil && $0.metrics.skipped == nil
      }?.metrics.outputTps
    }
    let best = rawCells.compactMap { $0 }.max()
    // Nil for the baseline column itself — it is the reference — and
    // wherever either side has no number.
    var deltas: [Delta?] = Array(repeating: nil, count: rawCells.count)
    let baselineTps = rawCells.first ?? nil
    for i in rawCells.indices where i > 0 {
      deltas[i] = delta(shown: rawCells[i], baseline: baselineTps)
    }
    return DecodeTable.Row(
      scenarioID: scenarioID,
      cells: rawCells.map { value in
        value.map { DecodeTable.Cell(tps: $0, best: $0 == best) }
      },
      deltas: deltas
    )
  }
}
