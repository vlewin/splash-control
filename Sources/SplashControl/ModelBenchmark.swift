import Foundation
import SplashControlKit
import SwiftUI

// Model benchmark: loads each installed model via the tray's own model-switch
// path and measures a fixed prompt set. Ported from the rule set in
// ~/Development/LLMRuntimes/dflash-experiment (benchmark_qwen38_omlx_profiles.py),
// adapted to splash's /v1/chat/completions + `timings` reply.
//
// Two rules from the reference are load-bearing, not decoration:
//  - Every prompt is nonced. Without it a repeat run hits the prefix cache and
//    reports a *better* prefill than reality, with nothing to distinguish it.
//  - Vision rejection is a skip, not a failure (see `isVisionRejection`).

// MARK: - Rules

/// One fixed prompt. `maxTokens` is the cap from the reference prompt set.
struct BenchPrompt: Identifiable {
  let id: String
  var text: String
  let maxTokens: Int
  let needsImage: Bool
  /// Hardcoded per scenario, deliberately **not** a run-wide setting. Effort is
  /// an input to the workload, exactly like the prompt: a coding scenario wants
  /// `high`, listing three libraries wants `low`. Making it one global choice
  /// for the whole benchmark would mean two runs are not comparable, and the
  /// value silently changes every number because reasoning tokens are drawn
  /// from the same `max_tokens` budget.
  let effort: String
}

enum BenchRules {
  /// Greedy. Sampling was measured 17 % slower with no quality difference, and
  /// greedy is reproducible, which matters more than the 17 %.
  static let temperature = 0.0
  /// Live probe on splash 1.6.0: all seven efforts (`none minimal low medium
  /// high xhigh max`) return 200; anything else fails with
  /// `invalid reasoning_effort`. The picker stays at four: `none` and `minimal`
  /// are not benchmark workloads, and `max` renders identically to `xhigh`
  /// (ARCHITECTURE.md § 4.6), so a fifth row would measure nothing new.
  static let efforts = ["low", "medium", "high", "xhigh"]

  /// Default. Not `xhigh`: thinking tokens are drawn from the same `max_tokens`
  /// pool as the answer, so on a short prompt the highest effort leaves less of
  /// the budget for the reply (measured live on splash 1.6.0: 62 of 75
  /// completion tokens were reasoning at `xhigh`, 30 characters of content).
  static let reasoningEffort = "medium"
  /// Token budget per effort. Reasoning tokens are drawn from the **same**
  /// `max_tokens` pool as the answer, so a 512 budget at `high` effort is spent
  /// entirely on thinking: measured live on the 24k code prompt, it returned
  /// `finish_reason: length` with **0 characters of content**. A row that always
  /// scores zero is not a measurement, so reasoning-heavy scenarios get a budget
  /// that can actually hold an answer. tok/s is a rate and is unaffected.
  ///
  /// 2048 was still not enough — at 2048 both the 27B and the 35B hit the cap
  /// exactly on `code_gen` and `long_ctx_32k`, so those rows measured a
  /// *truncated* answer. Now 4096, and `finish_reason` is recorded so truncation
  /// is stated rather than inferred.
  static func budget(for effort: String) -> Int { effort == "high" ? 4096 : 512 }

  /// Per-request timeout, sized from the prompt. Prefill dominates and is
  /// predictable, so a flat 180 s was wrong: at the slowest rate measured
  /// (374 tok/s) a 64K prompt spends ~171 s in prefill before decoding starts,
  /// and 32K needs ~203 s worst case. That failed 2 of 3 models at 64K with a
  /// raw `NSURLErrorDomain -1001` and left `long_ctx_64k` blank.
  ///
  /// Assumes a conservative 100 tok/s prefill and 20 tok/s decode — well below
  /// the 374–1946 and 33–250 actually observed — so the ceiling is generous
  /// rather than tight. The 180 s floor keeps short prompts failing fast on a
  /// real hang, and the bench's Cancel button covers the pathological case.
  static func timeout(promptTokens: Int, budget: Int) -> TimeInterval {
    let prefill = Double(promptTokens) / 100
    let decode = Double(budget) / 20
    return min(1800, max(180, prefill + decode + 60))
  }

  /// Human form for the timeout, so a failure says how long it waited.
  static func describe(_ seconds: TimeInterval) -> String {
    let s = Int(seconds.rounded())
    return s >= 60 ? "\(s / 60)m \(s % 60)s" : "\(s)s"
  }

  /// The rule set. Each scenario states the effort it is defined to run at —
  /// see `BenchPrompt.effort` for why that is not a run-wide setting.
  /// Five scenarios: instruction / reasoning / code / long-context / vision.
  static func prompts(nonce: String, longContextK: Int = 32) -> [BenchPrompt] {
    [
      BenchPrompt(
        id: "instruction",
        text: "List exactly 3 Python testing libraries. Number them 1-3. No extra text.",
        // 256 was not enough: measured live, the 35B spent all
        // 256 on reasoning and returned 0 answer characters, so
        // its `instruction` row scored pure thinking. Every model
        // must be able to finish the answer to be comparable.
        maxTokens: 1024, needsImage: false, effort: "low"),
      BenchPrompt(
        id: "reasoning",
        text:
          "Alice has 3 apples. Bob gives her 5 more. She eats 2. How many does she have? Show step by step.",
        maxTokens: 512, needsImage: false, effort: "medium"),
      BenchPrompt(
        id: "code_gen",
        text:
          "Write an optimized Python function to check if a binary tree is balanced. Include type annotations and docstring.",
        maxTokens: BenchRules.budget(for: "high"), needsImage: false, effort: "high"),
      BenchPrompt(
        id: "long_ctx_\(longContextK)k",
        text: _longContext(nonce: nonce, tokens: longContextK * 1000),
        maxTokens: BenchRules.budget(for: "high"), needsImage: false, effort: "high"),
      BenchPrompt(
        id: "vision",
        text:
          "Describe this image in detail: what application and GUI is shown, what metrics are displayed, and which model is selected?",
        maxTokens: 512, needsImage: true, effort: "medium"),
    ]
  }

  /// Long-context scenario: **code**, not prose. The previous filler was
  /// transformer-architecture trivia, which produced a "long context" number
  /// for a workload nobody actually runs. A coding benchmark should read code.
  enum LongContext {
    /// Prompt sizes offered, in thousands of tokens. 256K needs a server
    /// started with `--max-context 256K` (or auto); against the 128K cap
    /// these models ship with, the request is rejected rather than measured.
    static let options = [32, 64, 128, 256]
    /// Tokens of room left for the answer inside a given cap. Without this a
    /// 128K prompt against a 128K cap leaves nothing to decode into.
    static let outputReserve = 2_048

    /// **Measured on this corpus: 3.78 chars/token** (145 173 chars ->
    /// 38 442 prompt_tokens on Qwen3.8-27B, splash 1.1.0, idle server).
    ///
    /// Three wrong values preceded this one, all from estimating instead of
    /// measuring: 4.0 for prose delivered 32k as 26.7k, 3.4 for code delivered
    /// it as 24.3k, and 4.5 delivered it as 38.4k. Note a single earlier probe
    /// claimed 4.48 for this exact text and was **not reproducible** — so the
    /// token count is treated as approximate per model family, and the bench
    /// always displays the real `prompt_tokens` next to the requested size.
    /// Re-measure if the corpus or the model family changes.
    static let charsPerToken = 3.78
  }

