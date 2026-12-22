import Foundation
import SplashControlKit

// MARK: - Results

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

    // The presets the rows carry, in first-appearance order: a multi-preset
    // run's header names its count instead of one context size.
    var configSet: [BenchPreset] = []
    for r in results {
      guard let c = r.config?.preset, !configSet.contains(c) else { continue }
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
      // Per-point verdict for a multi-preset run; the model-keyed entry of a
      // single-preset run (`aneStateKey` with no preset is the bare model).
      let aneKey = BenchmarkEngine.aneStateKey(
        model: block.model, preset: block.config?.preset)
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
