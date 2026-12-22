import Foundation

// MARK: - Results
//
// The plain data types a benchmark run is made of: one measurement, the
// parameter set it was measured under, and the completed run that holds both.
// Files on disk, logging and the model catalog stay in the app; these travel
// with the archive, so the JSON they encode must not drift.
public struct BenchMetrics: Codable {
  public var ttft: Double?  // s, derived (prefill + 1 token), not streamed
  /// Wall clock for this one request. Not derivable from `timings`, which
  /// covers the engine's own accounting and not the HTTP round trip.
  public var elapsed: Double?
  public var promptTps: Double?  // timings.prompt_per_second
  public var outputTps: Double?  // timings.predicted_per_second
  public var promptTokens: Int?
  /// Reasoning **plus** answer: `completion_tokens` cannot be read as answer
  /// length. Measured: code_gen reported 3121 out, of which 2445 was reasoning
  /// and 676 the answer.
  public var completionTokens: Int?
  /// The thinking part of `completionTokens`.
  public var reasoningTokens: Int?
  public var cacheN: Int?
  public var skipped: String?  // set instead of erroring when a rule doesn't apply
  public var error: String?
  /// `stop` or `length` from the server. `length` means the answer was cut off
  /// by max_tokens, so the row is not a complete answer.
  public var finishReason: String?
  /// Characters of visible answer, excluding reasoning. 0 means the budget was
  /// consumed entirely by thinking — the failure mode effort tuning exists to
  /// avoid.
  public var contentChars: Int?
  /// Resident memory in GiB at scenario completion.
  public var memoryGiB: Double?

  // Explicit: the synthesized memberwise init is internal, so cross-module
  // callers need this one. Declaration order, optionals defaulted.
  public init(
    ttft: Double? = nil, elapsed: Double? = nil, promptTps: Double? = nil, outputTps: Double? = nil,
    promptTokens: Int? = nil, completionTokens: Int? = nil, reasoningTokens: Int? = nil,
    cacheN: Int? = nil, skipped: String? = nil, error: String? = nil, finishReason: String? = nil,
    contentChars: Int? = nil, memoryGiB: Double? = nil
  ) {
    self.ttft = ttft
    self.elapsed = elapsed
    self.promptTps = promptTps
    self.outputTps = outputTps
    self.promptTokens = promptTokens
    self.completionTokens = completionTokens
    self.reasoningTokens = reasoningTokens
    self.cacheN = cacheN
    self.skipped = skipped
    self.error = error
    self.finishReason = finishReason
    self.contentChars = contentChars
    self.memoryGiB = memoryGiB
  }
}

public struct BenchResult: Codable, Identifiable {
  /// Row identity. Without a config this stays exactly `model|promptID` — the
  /// shape every archive written before the config axis carries. With one the
  /// config's parameter id is appended, so rows of a two-axis run (one model,
  /// one scenario, several configs) stay distinct.
  public var id: String {
    guard let config else { return "\(model)|\(promptID)" }
    return "\(model)|\(promptID)|\(config.id)"
  }
  public let model: String
  public let promptID: String
  /// Recorded per result, not read back from a single run-wide constant, so a
  /// row always shows the effort it was actually measured at.
  public var effort: String
  /// The config this row was measured under, recorded per result for the same
  /// reason `effort` is: a two-axis run measures several configs back to back,
  /// so the run-wide `params` cannot attribute rows. Optional — archives
  /// written before the config axis existed carry no such key.
  public var config: BenchmarkParamKey?
  /// Seconds from switching the config to the engine reporting ready. Only
  /// set on the first prompt row of each model.
  public var loadSeconds: Double?
  /// Memory in GiB resident immediately after loading weights, before any prompts ran.
  public var loadMemoryGiB: Double?
  /// Position in the run order. Recorded so the last-run model — which goes
  /// onto the hottest machine — is identifiable in the data rather than
  /// silently penalised.
  public var order: Int
  public var metrics: BenchMetrics
  /// The model's answer, truncated. Present so the scenario inspector can show
  /// what was produced and not only how fast it arrived — an empty or
  /// truncated answer is exactly what a throughput number hides.
  public var output: String?

  // Explicit: the synthesized memberwise init is internal, so cross-module
  // callers need this one. Declaration order, optionals defaulted.
  public init(
    model: String, promptID: String, effort: String, config: BenchmarkParamKey? = nil,
    loadSeconds: Double? = nil, loadMemoryGiB: Double? = nil, order: Int, metrics: BenchMetrics,
    output: String? = nil
  ) {
    self.model = model
    self.promptID = promptID
    self.effort = effort
    self.config = config
    self.loadSeconds = loadSeconds
    self.loadMemoryGiB = loadMemoryGiB
    self.order = order
    self.metrics = metrics
    self.output = output
  }
}

/// The parameters a run was measured under. Throughput, TTFT and memory are only
/// comparable against a run configured the same way, so this is what the archive
/// keys on: re-running an identical set replaces that one entry, and a run under
/// different settings is kept beside it rather than overwriting a baseline.
public struct BenchmarkParamKey: Codable, Hashable {
  public var plan: [String]
  public var longContextK: Int
  /// "none" · "image_attached" · "language_only"
  public var visionMode: String
  public var kvFormat: String
  public var maxMemory: String
  public var maxCacheDisk: String
  public var powerMode: String
  /// The ANE split the run requested: `true` = engine decides, `false` =
  /// `--disable-ane`. Optional because runs recorded before the picker existed
  /// cannot know it — `insert` keeps them beside `on` runs instead of merging.
  public var aneEnabled: Bool?
  /// The run's preset set, in run order: the ordered preset ids. A run's
  /// identity includes them — two runs over different preset sets are
  /// different experiments even when every other field matches. Optional:
  /// runs recorded before the preset axis existed carry no such key.
  public var configIds: [String]? = nil
  /// The preset this row was measured under — the snapshot as measured
  /// (name + knobs), so a preset renamed or deleted since leaves the archive
  /// readable. Only a multi-preset run stamps its rows; nil elsewhere.
  public var preset: BenchPreset? = nil