  /// Three distinct, plausible Swift modules so the corpus is not one block
  /// repeated verbatim. Indexed copies are interleaved, each with a header, so
  /// the model sees varied structure rather than a wall of identical text.
  private static let corpus: [String] = [
    """
    import Foundation

    /// Sliding-window token accounting for a streaming engine. Keeps a
    /// bounded history so long prompts cannot grow memory without limit.
    public final class WindowLedger {
        public struct Entry {
            public let token: Int
            public let bytes: UInt64
            public let admittedAt: Date
        }

        private var entries: [Entry] = []
        private let capacity: Int
        private var evicted = 0

        public init(capacity: Int) {
            precondition(capacity > 0, "capacity must be positive")
            self.capacity = capacity
            entries.reserveCapacity(capacity)
        }

        public func admit(_ token: Int, bytes: UInt64) {
            entries.append(Entry(token: token, bytes: bytes,
                                 admittedAt: Date()))
            while entries.count > capacity {
                entries.removeFirst()
                evicted += 1
            }
        }

        public var resident: UInt64 {
            entries.reduce(0) { $0 &+ $1.bytes }
        }

        public var occupancy: Double {
            Double(entries.count) / Double(capacity)
        }

        public func drain() -> [Entry] {
            defer { entries.removeAll(keepingCapacity: true) }
            return entries
        }
    }
    """,
    """
    import Foundation

    /// Exponential backoff with full jitter. Jitter is not decoration: without
    /// it every client that failed together retries together.
    public struct Backoff {
        public let base: TimeInterval
        public let cap: TimeInterval
        private let jitter: (ClosedRange<Double>) -> Double

        public init(base: TimeInterval = 0.25, cap: TimeInterval = 30,
                    jitter: (ClosedRange<Double>) -> Double = { Double.random(in: $0) }) {
            self.base = base
            self.cap = cap
            self.jitter = jitter
        }

        public func delay(attempt: Int, random: Double? = nil) -> TimeInterval {
            guard attempt > 0 else { return jitter(0...base) }
            let exponential = min(cap, base * pow(2, Double(attempt - 1)))
            let unit = random ?? Double.random(in: 0...1)
            return jitter(0...exponential * unit)
        }

        public var schedule: [TimeInterval] {
            (0..<8).map { delay(attempt: $0) }
        }
    }
    """,
    """
    import Foundation

    /// Percentage over a sliding window, computed on the fly rather than by
    /// keeping every sample. Keeps memory flat at any window length.
    public struct RollingQuantiles {
        private var samples: [Double] = []
        private let window: Int

        public init(window: Int) {
            self.window = max(1, window)
            samples.reserveCapacity(self.window)
        }

        public mutating func push(_ value: Double) {
            samples.append(value)
            if samples.count > window { samples.removeFirst(samples.count - window) }
        }

        public var count: Int { samples.count }

        public func quantile(_ q: Double) -> Double? {
            guard !samples.isEmpty else { return nil }
            let sorted = samples.sorted()
            let clamped = min(max(q, 0), 1)
            let position = clamped * Double(sorted.count - 1)
            let lower = Int(position.rounded(.down))
            let upper = min(lower + 1, sorted.count - 1)
            let weight = position - Double(lower)
            return sorted[lower] * (1 - weight) + sorted[upper] * weight
        }

        public var p50: Double? { quantile(0.5) }
        public var p95: Double? { quantile(0.95) }

        public var spread: Double? {
            guard let lo = quantile(0), let hi = quantile(1) else { return nil }
            return hi - lo
        }
    }
    """,
  ]

  private static func _longContext(nonce: String, tokens: Int) -> String {
    let target = Int(Double(tokens) * LongContext.charsPerToken)
    var parts: [String] = []
    var size = 0
    var i = 0
    while size < target {
      let body = corpus[i % corpus.count]
      let chunk = """
        // MARK: - Module \(i)  (nonce \(nonce))
        \(body)
        """
      parts.append(chunk)
      size += chunk.count
      i += 1
    }
    // The nonce keeps a repeat run off the prefix cache; without it the
    // numbers come out better than reality and nothing distinguishes them.
    return """
      [nonce:\(nonce)]
      \(parts.joined(separator: "\n"))

      Based on the code above, in 3 sentences: what invariant do the three
      modules share about memory growth, and which one degrades first when the
      window is set too small?
      """
  }
}

// MARK: - Two-axis plan

// The configs axis carries `BenchPreset` — a named preset of server settings
// (BenchPreset.swift). Context size stays a run-wide picker: provisioned
// once per run. ANE is a per-point knob like the rest — a variant carries
// `aneEnabled`, and the run restores the server-wide setting when it ends.

/// One cell of the models × configs grid: the model to serve, measured under
/// one preset.
struct BenchPoint: Hashable {
  let model: String
  let config: BenchPreset
}

/// Where the run stands in the grid: the point in flight and its position.
/// Published beside `Phase` instead of inside it — `Phase.loading`'s shape is
/// what the existing views bind — so a two-axis UI can render
/// "model · config, n/m" from one value.
struct BenchPointProgress: Equatable {
  let point: BenchPoint
  /// 1-based, the same numbering `Phase.loading` carries.
  let index: Int
  let total: Int
}

// MARK: - Engine

@MainActor
final class BenchmarkEngine: ObservableObject {
  enum Phase: Equatable {
    case idle
    case loading(model: String, index: Int, total: Int)
    case running(model: String, prompt: String)
    case done
    case failed(String)
  }

  @Published private(set) var phase: Phase = .idle
  /// The measurement point in flight — (model, config) and its position among
  /// the run's points — or nil when no run is in flight.
  @Published private(set) var pointProgress: BenchPointProgress?
  @Published private(set) var results: [BenchResult] = []
  @Published private(set) var plan: [String] = []
  /// Set by the picker in BenchView. Not private(set): the view owns choosing it.
  @Published var imagePath: String?
  /// Long-context scenario size in thousands of tokens. Prompt size is a
  /// property of the machine and the model, not of a scenario.
  @Published var longContextK: Int = BenchRules.LongContext.options[0]
  /// Whether the ANE intent the run-level picker holds (`false` =
  /// `--disable-ane`). No longer provisioned run-wide — ANE travels per
  /// point (`BenchPreset.aneEnabled`) — so this value only stamps the run's
  /// parameter key; the *measured* state each point carries (the engine's
  /// own verdict in `aneStates`) is what the results are stamped with.
  @Published var aneEnabled: Bool = true
  /// The ANE state each model's engine reported, model → stamp. Ground truth
  /// for the results on screen: a run requested `on` may still measure `off`
  /// on a model the engine finds no gain in.
  @Published private(set) var aneStates: [String: String] = [:]
  /// When the results on screen were measured. Set from the loaded history and
  /// from a fresh run, so the table always says whether it is live or restored.
  @Published private(set) var lastRunAt: Date?
  /// Every stored run, newest first. One entry per parameter set — re-running
  /// the same set replaces it rather than stacking copies.
  @Published private(set) var runs: [BenchHistory] = []
  /// Which stored run is on screen. `finishedAt` is the selection token: it is
  /// unique per run and needs no separate index.
  @Published private(set) var selectedRunAt: Date?
  /// Set of installed model IDs chosen to run in the benchmark.
  @Published var selectedModels: Set<String> = []
  /// The selection the bench chose for the user. Cleared on the first manual
  /// edit, so a late scan never re-adds a model the user left out.
  var autoSelected: Set<String>?
  private var localModelsObserver: NSObjectProtocol?
  /// The selectable presets. Saved presets are gone — `Default` is the only
  /// preset that exists — and the results-side "Re-run with…" still resolves
  /// a legacy run's recorded config ids against this list.
  var presets: [BenchPreset] { [BenchPreset.defaultPreset] }

