import Foundation

// MARK: - Results

struct BenchMetrics: Codable {
  var ttft: Double?  // s, derived (prefill + 1 token), not streamed
  /// Wall clock for this one request. Not derivable from `timings`, which
  /// covers the engine's own accounting and not the HTTP round trip.
  var elapsed: Double?
  var promptTps: Double?  // timings.prompt_per_second
  var outputTps: Double?  // timings.predicted_per_second
  var promptTokens: Int?
  /// Reasoning **plus** answer: `completion_tokens` cannot be read as answer
  /// length. Measured: code_gen reported 3121 out, of which 2445 was reasoning
  /// and 676 the answer.
  var completionTokens: Int?
  /// The thinking part of `completionTokens`.
  var reasoningTokens: Int?
  var cacheN: Int?
  var skipped: String?  // set instead of erroring when a rule doesn't apply
  var error: String?
  /// `stop` or `length` from the server. `length` means the answer was cut off
  /// by max_tokens, so the row is not a complete answer.
  var finishReason: String?
  /// Characters of visible answer, excluding reasoning. 0 means the budget was
  /// consumed entirely by thinking — the failure mode effort tuning exists to
  /// avoid.
  var contentChars: Int?
  /// Resident memory in GiB at scenario completion.
  var memoryGiB: Double?
}

struct BenchResult: Codable, Identifiable {
  /// Row identity. Without a config this stays exactly `model|promptID` — the
  /// shape every archive written before the config axis carries. With one the
  /// config's parameter id is appended, so rows of a two-axis run (one model,
  /// one scenario, several configs) stay distinct.
  var id: String {
    guard let config else { return "\(model)|\(promptID)" }
    return "\(model)|\(promptID)|\(config.id)"
  }
  let model: String
  let promptID: String
  /// Recorded per result, not read back from a single run-wide constant, so a
  /// row always shows the effort it was actually measured at.
  var effort: String
  /// The config this row was measured under, recorded per result for the same
  /// reason `effort` is: a two-axis run measures several configs back to back,
  /// so the run-wide `params` cannot attribute rows. Optional — archives
  /// written before the config axis existed carry no such key.
  var config: BenchmarkParamKey?
  /// Seconds from switching the config to the engine reporting ready. Only
  /// set on the first prompt row of each model.
  var loadSeconds: Double?
  /// Memory in GiB resident immediately after loading weights, before any prompts ran.
  var loadMemoryGiB: Double?
  /// Position in the run order. Recorded so the last-run model — which goes
  /// onto the hottest machine — is identifiable in the data rather than
  /// silently penalised.
  var order: Int
  var metrics: BenchMetrics
  /// The model's answer, truncated. Present so the scenario inspector can show
  /// what was produced and not only how fast it arrived — an empty or
  /// truncated answer is exactly what a throughput number hides.
  var output: String?
}

/// The parameters a run was measured under. Throughput, TTFT and memory are only
/// comparable against a run configured the same way, so this is what the archive
/// keys on: re-running an identical set replaces that one entry, and a run under
/// different settings is kept beside it rather than overwriting a baseline.
struct BenchmarkParamKey: Codable, Hashable {
  var plan: [String]
  var longContextK: Int
  /// "none" · "image_attached" · "language_only"
  var visionMode: String
  var kvFormat: String
  var maxMemory: String
  var maxCacheDisk: String
  var powerMode: String
  /// The ANE split the run requested: `true` = engine decides, `false` =
  /// `--disable-ane`. Optional because runs recorded before the picker existed
  /// cannot know it — `insert` keeps them beside `on` runs instead of merging.
  var aneEnabled: Bool?
  /// The config set of a **multi-config** run, in run order. A run that varies
  /// configs has no other run-level identity: two runs varying different knobs
  /// share every other field, and so does a single-config run of the same base
  /// settings — without this set `insert` would merge one into the other. Nil
  /// on every single-config run, so those keys, their ids and the files they
  /// encode to stay byte-identical with the pre-two-axis shape.
  var configIds: [String]? = nil