  /// Identity of the parameter set. A joined string, not a hash: two runs that
  /// collide are indistinguishable when you are reading the file, and the
  /// numbers here are already unique enough.
  public var id: String {
    var parts =
      ([plan.joined(separator: ",")] + [
        String(longContextK), visionMode, kvFormat,
        maxMemory, maxCacheDisk, powerMode,
        aneEnabled.map { $0 ? "ane on" : "ane off" } ?? "ane ?",
      ])
    // A multi-preset run is its preset set: without this, two runs varying
    // different presets read as the same id in the log and on disk. The id,
    // not the label: a rename must not rewrite history.
    if let configIds { parts.append("configs: \(configIds.joined(separator: " + "))") }
    if let preset { parts.append("preset \(preset.id)") }
    return parts.joined(separator: "|")
  }

  public var label: String {
    // A multi-preset run has no single knob set to name: the label carries
    // its preset count, as the run header does.
    let knobs =
      configIds.flatMap { $0.count > 1 ? "\($0.count) configs" : nil } ?? "\(longContextK)K"
    return "\(plan.count) models · \(knobs) · \(visionMode) · kv \(kvFormat)"
      + " · mem \(maxMemory) · disk \(maxCacheDisk) · \(powerMode)"
  }

  /// The stamp as the config axis's label: the preset's own ("loop on · t3"),
  /// or — for a stamp recorded before the preset axis — the run-wide knobs it
  /// carries, so an interim file still reads as something.
  public var configLabel: String {
    preset?.label ?? "\(longContextK)K · ane \(aneEnabled.map { $0 ? "on" : "off" } ?? "?")"
  }

  // Explicit: the synthesized memberwise init is internal, so cross-module
  // callers need this one. Declaration order, optionals defaulted.
  public init(
    plan: [String], longContextK: Int, visionMode: String, kvFormat: String, maxMemory: String,
    maxCacheDisk: String, powerMode: String, aneEnabled: Bool? = nil, configIds: [String]? = nil,
    preset: BenchPreset? = nil
  ) {
    self.plan = plan
    self.longContextK = longContextK
    self.visionMode = visionMode
    self.kvFormat = kvFormat
    self.maxMemory = maxMemory
    self.maxCacheDisk = maxCacheDisk
    self.powerMode = powerMode
    self.aneEnabled = aneEnabled
    self.configIds = configIds
    self.preset = preset
  }
}

/// One completed run, on disk.
///
/// A run takes 15–20 minutes across three models and long-context scenarios, and
/// it used to exist only in memory: quitting the app threw it away and the only
/// record was `bench-report.txt`, which had to be opened in a terminal. This is
/// that file's structured twin, loaded back into the UI on launch.
public struct BenchHistory: Codable {
  public var finishedAt: Date
  public var plan: [String]
  public var longContextK: Int
  public var results: [BenchResult]
  /// Prompt text per scenario, keyed by `BenchPrompt.id`. Stored **once** for
  /// the run rather than per result, because every model is measured with the
  /// identical nonced prompt — duplicating it per row would multiply a
  /// 64K-token prompt by three.
  public var prompts: [String: String]
  /// What the run was measured under. Optional because runs recorded before
  /// this existed have no way to know it — they are shown, just not comparable.
  public var params: BenchmarkParamKey?
  /// The ANE states that were actually measured: model → stamp for a
  /// single-preset run ("split 41%" / "off" / "stopped") — the per-model
  /// shape — and "model|preset" → stamp per measurement point for a
  /// multi-preset run, whose loop adapter changes what the engine computes
  /// (`BenchmarkEngine.aneStateKey` builds both).
  /// Optional: pre-1.3.0 servers never reported it, and neither did runs
  /// recorded before this field.
  public var aneStates: [String: String]?

  /// The measured states as one word: the shared state when every model agrees,
  /// "mixed" otherwise, nil when the server never reported any.
  public var aneSummary: String? {
    guard let aneStates, !aneStates.isEmpty else { return nil }
    let states = Set(
      aneStates.values.map { $0.split(separator: " ").first.map(String.init) ?? "unreported" }
    )
    guard states.count == 1, let state = states.first else { return "mixed" }
    return state
  }

  /// What the run measured, in one line. Used for the stored-run menu.
  public var humanSummary: String {
    var s = params?.label ?? "unattributed run · \(plan.count) models · \(longContextK)K"
    if let ane = aneSummary { s += " · ANE \(ane)" }
    return s
  }

  // Explicit: the synthesized memberwise init is internal, so cross-module
  // callers need this one. Declaration order, optionals defaulted.
  public init(
    finishedAt: Date, plan: [String], longContextK: Int, results: [BenchResult],
    prompts: [String: String], params: BenchmarkParamKey? = nil, aneStates: [String: String]? = nil
  ) {
    self.finishedAt = finishedAt
    self.plan = plan
    self.longContextK = longContextK
    self.results = results
    self.prompts = prompts
    self.params = params
    self.aneStates = aneStates
  }
}