  private let config: ConfigStore
  private let process: SplashProcess
  private let stats: StatsModel
  private let history: ModelStats
  private let client = SplashClient()
  private var task: Task<Void, Never>?
  private var cancelled = false
  /// Prompt text per scenario for the run in flight, saved with the results so
  /// the inspector can show what was actually asked.
  private var runPrompts: [String: String] = [:]
  /// The presets the run in flight varies. One entry on the picker's path
  /// (today's only caller); more on a two-axis run. `saveReport` keys the
  /// stored run with them.
  private var runPresets: [BenchPreset] = []
  /// How many measurement points the run in flight holds. Per-model variant
  /// lists make this differ from models × presets, so the archive carries
  /// the real count rather than a product.
  private var runPointCount = 0
  /// The spawn knobs at the start of the run (including `disableAne`) and
  /// the per-model profiles the model switches capture into — the settings a
  /// finished or cancelled run puts back. nil outside a run.
  private var originalKnobs: BenchKnobs?
  private var originalProfiles: [String: ModelProfile]?
  /// Power mode at the start of the run. Probed once (it has a 60 s cache) and
  /// stored with the results, because "which power mode was this measured under"
  /// is part of what makes a throughput number mean something.
  private var runPowerMode = "unknown"
  /// The active serving model before the benchmark was started, remembered so
  /// it can be restored if it was not the last model in the benchmark run.
  private var originalServingModel: String?
  /// The `--max-context` a run replaced, or nil when it replaced nothing. nil
  /// is the common case: only a scenario bigger than the configured cap
  /// provisions one, so a 32K/64K/128K run leaves the server exactly as it
  /// found it and needs no restore restart.
  private var originalMaxContext: String?