  /// Identity of the parameter set. A joined string, not a hash: two runs that
  /// collide are indistinguishable when you are reading the file, and the
  /// numbers here are already unique enough.
  var id: String {
    var parts =
      ([plan.joined(separator: ",")] + [
        String(longContextK), visionMode, kvFormat,
        maxMemory, maxCacheDisk, powerMode,
        aneEnabled.map { $0 ? "ane on" : "ane off" } ?? "ane ?",
      ])
    // A multi-config run is its config set: without this, two runs varying
    // different knobs read as the same id in the log and on disk.
    if let configIds { parts.append("configs: \(configIds.joined(separator: " + "))") }
    return parts.joined(separator: "|")
  }

  var label: String {
    // A multi-config run has no single context size to name: the label carries
    // its config set's count, as the run header does.
    let knobs = configIds.map { "\($0.count) configs" } ?? "\(longContextK)K"
    return "\(plan.count) models · \(knobs) · \(visionMode) · kv \(kvFormat)"
      + " · mem \(maxMemory) · disk \(maxCacheDisk) · \(powerMode)"
  }

  /// The config knobs this stamp carries, in the config axis's own wording:
  /// "64K · ane off". What a measurement point varied, as its block header
  /// shows it. `aneEnabled` is always set on stamped runs — the `?` fallback
  /// only guards a hand-written archive.
  var configLabel: String {
    "\(longContextK)K · ane \(aneEnabled.map { $0 ? "on" : "off" } ?? "?")"
  }

  /// The stamp as the config axis's `BenchConfig`: the two varying knobs,
  /// which is all a multi-config point's stamp carries beyond the run's
  /// shared settings.
  var benchConfig: BenchConfig {
    BenchConfig(longContextK: longContextK, aneEnabled: aneEnabled ?? true)
  }
}

/// One completed run, on disk.
///
/// A run takes 15–20 minutes across three models and long-context scenarios, and
/// it used to exist only in memory: quitting the app threw it away and the only
/// record was `bench-report.txt`, which had to be opened in a terminal. This is
/// that file's structured twin, loaded back into the UI on launch.
struct BenchHistory: Codable {
  var finishedAt: Date
  var plan: [String]
  var longContextK: Int
  var results: [BenchResult]
  /// Prompt text per scenario, keyed by `BenchPrompt.id`. Stored **once** for
  /// the run rather than per result, because every model is measured with the
  /// identical nonced prompt — duplicating it per row would multiply a
  /// 64K-token prompt by three.
  var prompts: [String: String]
  /// What the run was measured under. Optional because runs recorded before
  /// this existed have no way to know it — they are shown, just not comparable.
  var params: BenchmarkParamKey?
  /// The ANE states that were actually measured: model → stamp for a
  /// single-config run ("split 41%" / "off" / "stopped") — the pre-two-axis
  /// shape — and "model|config" → stamp per measurement point for a
  /// multi-config run, which varies ANE between its points and so has no
  /// single verdict per model (`BenchmarkEngine.aneStateKey` builds both).
  /// Optional: pre-1.3.0 servers never reported it, and neither did runs
  /// recorded before this field.
  var aneStates: [String: String]?

  /// The measured states as one word: the shared state when every model agrees,
  /// "mixed" otherwise, nil when the server never reported any.
  var aneSummary: String? {
    guard let aneStates, !aneStates.isEmpty else { return nil }
    let states = Set(
      aneStates.values.map { $0.split(separator: " ").first.map(String.init) ?? "unreported" }
    )
    guard states.count == 1, let state = states.first else { return "mixed" }
    return state
  }

  /// What the run measured, in one line. Used for the stored-run menu.
  var humanSummary: String {
    var s = params?.label ?? "unattributed run · \(plan.count) models · \(longContextK)K"
    if let ane = aneSummary { s += " · ANE \(ane)" }
    return s
  }
}

/// Every run on disk, newest first.
struct BenchArchive: Codable {
  var runs: [BenchHistory]

  init(runs: [BenchHistory] = []) { self.runs = runs }

  nonisolated static let filename = "bench-archive.json"
  nonisolated static var url: URL { ModelStats.directory.appendingPathComponent(filename) }

  /// Imports the single-run file this replaced, so a baseline measured before
  /// the archive existed survives the upgrade instead of being dropped.
  private static var legacyURL: URL {
    ModelStats.directory.appendingPathComponent("bench-history.json")
  }

