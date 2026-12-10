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
  var id: String { "\(model)|\(promptID)" }
  let model: String
  let promptID: String
  /// Recorded per result, not read back from a single run-wide constant, so a
  /// row always shows the effort it was actually measured at.
  var effort: String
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

  /// Identity of the parameter set. A joined string, not a hash: two runs that
  /// collide are indistinguishable when you are reading the file, and the
  /// numbers here are already unique enough.
  var id: String {
    ([plan.joined(separator: ",")] + [
      String(longContextK), visionMode, kvFormat,
      maxMemory, maxCacheDisk, powerMode,
      aneEnabled.map { $0 ? "ane on" : "ane off" } ?? "ane ?",
    ])
    .joined(separator: "|")
  }

  var label: String {
    "\(plan.count) models · \(longContextK)K · \(visionMode) · kv \(kvFormat)"
      + " · mem \(maxMemory) · disk \(maxCacheDisk) · \(powerMode)"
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
  /// The ANE state each model's engine actually reported, model → stamp
  /// ("split 41%" / "off" / "stopped"). Optional: pre-1.3.0 servers never
  /// reported it, and neither did runs recorded before this field.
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
  static func write(
    _ results: [BenchResult], plan: [String], longContextK: Int,
    aneStates: [String: String] = [:],
    to directory: URL? = nil
  ) {
    let dir = directory ?? ModelStats.directory
    var out = ""
    let stamp = SplashLog.stamp.string(from: Date())
    out += "Splash model benchmark\n"
    out += "run    \(stamp)\n"
    out += "rules  greedy (temperature 0), effort fixed per scenario"
    out += ", long context \(longContextK)K, prompts nonced\n"
    out +=
      "order  \(plan.enumerated().map { "\($0.offset + 1) \(ModelCatalog.displayName(for: $0.element))" }.joined(separator: "  "))\n"
    if let last = plan.indices.last, results.contains(where: { $0.order == last }) {
      out += "       (last in order ran on the hottest machine)\n"
    }
    out += "\n"

    let models = plan.filter { m in results.contains { $0.model == m } }
    for model in models {
      let rows = results.filter { $0.model == model }
      let ok = rows.filter { $0.metrics.error == nil && $0.metrics.skipped == nil }
      let tps = ok.compactMap { $0.metrics.outputTps }
      let mean = tps.isEmpty ? nil : tps.reduce(0, +) / Double(tps.count)
      let times = ok.compactMap { $0.metrics.elapsed }
      let total = times.isEmpty ? nil : times.reduce(0, +)
      let load = rows.first?.loadSeconds
      let mems = ok.compactMap { $0.metrics.memoryGiB }
      let avgMem = mems.isEmpty ? nil : mems.reduce(0, +) / Double(mems.count)
      let peakMem = mems.max()

      out += "\(ModelCatalog.displayName(for: model))"
      if let mean { out += String(format: "  mean %.1f tok/s", mean) }
      if let total { out += String(format: "  total %.1fs", total) }
      if let load { out += String(format: "  load %.1fs", load) }
      if let avgMem { out += String(format: "  mem avg %.1fG", avgMem) }
      if let peakMem, let avgMem, abs(peakMem - avgMem) > 0.1 {
        out += String(format: " (peak %.1fG)", peakMem)
      }
      if let o = rows.first?.order, o == plan.count - 1 { out += "  ran last (hottest)" }
      if let ane = aneStates[model] { out += "  ANE \(ane)" }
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
        "bench_report_written path=\(dir.appendingPathComponent(filename).path) models=\(models.count) rows=\(results.count)"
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