  init(config: ConfigStore, process: SplashProcess, stats: StatsModel, history: ModelStats) {
    self.config = config
    self.process = process
    self.stats = stats
    self.history = history
    // The picker mirrors the saved value, so an untouched Run behaves exactly
    // as today and two back-to-back runs are comparable by default.
    aneEnabled = !config.config.disableAne
    // The runs are already on disk by the time this runs, so the results table
    // is populated before the user opens the Statistics tab. Cleared by
    // `run()`, which means "these numbers are about to be replaced".
    let archive = BenchArchive.load()
    runs = archive.runs
    if let latest = archive.latest { load(latest) }
    syncAvailableModels()
    localModelsObserver = NotificationCenter.default.addObserver(
      forName: ModelCatalog.localModelsDidChange, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.adoptLateModels() }
    }
  }

  deinit {
    if let localModelsObserver { NotificationCenter.default.removeObserver(localModelsObserver) }
  }

  /// Synchronizes selectedModels against the currently selectable models in ModelCatalog.
  func syncAvailableModels() {
    let available = ModelCatalog.selectable()
    if selectedModels.isEmpty {
      selectedModels = Set(available)
      autoSelected = selectedModels
    } else {
      let filtered = selectedModels.intersection(Set(available))
      selectedModels = filtered.isEmpty ? Set(available) : filtered
    }
  }

  /// The Hub-cache scan runs in the background, so the launch list names
  /// only prepared models. Until the user edits the selection, adopt the
  /// fuller list when it lands.
  func adoptLateModels() {
    let available = Set(ModelCatalog.selectable())
    guard let autoSelected, selectedModels == autoSelected, autoSelected != available
    else { return }
    selectedModels = available
    self.autoSelected = available
  }

  // MARK: - Preset editor support

  /// The binary gate the editor's KV menu applies: `nvfp4` is offered only
  /// when the splash binary carries it. The Qwen4-family gate is per-model
  /// and lives in `resolvePreset`, which skips at run time the points a
  /// preset cannot honour.
  var supportsNVFP4: Bool { process.supportsNVFP4 }

  /// The same binary gate for `q4_gs32_zpf16` (Muse Glimmer, splash 1.9.1+).
  var supportsQ4KV: Bool { process.supportsQ4KV }

  /// The loop adapter folders the editor offers — never one the server would
  /// crash on: every entry passes `LaunchArguments.sanitizedLoopAdapter`, the
  /// same gate Settings and the launch path use. Two places the app knows
  /// adapters live: the folder Settings has set, and the download directory
  /// Settings' instructions point at. A folder that no longer validates
  /// drops out of the list.
  var knownLoopAdapters: [String] {
    var found: [String] = []
    if let current = LaunchArguments.sanitizedLoopAdapter(config.config.loopAdapter) {
      found.append(current)
    }
    let root = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Application Support/SplashControl/loop-adapters")
    for path in BenchmarkEngine.loopAdaptersIn(root) where !found.contains(path) {
      found.append(path)
    }
    return found
  }

  /// Every folder under `root` holding a loop adapter manifest, up to four
  /// levels deep — the shape Settings' download command lands
  /// (`loop-adapters/qwen4-t3/mlx/default_t3`). Pure, so the scan is
  /// testable without a config or a live folder.
  nonisolated static func loopAdaptersIn(_ root: URL) -> [String] {
    var found: [String] = []
    func collect(_ url: URL, depth: Int) {
      guard depth > 0,
        let entries = try? FileManager.default.contentsOfDirectory(
          at: url, includingPropertiesForKeys: nil)
      else { return }
      for entry in entries {
        var isDir: ObjCBool = false
        guard
          FileManager.default.fileExists(atPath: entry.path, isDirectory: &isDir),
          isDir.boolValue
        else { continue }
        guard
          FileManager.default.fileExists(
            atPath: entry.appendingPathComponent("loop_adapter_mlx.json").path)
        else {
          collect(entry, depth: depth - 1)
          continue
        }
        if let valid = LaunchArguments.sanitizedLoopAdapter(entry.path), !found.contains(valid) {
          found.append(valid)
        }
      }
    }
    collect(root, depth: 4)
    return found.sorted()
  }

  /// Puts a stored run on screen. Shared by the launch path and the picker, so
  /// switching between parameter sets goes through exactly one path.
  private func load(_ saved: BenchHistory) {
    results = saved.results.map { r in
      var row = r
      if row.metrics.memoryGiB == nil {
        row.metrics.memoryGiB = Self.estimatedMemory(for: r.model, promptID: r.promptID)
      }
      return row
    }
    plan = saved.plan
    longContextK = saved.longContextK
    runPrompts = saved.prompts
    aneStates = saved.aneStates ?? [:]
    lastRunAt = saved.finishedAt
    selectedRunAt = saved.finishedAt
    SplashLog.shared.log(
      "bench_history_loaded rows=\(saved.results.count) "
        + "at=\(SplashLog.stamp.string(from: saved.finishedAt))")
  }

  /// Re-point the picker at the saved value. The bench never writes the
  /// Settings toggle (the restore puts it back), so the config is the only
  /// thing that can make the preselection stale — a Settings flip done while
  /// the Benchmark tab is open. Called when the tab appears.
  func syncAneEnabled() {
    aneEnabled = !config.config.disableAne
  }

  /// Switch which stored parameter set is on screen.
  func selectRun(at finishedAt: Date?) {
    guard let finishedAt, let run = runs.first(where: { $0.finishedAt == finishedAt }) else {
      return
    }
    load(run)
  }

  /// Models that produced rows in the run on screen.
  private var measuredModelCount: Int {
    plan.filter { m in results.contains { $0.model == m } }.count
  }

  /// Scenarios the run on screen measures. The issued prompts are the source of
  /// truth, so a stored run is judged by the rules it ran under rather than by
  /// today's rule set. Floored at 1 so that with no run on screen nothing can
  /// read as complete.
  var scenarioCount: Int { max(runPrompts.count, 1) }

  /// The scenario ids the run on screen issued, sorted — the source of truth
  /// for what a measurement point is expected to produce. Every point issues
  /// the run's set: the context size is a run-wide picker, not a per-point
  /// knob.
  var runScenarioIDs: [String] { runPrompts.keys.sorted() }

  /// Header badge. **Never empty and never conditional**: with no run it says
  /// so, because a badge that vanishes takes the header's layout with it —
  /// switching to an unmeasured context size used to collapse the whole row.
  var lastRunBadgeText: String {
    guard let at = lastRunAt else {
      return "No benchmark recorded for \(longContextK)K context"
    }
    let stamp = SplashLog.stamp.string(from: at)
      .replacingOccurrences(of: "T", with: " ").prefix(19)
    let run = runs.first(where: { $0.finishedAt == at })
    var text = "Last run: \(stamp)"
    // A multi-preset run has no single config to claim: the badge names its
    // preset count, as the stored-run label does. A single-preset run keeps
    // naming the run-wide context size.
    if let count = run?.params?.configIds?.count, count > 1 {
      text += " · \(count) configs"
    } else {
      text += " · \(longContextK)K ctx"
    }
    text += " · \(measuredModelCount) models"
    if let ane = run?.aneSummary {
      text += " · ANE \(ane)"
    }
    return text
  }

  /// Label for the stored-run menu. Falls back to a count so the trigger can
  /// never render blank when nothing is selected.
  var selectedRunSummary: String {
    guard let at = selectedRunAt,
      let run = runs.first(where: { $0.finishedAt == at })
    else {
      return runs.isEmpty ? "No saved runs" : "Saved Runs (\(runs.count))"
    }
    return run.humanSummary
  }

  /// Move the context picker. The numbers on screen always belong to the
  /// context size shown next to them: if nothing was measured there, the
  /// results are cleared rather than left reading as a run that never
  /// happened (the header badge claims "<N>K ctx" from `longContextK`, and
  /// `long_ctx_32k` rows under a 64K picker is exactly the false claim).
  func setLongContext(_ newK: Int) {
    guard longContextK != newK else { return }
    longContextK = newK
    if let match = Self.run(forContextK: newK, in: runs) {
      load(match)
    } else {
      results = []
      lastRunAt = nil
      selectedRunAt = nil
      // Nothing was measured here, so the finished run is no longer on
      // screen: `.done` would claim results exist for a context size that
      // has none.
      if phase == .done { phase = .idle }
    }
  }

  /// Forgets the run on screen — from memory and from the archive. The next
  /// stored run at the current context size takes its place; with nothing
  /// left, the view falls back to its empty state.
  func deleteCurrentRun() {
    guard let at = selectedRunAt else { return }
    var archive = BenchArchive.load()
    archive.runs.removeAll { $0.finishedAt == at }
    archive.save()
    runs = archive.runs
    SplashLog.shared.log(
      "bench_run_deleted at=\(SplashLog.stamp.string(from: at)) "
        + "stored_sets=\(runs.count)")
    if let next = Self.run(forContextK: longContextK, in: runs) ?? runs.first {
      selectRun(at: next.finishedAt)
    } else {
      results = []
      lastRunAt = nil
      selectedRunAt = nil
      phase = .idle
      plan = []
    }
  }

  /// Wipes every stored run. The archive is written empty rather than deleted:
  /// `BenchArchive.load` imports the pre-archive single-run file whenever the
  /// archive is missing, so removing the file would resurrect that baseline.
  func clearAllHistory() {
    BenchArchive(runs: []).save()
    runs = []
    results = []
    lastRunAt = nil
    selectedRunAt = nil
    phase = .idle
    plan = []
    SplashLog.shared.log("bench_history_cleared")
  }

  /// Newest run measured at `k`, or nil. `runs` is newest-first, so the first
  /// match is the newest. Pure, so the rule is testable without a live server
  /// — the same treatment `plan(installed:selected:)` gets.
  nonisolated static func run(forContextK k: Int, in runs: [BenchHistory]) -> BenchHistory? {
    runs.first { $0.longContextK == k }
  }

  /// Known baseline memory footprints for models measured in ARCHITECTURE.md § 4.7, used
  /// to populate loaded runs recorded before memory tracking was added.
  static func estimatedMemory(for model: String, promptID: String) -> Double? {
    let isLong = promptID.contains("long_ctx")
    let m = model.lowercased()
    if m.contains("35b") {
      return isLong ? 24.8 : 22.4
    } else if m.contains("27b") && m.contains("qwen") {
      return isLong ? 20.6 : 17.8
    } else if m.contains("bonsai") || m.contains("pq2") {
      return isLong ? 11.4 : 10.4
    }
    return isLong ? 18.0 : 15.0
  }

  /// The prompt text for a scenario in the current (or loaded) run.
  func promptText(_ id: String) -> String? { runPrompts[id] }

  /// Ordered by display name, matching the setup rows; the engine restores
  /// the model in service after the run.
  private func buildPlan() -> [String] {
    BenchmarkEngine.plan(
      installed: ModelCatalog.selectable(),
      selected: selectedModels)
  }

  /// The run order of the current selection — the very `buildPlan()` a run
  /// starts with, so the setup's MODELS chips number models in the order the
  /// run will measure them. Cheap enough to recompute per body: a set
  /// intersection and a name sort over the selectable list.
  var plannedModels: [String] { buildPlan() }

  /// The settings `model` actually runs with: its per-model profile, else
  /// the global setting where the model supports the knob, else the server
  /// default. The Baseline chip and the quick-variant menu read from here.
  func baselineSettings(for model: String) -> BenchModelSettings {
    BenchModelSettings.resolve(model: model, config: config.config)
  }

  /// The Baseline point's summary for `model`, from the settings that model
  /// actually runs with (`BenchModelSettings.resolve`), in the preset
  /// summary's wording ("loop off · kv int8"). A knob the model
  /// does not support (`BenchKnob.supportedKnobs`) is left out — its loop
  /// state and ANE state are not this model's to vary.
  func baselineSummary(for model: String) -> String {
    Self.baselineSummary(for: model, config: config.config)
  }

  /// Pure core of `baselineSummary(for:)`, so the wording is testable
  /// without a live config or server.
  nonisolated static func baselineSummary(for model: String, config: SplashConfig) -> String {
    let settings = BenchModelSettings.resolve(model: model, config: config)
    let supported = BenchKnob.supportedKnobs(for: model)
    var parts: [String] = []
    if supported.contains(.loop) {
      parts.append(
        BenchPreset.loopWord(enabled: settings.loopAdapterEnabled, adapter: settings.loopAdapter))
    }
    parts.append("kv \(settings.kvFormat)")
    if supported.contains(.ane) {
      parts.append(settings.disableAne ? "ane off" : "ane on")
    }
    return parts.joined(separator: " · ")
  }

  /// The models a run measures, in display-name order — the order the setup's
  /// chips show, so badge numbers and the run cannot disagree. The model in
  /// service is measured where its name falls; the engine returns to it
  /// afterwards through `restoreServingModelIfNeeded`.
  nonisolated static func plan(
    installed: [String],
    selected: Set<String>? = nil
  ) -> [String] {
    let pool = selected.map { s in installed.filter { s.contains($0) } } ?? installed
    return ModelCatalog.sortedByDisplayName(pool)
  }

  /// The measurement points of a per-model variant plan, in run order: each
  /// model's Baseline (`BenchPreset.defaultPreset`) first, then that model's
  /// variants, models in the given order.
  ///
  /// A variant the model cannot honour — it sets a knob `BenchKnob.
  /// supportedKnobs(for:)` does not list for it — or one that duplicates the
  /// Baseline is filtered out, never a precondition failure; the filtered
  /// variants come back beside the points so the caller can log or surface
  /// them.
  ///
  /// Why model-major. No grouping wins on restart *count*: neighbouring
  /// points are distinct cells, so every step of any walk moves at least one
  /// axis, and a moved axis costs one re-spawn (the preset knobs — loop
  /// adapter, KV format, ANE — are spawn arguments, a model change
  /// re-spawns through the tray's sink). What the grouping decides is *when*
  /// the config axis moves: model-major moves it inside one model's block,
  /// where a preset whose knobs the model's settings already carry costs no
  /// re-spawn at all. Model-major also keeps each model's points as nearest
  /// thermal neighbours — the comparison the config axis exists for — and
  /// leaves the model axis exactly as the caller ordered it.
  nonisolated static func points(
    modelPlan: [(model: String, variants: [BenchPreset])]
  ) -> (points: [BenchPoint], rejected: [(model: String, preset: BenchPreset)]) {
    var points: [BenchPoint] = []
    var rejected: [(model: String, preset: BenchPreset)] = []
    for (model, variants) in modelPlan {
      points.append(BenchPoint(model: model, config: .defaultPreset))
      let supported = BenchKnob.supportedKnobs(for: model)
      for variant in variants {
        guard variant.id != BenchPreset.defaultPreset.id else { continue }
        guard variant.usedKnobs.isSubset(of: supported) else {
          rejected.append((model: model, preset: variant))
          continue
        }
        points.append(BenchPoint(model: model, config: variant))
      }
    }
    return (points, rejected)
  }

  /// Whether a run stamps its rows with the config they were measured under.
  /// Only a run that varies presets does: a single-preset run's rows, row ids
  /// and archive entry stay in the per-model shape the views render without
  /// blocks, so its results keep `config: nil`.
  nonisolated static func stampsConfigs(configCount: Int) -> Bool {
    configCount > 1
  }

  /// The setup "Re-run with…" pre-fills from a stored run: its models and the
  /// preset set it measured. A multi-preset run carries its presets in the row
  /// stamps — the snapshots as measured, so a preset renamed or deleted since
  /// keeps its recorded knobs. Otherwise the run-level preset ids resolve
  /// against `presetsAvailable`, falling back to `Default` for ids no longer
  /// present or a legacy run that recorded none.
  /// Pure, so the mapping is testable without an archive on disk.
  nonisolated static func rerunSetup(
    from run: BenchHistory, presetsAvailable: [BenchPreset]
  ) -> (models: [String], presets: [BenchPreset]) {
    var presets: [BenchPreset] = []
    for r in run.results {
      guard let preset = r.config?.preset, !presets.contains(preset) else { continue }
      presets.append(preset)
    }
    if presets.isEmpty {
      let ids = run.params?.configIds ?? []
      presets = ids.compactMap { id in presetsAvailable.first { $0.id == id } }
      if presets.isEmpty { presets = [BenchPreset.defaultPreset] }
    }
    return (run.plan, presets)
  }

  /// The point's preset resolved against one model's settings, or the reason
  /// the point cannot honour it. Pure — no config, no server — so the gating
  /// rules are testable without either.
  ///
  /// The gates follow the app's own: the loop adapter exists only over a
  /// Looped-Qwen4 target (`SplashConfig.isQwen4Family`, the family gate the
  /// Settings row uses) over a folder the launch path accepts
  /// (`LaunchArguments.sanitizedLoopAdapter`), on a binary that advertises the
  /// flag — and a preset that asks for `nvfp4` KV needs a binary and
  /// target that carry it, and an ANE knob a binary that takes
  /// `--disable-ane` (1.3.0+; the per-model family gate lives in
  /// `BenchKnob.supportedKnobs`, which the point builder filters through). A
  /// point that cannot honour its preset is marked skipped by the caller; the
  /// run never measures a config the engine did not run. Knobs the preset
  /// leaves unset are not gated: "leave as current" is kept as it stands, and
  /// the launch path's own gates already omit a flag the binary or target
  /// refuses.
  nonisolated static func resolvePreset(
    _ preset: BenchPreset, model: String, base: BenchKnobs,
    loopAdapterSupported: Bool, nvfp4Supported: Bool, q4KVSupported: Bool,
    aneSupported: Bool
  ) -> (knobs: BenchKnobs, skip: String?) {
    var knobs = base
    if preset.loopAdapterEnabled == true {
      guard SplashConfig.isQwen4Family(model) else {
        return (base, "loop adapter needs a Looped-Qwen4 target")
      }
      guard LaunchArguments.sanitizedLoopAdapter(preset.loopAdapter ?? base.loopAdapter) != nil
      else {
        return (base, "loop adapter folder is missing or has no manifest")
      }
      guard loopAdapterSupported else {
        return (base, "this splash binary has no --loop-adapter (needs 1.7.7+)")
      }
    }
    if preset.kvFormat == "nvfp4",
      !(SplashConfig.isQwen4Family(model) && nvfp4Supported)
    {
      return (base, "kv nvfp4 needs a Qwen4-family target on splash 1.8.0+")
    }
    if preset.kvFormat == "q4_gs32_zpf16",
      !(SplashConfig.isMuseGlimmer(model) && q4KVSupported)
    {
      return (base, "kv q4_gs32_zpf16 needs a Muse Glimmer target on splash 1.9.1+")
    }
    if preset.aneEnabled != nil {
      guard aneSupported else {
        return (base, "this splash binary has no --disable-ane (needs 1.3.0+)")
      }
    }
    knobs.kvFormat = preset.kvFormat ?? base.kvFormat
    knobs.loopAdapterEnabled = preset.loopAdapterEnabled ?? base.loopAdapterEnabled
    knobs.loopAdapter = preset.loopAdapter ?? base.loopAdapter
    knobs.disableAne = preset.aneEnabled.map { !$0 } ?? base.disableAne
    return (knobs, nil)
  }

  var canRun: Bool {
    (phase == .idle || phase == .done) && !selectedModels.isEmpty
  }

  /// The serving model differs from the configured one, so a run would
  /// measure something other than what the config names.
  var modelMismatch: Bool {
    guard let serving = stats.latest?.instance?.model
    else { return false }
    return serving != config.config.model
  }

  /// The pre-run banner's text: the config names one model, the server serves
  /// another. Read from the live `/status`, never stored in `phase` — a stored
  /// copy outlived the mismatch it described (issue #92).
  var mismatchBanner: String? {
    // Idle or done only: mid-run the bench switches models itself, so the
    // banner would report a failure while the switch is merely in progress.
    guard modelMismatch, phase == .idle || phase == .done else { return nil }
    return Self.mismatchText(
      configured: config.config.model, serving: stats.latest?.instance?.model)
  }

  /// Pure form, so the wording is testable without a live server.
  nonisolated static func mismatchText(configured: String, serving: String?) -> String {
    "Config says \(ModelCatalog.displayName(for: configured)) but the server is running \(ModelCatalog.displayName(for: serving ?? "?")) — use Hard Restart in the menu first."
  }

  /// The picker's path: the `Default` preset — no overrides — so the run
  /// measures the settings and pickers exactly as they stand.
  func run() {
    run(presets: [BenchPreset.defaultPreset])
  }

  /// Runs the models × presets selection: every selected model's Baseline
  /// first, then the presets, in `run(plan:)`'s order.
  func run(presets: [BenchPreset]) {
    run(plan: buildPlan().map { (model: $0, variants: presets) })
  }

  /// Runs a per-model variant plan: each model's Baseline (`BenchPreset.
  /// defaultPreset` — the settings as they stand) first, then that model's
  /// variants, models in the given order. A variant using a knob the model
  /// does not support is filtered out and returned beside the run — a
  /// rejection is a dropped point and a log line, never a precondition
  /// failure. Every point's rows are stamped with the preset it was measured
  /// under (a single-preset run stamps none, see `stampsConfigs`).
  ///
  /// Context size stays run-wide: provisioned once here, from the picker,
  /// exactly as it was before the config axis existed. ANE is per-point
  /// (`BenchPreset.aneEnabled`), written like the other knobs in `execute`
  /// and restored with them. The settings a run must put back — the knob
  /// fields and the per-model profiles — are snapshotted here.
  @discardableResult
  func run(
    plan modelPlan: [(model: String, variants: [BenchPreset])]
  ) -> [(model: String, preset: BenchPreset)] {
    guard !modelMismatch else { return [] }
    guard canRun else { return [] }
    let resolution = BenchmarkEngine.points(modelPlan: modelPlan)
    guard !resolution.points.isEmpty else { return resolution.rejected }
    results = []
    aneStates = [:]
    lastRunAt = nil
    cancelled = false
    pointProgress = nil
    // Remember the active model before running so it can be restored if needed.
    originalServingModel = stats.latest?.instance?.model ?? config.config.model
    // The settings the run must put back: the spawn knobs and the per-model
    // profiles the model switches capture into. Snapshotted before the first
    // write, so the restore puts back what the run found.
    originalKnobs = BenchKnobs(config.config)
    originalProfiles = config.config.profilesByModel
    // Real requests, synthetic prompts: keep them out of the serving history.
    history.isSuppressed = true
    let models = modelPlan.map { $0.model }
    self.plan = models
    // The run's distinct presets, in first-appearance order — the Baseline
    // first, so a Baseline-only run keeps the single-preset (unstamped)
    // shape and any variant run stamps its rows.
    var presetsSeen: [BenchPreset] = []
    for point in resolution.points where !presetsSeen.contains(point.config) {
      presetsSeen.append(point.config)
    }
    runPresets = presetsSeen
    runPointCount = resolution.points.count
    let nonce = String(UUID().uuidString.prefix(8))
    // One prompt set: the long-context size is a run-wide picker, so every
    // point issues the same scenarios.
    let prompts = BenchRules.prompts(nonce: nonce, longContextK: longContextK)
    runPrompts = Dictionary(uniqueKeysWithValues: prompts.map { ($0.id, $0.text) })
    // Run-wide provisioning, once: the context cap. ANE travels per point.
    provisionContextIfNeeded()
    let points = resolution.points
    task = Task { [weak self] in
      await self?.execute(points: points, nonce: nonce)
    }
    for rejected in resolution.rejected {
      SplashLog.shared.log(
        "bench_variant_rejected model=\(rejected.model) preset=\(rejected.preset.id)")
    }
    return resolution.rejected
  }

  /// Context cap this run needs: the long-context scenario, never below what
  /// the user configured.
  private var neededContextK: Int {
    Self.neededContextK(scenarioK: longContextK, configured: config.config.maxContext)
  }

  /// **A raise, never a cut.** Capping a 32K scenario at 32K would shrink the
  /// KV plan for every *other* scenario in the same run, so the short-prompt
  /// memory numbers would stop being comparable with the stored baseline they
  /// share a parameter key with — and a 128K prompt against a 128K cap leaves
  /// nothing to decode into (`BenchRules.LongContext.outputReserve`). Pure, so
  /// the rule is checkable without a server.
  nonisolated static func neededContextK(scenarioK: Int, configured: String?) -> Int {
    max(scenarioK, contextK(configured) ?? 0)
  }

  /// "128K" → 128. Nil for blank or unparseable, which the server reads as its
  /// own ceiling and which therefore needs no provisioning.
  nonisolated static func contextK(_ raw: String?) -> Int? {
    guard let raw, let k = Int(raw.prefix(while: { $0.isNumber })), k > 0 else { return nil }
    return k
  }

  /// Raises `--max-context` for the run in flight, remembering what to put
  /// back. Reaches the engine through the first model's forced `hardRestart`
  /// in `execute` — the flag is a spawn argument, so writing the config does
  /// not by itself change the running server.
  ///
  /// **A raise, never a cut** (see `neededContextK`): a run whose scenario the
  /// saved cap already covers moves nothing, so it leaves the server exactly
  /// as it found it and needs no restore restart.
  private func provisionContextIfNeeded() {
    let wanted = neededContextK
    let current = Self.contextK(config.config.maxContext)
    guard let current, current < wanted else {
      SplashLog.shared.log(
        "bench_context_cap_enough cap="
          + (current.map { "\($0)K" } ?? "auto") + " need=\(wanted)K")
      return
    }
    originalMaxContext = config.config.maxContext
    config.config.maxContext = "\(wanted)K"
    SplashLog.shared.log("bench_context_provisioned from=\(current)K to=\(wanted)K")
  }

  /// Puts the cap back and re-spawns, so the engine actually runs with it
  /// rather than merely being configured for it.
  ///
  /// No-op for a run that provisioned nothing, and safe to call twice: the
  /// value is taken *before* the first `await`, so `cancel()` racing the end of
  /// `execute` cannot restart the server twice.
  private func restoreContextIfNeeded() async {
    guard let orig = originalMaxContext else { return }
    originalMaxContext = nil
    config.config.maxContext = orig
    SplashLog.shared.log("bench_context_restored to=\(orig)")
    if let serving = stats.latest?.instance?.model {
      await process.hardRestart(serving: serving, force: true)
    }
  }

  /// The stamp a run carries per model: the engine's own verdict, with the
  /// share attached while splitting (`reason` stays out — free text).
  nonisolated static func aneLabel(_ a: StatusDTO.AneFfn) -> String {
    guard let state = a.state else { return "unreported" }
    if state == "split", let share = a.share {
      return String(format: "split %.0f%%", share * 100)
    }
    return state
  }

  /// The archive key for one measured ANE verdict: the bare model for a
  /// single-preset run — the per-model shape, so old archives decode
  /// unchanged — or "model|preset" for a multi-preset run's per-point
  /// verdicts: a preset's knobs (the loop adapter, the ANE split) change
  /// what the engine computes, so a model-keyed map would keep only its last
  /// point's verdict.
  nonisolated static func aneStateKey(model: String, preset: BenchPreset?) -> String {
    guard let preset else { return model }
    return "\(model)|\(preset.id)"
  }

  /// Restores the original serving model if the benchmark finished or was cancelled
  /// on a model different from the one that was serving before the benchmark started.
  private func restoreServingModelIfNeeded() async {
    guard let orig = originalServingModel else { return }
    originalServingModel = nil
    let currentServing = stats.latest?.instance?.model ?? config.config.model
    guard currentServing != orig else { return }
    config.setModel(orig)
    SplashLog.shared.log("bench_serving_model_restored to=\(orig)")
    await process.hardRestart(serving: orig, force: true)
  }

  /// Puts the knob fields back to the base the next model switch expects:
  /// the active model's saved profile (the three profile fields) and the
  /// run-start `--disable-ane` (server-wide, never captured into a
  /// profile). No re-spawn — this only keeps `setModel`'s capture from ever
  /// writing a preset override into the outgoing model's profile.
  private func resetPresetKnobs() {
    guard originalKnobs != nil else { return }
    let profile = config.config.profilesByModel[config.config.model] ?? ModelProfile()
    profile.apply(to: &config.config)
    if let disableAne = originalKnobs?.disableAne {
      config.config.disableAne = disableAne
    }
  }

  /// Writes the resolved knobs over the base, field by field, only where
  /// they differ — an unchanged field must not churn the config sink.
  private func writePresetKnobs(_ knobs: BenchKnobs, over base: BenchKnobs) {
    if knobs.kvFormat != base.kvFormat { config.config.kvFormat = knobs.kvFormat }
    if knobs.loopAdapter != base.loopAdapter { config.config.loopAdapter = knobs.loopAdapter }
    if knobs.loopAdapterEnabled != base.loopAdapterEnabled {
      config.config.loopAdapterEnabled = knobs.loopAdapterEnabled
    }
    if knobs.disableAne != base.disableAne { config.config.disableAne = knobs.disableAne }
  }

  /// Puts the run's settings back: the per-model profiles exactly as the run
  /// found them (the model switches' captures during the run must not keep)
  /// and the knob fields from the run-start snapshot. Re-spawns only when a
  /// knob moved, so the engine runs with the restored settings and not merely
  /// the saved ones. Called after the serving-model restore — the snapshot
  /// must land after the run's last `setModel`, whose profile apply would
  /// otherwise overwrite it.
  private func restorePresetStateIfNeeded() async {
    guard let knobs = originalKnobs else { return }
    let moved = BenchKnobs(config.config) != knobs
    let profiles = originalProfiles
    originalKnobs = nil
    originalProfiles = nil
    if let profiles { config.config.profilesByModel = profiles }
    config.config.kvFormat = knobs.kvFormat
    config.config.loopAdapter = knobs.loopAdapter
    config.config.loopAdapterEnabled = knobs.loopAdapterEnabled
    config.config.disableAne = knobs.disableAne
    SplashLog.shared.log("bench_presets_restored moved=\(moved)")
    if moved, let serving = stats.latest?.instance?.model {
      await process.hardRestart(serving: serving, force: true)
    }
  }

  func cancel() {
    cancelled = true
    task?.cancel()
    history.isSuppressed = false
    saveReport()
    if case .failed = phase {} else { phase = .idle }
    pointProgress = nil
    Task { [weak self] in
      // The reset first: `restoreServingModelIfNeeded` switches models, and
      // the switch captures the active settings into the outgoing profile.
      self?.resetPresetKnobs()
      await self?.restoreServingModelIfNeeded()
      await self?.restoreContextIfNeeded()
      await self?.restorePresetStateIfNeeded()
    }
  }

  private func execute(points: [BenchPoint], nonce: String) async {
    defer { history.isSuppressed = false }
    runPowerMode = PowerMode.name(await PowerMode.current())
    let stamps = BenchmarkEngine.stampsConfigs(configCount: runPresets.count)
    for (i, point) in points.enumerated() {
      if cancelled { return }
      let model = point.model
      pointProgress = BenchPointProgress(point: point, index: i + 1, total: points.count)
      phase = .loading(model: model, index: i + 1, total: points.count)

      // Undo the previous point's overrides before the model switch below:
      // `setModel` captures the active settings into the outgoing model's
      // profile, and a capture must never see a preset override.
      resetPresetKnobs()

      let loadStart = Date()
      if i == 0 {
        // Force a cold engine for the first point. Setting config.model only
        // restarts when the value actually *changes*, so a single installed
        // model would leave the bench
        // measuring an already-warm process. There is no cache-clear endpoint
        // in splash, so a fresh `splash serve` process is the only way to
        // start from an empty KV cache. The forced restart below also applies
        // the run-wide provisioning and the first point's preset —
        // load-bearing for a 256K scenario, without which every long-context
        // row would come back `context_length_exceeded` against the old cap.
        config.setModel(model)
      } else if model != points[i - 1].model {
        // The tray's config sink re-spawns on a model change; its spawn reads
        // the preset knobs written below — one restart covers both axes.
        config.setModel(model)
      }

      // This point's preset, resolved against the settings the switch left
      // for this model. A point whose model cannot honour the preset is
      // marked, not measured: the run never claims a config the engine did
      // not run.
      let base = BenchKnobs(config.config)
      let resolution = BenchmarkEngine.resolvePreset(
        point.config, model: model, base: base,
        loopAdapterSupported: process.supportsLoopAdapter,
        nvfp4Supported: process.supportsNVFP4, q4KVSupported: process.supportsQ4KV,
        aneSupported: process.supportsDisableAne)
      if let skip = resolution.skip {
        results.append(
          BenchResult(
            model: model, promptID: "—",
            effort: BenchRules.reasoningEffort,
            config: stamps ? paramKey(preset: point.config) : nil, order: i,
            metrics: BenchMetrics(skipped: skip)))
        SplashLog.shared.log(
          "bench_point_skipped model=\(model) preset=\(point.config.id) skip=\(skip)")
        continue
      }
      // The preset's knobs, written before the restart that has to pick them
      // up: all are spawn arguments, so a written value reaches the engine
      // only through a re-spawn.
      writePresetKnobs(resolution.knobs, over: base)
      let moved = resolution.knobs != base
      // The stamp this point's rows carry: the run's plan, the live settings
      // as this point's writes left them, and the preset this point varies.
      let stamp = stamps ? paramKey(preset: point.config) : nil

      if i == 0 {
        await process.hardRestart(serving: model, force: true)
      } else if model == points[i - 1].model && moved {
        // Same model, spawn-time knobs moved: only an explicit re-spawn puts
        // the new values under the engine.
        await process.hardRestart(serving: model, force: true)
      }
      guard await waitUntilReady(model: model) else {
        if cancelled { return }
        results.append(
          BenchResult(
            model: model, promptID: "—",
            effort: BenchRules.reasoningEffort,
            config: stamp,
            order: i, metrics: BenchMetrics(error: "load timeout")))
        continue
      }
      let loadSeconds = Date().timeIntervalSince(loadStart)
      let loadMemory: Double? = (stats.latest?.memoryActual?.currentBytes).map {
        Double($0) / 1_073_741_824
      }
      // Ground truth for the stamp: the same /status snapshot that reported
      // ready carries the engine's ANE verdict for this model. Per model on
      // purpose — the split is calibrated per Mac+model+build, so one plan
      // can honestly hold "split 41%" and "off" at once. A multi-preset run
      // keys its verdicts per (model, preset) point: the loop adapter changes
      // what the engine computes, and a model-keyed entry would keep only the
      // last point's verdict for every preset of the model.
      if let ane = stats.latest?.aneFfn, ane.state != nil {
        let key = BenchmarkEngine.aneStateKey(
          model: model, preset: stamps ? point.config : nil)
        aneStates[key] = Self.aneLabel(ane)
      }
      // One prompt set for the whole run: the long-context size is a
      // run-wide picker, so every point issues the same scenarios.
      let prompts = BenchRules.prompts(nonce: nonce, longContextK: longContextK)
      for (n, prompt) in prompts.enumerated() {
        if cancelled { return }
        phase = .running(model: model, prompt: prompt.id)
        var r = await measure(model: model, prompt: prompt, order: i)
        r.config = stamp
        if n == 0 {
          r.loadSeconds = loadSeconds
          r.loadMemoryGiB = loadMemory
        }
        results.append(r)
      }
    }
    pointProgress = nil
    saveReport()
    phase = .done
    // The reset before the model restore: the restore switches models, and
    // the switch captures the active settings into the outgoing profile.
    resetPresetKnobs()
    // Restore the user's active serving model if it was not the last model in the benchmark run.
    await restoreServingModelIfNeeded()
    // Back to the configured cap, with a re-spawn so it is the running cap
    // and not just the saved one. The engine stays on the last plan model,
    // which `buildPlan` put there on purpose.
    await restoreContextIfNeeded()
    // The preset knobs and the per-model profiles back exactly as the run
    // found them — last, so the snapshot lands after the run's last model
    // switch.
    await restorePresetStateIfNeeded()
  }

  /// Written on every exit that has results, so a cancelled run is still on
  /// disk. Cancelling mid-prompt leaves that model's last row missing, which
  /// the partial table shows honestly. Both the human-readable report and the
  /// structured history are written, because they answer different questions:
  /// one is for pasting, the other is for reloading into the UI.
  private func saveReport() {
    guard !results.isEmpty else { return }
    // The run-level key carries the ordered preset ids: two runs over
    // different preset sets are different experiments even when every other
    // field matches, so `insert` neither merges them nor lets a single-preset
    // run replace one.
    BenchReport.write(
      results, plan: plan, longContextK: longContextK, aneStates: aneStates,
      totalPoints: runPointCount)
    lastRunAt = Date()
    var params = paramKey()
    params.configIds = runPresets.map { $0.id }
    var archive = BenchArchive.load()
    archive.insert(
      BenchHistory(
        finishedAt: lastRunAt ?? Date(), plan: plan,
        longContextK: longContextK, results: results,
        prompts: runPrompts, params: params,
        aneStates: aneStates.isEmpty ? nil : aneStates))
    archive.save()
    runs = archive.runs
    selectedRunAt = lastRunAt
    SplashLog.shared.log("bench_run_saved params=\(params.id) stored_sets=\(runs.count)")
  }

  /// The parameter key the run — or one of its measurement points — carries:
  /// the run's plan, the run-wide picker values and the live settings as of
  /// the call, with the point's preset. A point's own stamp leaves
  /// `configIds` nil; `saveReport` sets it on the run-level key.
  private func paramKey(preset: BenchPreset? = nil) -> BenchmarkParamKey {
    BenchmarkParamKey(
      plan: plan, longContextK: longContextK, visionMode: visionMode,
      kvFormat: config.config.kvFormat ?? "server default",
      maxMemory: config.config.maxMemory ?? "auto",
      maxCacheDisk: (config.config.maxCacheDisk?.isEmpty == false
        && config.config.maxCacheDisk != "0")
        ? config.config.maxCacheDisk! : "off",
      powerMode: runPowerMode, aneEnabled: aneEnabled, preset: preset)
  }

  /// What the run could measure visually. `--language-only` wins over an
  /// attached image: the server would refuse the image, so the vision scenario
  /// is recorded as skipped rather than failing once per model.
  private var visionMode: String {
    if config.config.languageOnly { return "language_only" }
    return imagePath == nil ? "none" : "image_attached"
  }

  /// Poll /ready via the live stats snapshot rather than a second client, so
  /// the bench waits on the same signal the dashboard shows.
  private func waitUntilReady(model: String, timeout: TimeInterval = 180) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if cancelled { return false }
      if case .running = process.state,
        let s = stats.latest,
        s.ready == true,
        s.instance?.model == model
      {
        return true
      }
      try? await Task.sleep(for: .milliseconds(500))
    }
    return false
  }

  private func measure(model: String, prompt: BenchPrompt, order: Int) async -> BenchResult {
    // The image is optional: without one the vision prompt is recorded as
    // skipped rather than blocking the run or erroring per model.
    if prompt.needsImage, imagePath == nil || config.config.languageOnly {
      return BenchResult(
        model: model, promptID: prompt.id, effort: prompt.effort,
        order: order,
        metrics: BenchMetrics(
          skipped: config.config.languageOnly
            ? "language only (vision disabled)" : "no image chosen"))
    }
    let started = Date()
    // Estimated from the text we are about to send: ~3.78 chars/token measured
    // on this corpus. Division is in Double — `Int(3.78)` truncates to 3 and
    // inflated the 64K estimate to 80 640 tokens, a 17-minute ceiling.
    let estTokens = Int(Double(prompt.text.count) / BenchRules.LongContext.charsPerToken)
    let limit = BenchRules.timeout(promptTokens: estTokens, budget: prompt.maxTokens)
    let body: [String: Any] = [
      "model": model,
      "messages": [["role": "user", "content": imageContent(prompt)]],
      "max_tokens": prompt.maxTokens,
      "temperature": BenchRules.temperature,
      "reasoning_effort": prompt.effort,
    ]
    // No `context_size`: the server's own --max-context already governs, and
    // the longest prompt here is ~8.7k tokens against a 128K cap. Sending the
    // *native* 262144 window instead would fight the enforced limit.

    do {
      let data = try JSONSerialization.data(withJSONObject: body)
      let reply = try await client.complete(
        port: config.config.port, body: data,
        timeout: limit)
      let elapsed = Date().timeIntervalSince(started)
      let t = reply.timings
      let promptSec = (t?.promptMs ?? 0) / 1000
      // Derived TTFT, not measured: the request is non-streaming, so the
      // only time-to-first-token the engine can tell us about is prefill
      // plus the first decoded token. Subtracting timings from the wall
      // clock instead yields ~0.04 s, because `timings` accounts for
      // essentially the whole request and leaves only scheduling overhead.
      let tps: Double = t?.predictedPerSecond ?? 0
      let firstToken: Double = tps > 0 ? 1.0 / tps : 0
      let predictedN: Int? = reply.usage?.completionTokens ?? t?.predictedN
      var m = BenchMetrics()
      m.ttft = promptSec + firstToken
      m.elapsed = elapsed
      m.promptTps = t?.promptPerSecond
      m.outputTps = tps > 0 ? tps : nil
      m.promptTokens = reply.usage?.promptTokens ?? t?.promptN
      m.completionTokens = predictedN
      m.reasoningTokens = reply.usage?.completionTokensDetails?.reasoningTokens
      m.cacheN = t?.cacheN
      m.finishReason = reply.choices?.first?.finishReason
      m.contentChars = reply.choices?.first?.message?.content?.count
      // Live resident memory sample immediately following scenario completion
      if let st = try? await client.status(port: config.config.port),
        let cur = st.memoryActual?.currentBytes
      {
        m.memoryGiB = Double(cur) / 1_073_741_824
      } else if let cur = stats.latest?.memoryActual?.currentBytes {
        m.memoryGiB = Double(cur) / 1_073_741_824
      }
      // Truncated hard: an inspector that renders a 40 kB answer is worse
      // than one that says "first 2 000 characters". The full text is in
      // neither place — the point is to see whether an answer came back.
      let answer = reply.choices?.first?.message?.content
      return BenchResult(
        model: model, promptID: prompt.id, effort: prompt.effort,
        order: order, metrics: m,
        output: answer.map { String($0.prefix(2_000)) })
    } catch let e as URLError where e.code == .timedOut {
      let elapsed = Date().timeIntervalSince(started)
      var m = BenchMetrics(
        error:
          "gave up after \(BenchRules.describe(elapsed)) of a \(BenchRules.describe(limit)) limit — raise the request ceiling or pick a smaller context"
      )
      if let cur = stats.latest?.memoryActual?.currentBytes {
        m.memoryGiB = Double(cur) / 1_073_741_824
      }
      return BenchResult(
        model: model, promptID: prompt.id, effort: prompt.effort,
        order: order, metrics: m)
    } catch let e as SplashClient.SplashError {
      let msg = e.errorDescription ?? "\(e)"
      return BenchResult(
        model: model, promptID: prompt.id, effort: prompt.effort,
        order: order,
        metrics: BenchMetrics(
          skipped: isVisionRejection(msg) ? "no vision" : nil,
          error: isVisionRejection(msg) ? nil : msg))
    } catch {
      return BenchResult(
        model: model, promptID: prompt.id, effort: prompt.effort,
        order: order, metrics: BenchMetrics(error: "\(error)"))
    }
  }

  /// Matched against the server's own wording (see ARCHITECTURE.md § 4.2): a model without
  /// a vision projector answers 400 rather than running the prompt.
  private func isVisionRejection(_ msg: String) -> Bool {
    let needles = [
      "does not support image", "image input", "no vision",
      "cannot read", "vision", "multimodal",
    ]
    let m = msg.lowercased()
    return needles.contains { m.contains($0) }
  }

  private func imageContent(_ p: BenchPrompt) -> Any {
    guard p.needsImage, let path = imagePath,
      let data = try? Data(contentsOf: URL(fileURLWithPath: path))
    else {
      return p.text
    }
    // The reference sends the image as an OpenAI-style data URL.
    let url = "data:image/png;base64," + data.base64EncodedString()
    return [
      ["type": "text", "text": p.text],
      ["type": "image_url", "image_url": ["url": url]],
    ]
  }
}