  static func load() -> BenchArchive {
    if let data = try? Data(contentsOf: url),
      let archive = try? JSONDecoder().decode(BenchArchive.self, from: data)
    {
      return archive.sorted()
    }
    guard let data = try? Data(contentsOf: legacyURL),
      let legacy = try? JSONDecoder().decode(BenchHistory.self, from: data)
    else {
      return BenchArchive()
    }
    return BenchArchive(runs: [legacy]).sorted()
  }

  func save() {
    do {
      try FileManager.default.createDirectory(
        at: ModelStats.directory, withIntermediateDirectories: true)
      let data = try JSONEncoder().encode(self)
      try data.write(to: Self.url, options: .atomic)
      SplashLog.shared.log("bench_archive_written path=\(Self.url.path) runs=\(runs.count)")
    } catch {
      SplashLog.shared.log("bench_archive_failed error=\(error)")
    }
  }

  /// A run whose parameter set matches replaces its own entry; anything else is
  /// appended.
  mutating func insert(_ run: BenchHistory) {
    if let i = runs.firstIndex(where: { $0.params == run.params }) {
      runs[i] = run
    } else {
      runs.append(run)
    }
    self = sorted()
  }

  var latest: BenchHistory? { runs.first }

  private func sorted() -> BenchArchive {
    BenchArchive(runs: runs.sorted { $0.finishedAt > $1.finishedAt })
  }
}

// MARK: - Report on disk

/// Writes the finished run to a plain-text file so the numbers can be read,
/// diffed or pasted without screenshotting the dashboard. Text, not JSON: the
/// ask was "so I do not have to paste the image", and a human-readable table
/// answers that directly. Reloading a run into the UI is not supported — results
/// live in memory only.
enum BenchReport {
  static let filename = "bench-report.txt"

  static var url: URL {
    ModelStats.directory.appendingPathComponent(filename)
  }

  /// `results` in display order. Written on completion *and* on cancel, so a
  /// partial run is still on disk.
  ///
  /// A multi-config run — its rows carry config stamps — groups by
  /// (model, config): one block per measurement point, headed with the config
  /// it varied and its own ANE verdict. A single-config run keeps the
  /// per-model shape, byte-identical with the pre-two-axis report.
  /// `totalPoints` is the run's models × configs grid size: the
  /// "ran last (hottest)" check counts measurement points, not models, and a
  /// cancelled run's true last point may carry no rows at all. Nil falls back
  /// to `plan.count`, the single-config shape.
  static func write(
    _ results: [BenchResult], plan: [String], longContextK: Int,
    aneStates: [String: String] = [:], totalPoints: Int? = nil,
    to directory: URL? = nil
  ) {
    let dir = directory ?? ModelStats.directory
    // The row stamps say which shape this is: only a run that varies configs
    // stamps them (`stampsConfigs`), so their presence *is* the multi-config
    // signal — the same test the results view renders on.
    let multiConfig = results.contains { $0.config != nil }
    let lastOrder = (totalPoints ?? plan.count) - 1

    // The config set the rows carry, in first-appearance order: a
    // multi-config run's header names its count instead of one context size.
    var configSet: [BenchConfig] = []
    for r in results {
      guard let c = r.config?.benchConfig, !configSet.contains(c) else { continue }
      configSet.append(c)
    }

    var out = ""
    let stamp = SplashLog.stamp.string(from: Date())
    out += "Splash model benchmark\n"
    out += "run    \(stamp)\n"
    out += "rules  greedy (temperature 0), effort fixed per scenario"
    if multiConfig {
      out +=
        ", \(configSet.count) config\(configSet.count == 1 ? "" : "s"), prompts nonced\n"
    } else {
      out += ", long context \(longContextK)K, prompts nonced\n"
    }
    out +=
      "order  \(plan.enumerated().map { "\($0.offset + 1) \(ModelCatalog.displayName(for: $0.element))" }.joined(separator: "  "))\n"
    if results.contains(where: { $0.order == lastOrder }) {
      out += "       (last in order ran on the hottest machine)\n"
    }
    out += "\n"

    // One block per measurement point for a multi-config run; one per model
    // for a single-config run, exactly as before.
    let blocks: [(model: String, config: BenchmarkParamKey?, rows: [BenchResult])] =
      multiConfig
      ? BenchCompare.pointBlocks(results).map { ($0.model, $0.config, $0.rows) }
      : plan.filter { m in results.contains { $0.model == m } }
        .map { model in (model, nil, results.filter { $0.model == model }) }

    for block in blocks {
      let rows = block.rows
      let ok = rows.filter { $0.metrics.error == nil && $0.metrics.skipped == nil }
      let tps = ok.compactMap { $0.metrics.outputTps }
      let mean = tps.isEmpty ? nil : tps.reduce(0, +) / Double(tps.count)
      let times = ok.compactMap { $0.metrics.elapsed }
      let total = times.isEmpty ? nil : times.reduce(0, +)
      let load = rows.first?.loadSeconds
      let mems = ok.compactMap { $0.metrics.memoryGiB }
      let avgMem = mems.isEmpty ? nil : mems.reduce(0, +) / Double(mems.count)
      let peakMem = mems.max()

      out += ModelCatalog.displayName(for: block.model)
      if let config = block.config { out += " · \(config.configLabel)" }
      if let mean { out += String(format: "  mean %.1f tok/s", mean) }
      if let total { out += String(format: "  total %.1fs", total) }
      if let load { out += String(format: "  load %.1fs", load) }
      if let avgMem { out += String(format: "  mem avg %.1fG", avgMem) }
      if let peakMem, let avgMem, abs(peakMem - avgMem) > 0.1 {
        out += String(format: " (peak %.1fG)", peakMem)
      }
      if rows.first?.order == lastOrder { out += "  ran last (hottest)" }
      // Per-point verdict for a multi-config run; the model-keyed entry of a
      // single-config run (`aneStateKey` with no config is the bare model).
      let aneKey = BenchmarkEngine.aneStateKey(
        model: block.model, config: block.config?.benchConfig)
      if let ane = aneStates[aneKey] { out += "  ANE \(ane)" }
      out += "\n"
      out +=
        "  "
        + row([
          "prompt", "effort", "tok/s", "prefill", "ttft",
          "in/out", "think", "end", "cache", "time", "mem",
        ]) + "\n"
      for r in rows {
        let m = r.metrics
        let fmt: (Double?) -> String = { v in
          guard let v else { return "-" }
          return String(format: "%.2f", v)
        }
        out +=
          "  "
          + row([
            r.promptID, r.effort,
            m.outputTps.map { String(format: "%.1f", $0) } ?? "-",
            m.promptTps.map { String(format: "%.0f", $0) } ?? "-",
            fmt(m.ttft),
            pair(m.promptTokens, m.completionTokens),
            think(m),
            end(m),
            m.cacheN.map(String.init) ?? "-",
            m.elapsed.map { String(format: "%.2fs", $0) } ?? "-",
            m.memoryGiB.map { String(format: "%.1fG", $0) } ?? "-",
          ]) + "\n"
        if let note = m.skipped ?? m.error {
          out += "      \(note)\n"
        }
      }
      out += "\n"
    }

    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      try out.write(to: dir.appendingPathComponent(filename), atomically: true, encoding: .utf8)
      SplashLog.shared.log(
        "bench_report_written path=\(dir.appendingPathComponent(filename).path) blocks=\(blocks.count) rows=\(results.count)"
      )
    } catch {
      SplashLog.shared.log("bench_report_failed error=\(error)")
    }
  }

  /// `in/out` plus `think`, which is `reasoning (answer)`. Without the split,
  /// `out` is unreadable: code_gen reported 3121 out of which 2445 was thinking.
  private static func pair(_ i: Int?, _ o: Int?) -> String {
    guard let i, let o else { return "-" }
    return "\(i)/\(o)"
  }

  private static func think(_ m: BenchMetrics) -> String {
    guard let out = m.completionTokens, let t = m.reasoningTokens else { return "-" }
    return "\(t)(\(max(0, out - t)))"
  }

  private static func end(_ m: BenchMetrics) -> String {
    if m.contentChars == 0 { return "empty" }
    guard let reason = m.finishReason else { return "-" }
    return reason == "length" ? "truncated" : reason
  }

  private static func row(_ cells: [String]) -> String {
    let w = [14, 7, 8, 9, 6, 12, 12, 10, 6, 8, 7]
    var out = ""
    for (i, c) in cells.enumerated() where i < w.count {
      out += c.padding(toLength: max(c.count, w[i]), withPad: " ", startingAt: 0)
      if i < min(cells.count, w.count) - 1 { out += " " }
    }
    return out
  }
}
