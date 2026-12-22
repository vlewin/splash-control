import Foundation

// Harbor CodingBench job results. Shapes come from harbor-framework/harbor
// (src/harbor/models/job/result.py, trial/result.py, verifier/result.py,
// agent/context.py): every key may be absent or null, so the parser is
// hand-rolled over JSONSerialization and never throws on a missing field.

public struct CodingBenchTrial: Codable, Equatable, Identifiable {
  public var id: String { task }
  public let task: String  // Harbor task_name
  public let status: String  // "passed" | "failed" | "running"
  public let elapsedSeconds: Double?
  public let tokensIn: Int?  // agent_result.n_input_tokens
  public let tokensOut: Int?  // agent_result.n_output_tokens
  public let failure: String?
  public let finishedAt: Double?  // unix seconds from finished_at; nil while running

  // Explicit: the synthesized memberwise init is internal, so cross-module
  // callers need this one.
  public init(
    task: String, status: String, elapsedSeconds: Double?, tokensIn: Int?, tokensOut: Int?,
    failure: String?, finishedAt: Double?
  ) {
    self.task = task
    self.status = status
    self.elapsedSeconds = elapsedSeconds
    self.tokensIn = tokensIn
    self.tokensOut = tokensOut
    self.failure = failure
    self.finishedAt = finishedAt
  }
}

public struct CodingBenchRecord: Codable, Equatable {
  public var dataset: String  // echoed caller value
  public var agent: String  // echoed caller value
  public var model: String  // echoed caller value
  /// Harbor job directory the run wrote to. Optional so history files written
  /// before it existed still decode; nil means "no directory to verify".
  public var jobDir: String? = nil
  public var total: Int  // root n_total_trials
  public var passed: Int
  public var failed: Int
  public var running: Int
  public var pending: Int  // max(total - passed - failed - running, 0)
  public var tokensIn: Int  // sum of trial tokensIn (nil counts 0)
  public var tokensOut: Int
  public var startedAt: Double?  // unix seconds from root started_at
  public var finishedAt: Double?  // unix seconds from root finished_at; nil while running
  public var wallSeconds: Double?  // finishedAt - startedAt when both non-nil
  /// Median of elapsedSeconds over trials with elapsed != nil; nil when none.
  public var medianTaskSeconds: Double?
  public var trials: [CodingBenchTrial]
  /// Effort the run was recorded with. Optional so history files written
  /// before it existed still decode.
  public var effort: String? = nil
  /// LoRA adapter folder and server default effort active during the run.
  /// Optional so older history files still decode; nil = none / model default.
  public var lora: String? = nil
  public var serverEffort: String? = nil
  /// True when the run started against a freshly wiped server. Optional so
  /// older history files still decode; nil = unknown.
  public var freshStart: Bool? = nil

  // Explicit: the synthesized memberwise init is internal, so cross-module
  // callers need this one. Declaration order, optionals defaulted, so the
  // call sites that already pass a subset keep working.
  public init(
    dataset: String, agent: String, model: String, jobDir: String? = nil, total: Int,
    passed: Int, failed: Int, running: Int, pending: Int, tokensIn: Int, tokensOut: Int,
    startedAt: Double? = nil, finishedAt: Double? = nil, wallSeconds: Double? = nil,
    medianTaskSeconds: Double? = nil, trials: [CodingBenchTrial], effort: String? = nil,
    lora: String? = nil, serverEffort: String? = nil, freshStart: Bool? = nil
  ) {
    self.dataset = dataset
    self.agent = agent
    self.model = model
    self.jobDir = jobDir
    self.total = total
    self.passed = passed
    self.failed = failed
    self.running = running
    self.pending = pending
    self.tokensIn = tokensIn
    self.tokensOut = tokensOut
    self.startedAt = startedAt
    self.finishedAt = finishedAt
    self.wallSeconds = wallSeconds
    self.medianTaskSeconds = medianTaskSeconds
    self.trials = trials
    self.effort = effort
    self.lora = lora
    self.serverEffort = serverEffort
    self.freshStart = freshStart
  }

  public var recordedEffort: String { effort ?? "none" }

  /// "effort X", the server default when the agent sends none, plus the adapter.
  public var contextLabel: String {
    let shown = recordedEffort == "omitted" ? "server \(serverEffort ?? "default")" : recordedEffort
    let adapter = lora.map { " · LoRA \(($0 as NSString).lastPathComponent)" } ?? ""
    let fresh = freshStart == true ? " · fresh" : ""
    return "effort \(shown)\(adapter)\(fresh)"
  }
}

public enum CodingBenchParser {
  /// nil when data is not a JSON object or has no numeric n_total_trials.
  /// `jobDir` is the job's own directory: harbor 0.28+ omits `trial_results`
  /// from the job result, so per-task rows are read from `<jobDir>/<trial>/result.json`.
  public static func parse(
    _ data: Data, model: String, dataset: String, agent: String, jobDir: String? = nil,
    effort: String = "none"
  ) -> CodingBenchRecord? {
    guard
      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let totalNumber = root["n_total_trials"] as? NSNumber
    else { return nil }
    let total = totalNumber.intValue

    var trials = trialEntries(root["trial_results"]).compactMap(makeTrial)
    if trials.isEmpty, let jobDir {
      trials = trialDirectories(jobDir).compactMap { entry in makeTrial(entry) }
    }

    let startedAt = timestamp(root["started_at"])
    let finishedAt = timestamp(root["finished_at"])
    let passed = trials.count { $0.status == "passed" }
    let failed = trials.count { $0.status == "failed" }
    let running = trials.count { $0.status == "running" }

    var record = CodingBenchRecord(
      dataset: dataset, agent: agent, model: model,
      total: total, passed: passed, failed: failed, running: running,
      pending: max(total - passed - failed - running, 0),
      tokensIn: trials.reduce(0) { $0 + ($1.tokensIn ?? 0) },
      tokensOut: trials.reduce(0) { $0 + ($1.tokensOut ?? 0) },
      startedAt: startedAt, finishedAt: finishedAt,
      wallSeconds: startedAt.flatMap { start in finishedAt.map { $0 - start } },
      medianTaskSeconds: medianElapsed(trials), trials: trials)
    record.jobDir = jobDir
    record.effort = effort
    return record
  }

  /// Rows while a job is still in flight: directories carrying `result.json`
  /// are closed trials; the newest-created directory without one is the
  /// running trial, its elapsed from the directory creation time. Aggregates
  /// match parse(); startedAt/finishedAt stay nil until the job result lands.
  /// nil only when the job directory does not exist.
  public static func parseLive(
    _ jobDir: String, total: Int, model: String, dataset: String, agent: String,
    effort: String = "none"
  ) -> CodingBenchRecord? {
    let fm = FileManager.default
    guard fm.fileExists(atPath: jobDir) else { return nil }
    let names = (try? fm.contentsOfDirectory(atPath: jobDir))?.sorted() ?? []
    var trials: [CodingBenchTrial] = []
    var bare: [(task: String, created: Date)] = []
    for name in names {
      let url = URL(fileURLWithPath: jobDir).appendingPathComponent(name)
      var isDirectory: ObjCBool = false
      guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue
      else { continue }
      let resultJSON = url.appendingPathComponent("result.json")
      if let data = try? Data(contentsOf: resultJSON),
        let entry = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        let trial = makeTrial(entry)
      {
        trials.append(trial)
        continue
      }
      // No readable result.json yet: candidate for the running row.
      guard let created = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
      else { continue }
      bare.append((task: taskFromDirectory(name), created: created))
    }
    if let newest = bare.max(by: { $0.created < $1.created }) {
      trials.append(
        CodingBenchTrial(
          task: newest.task, status: "running",
          elapsedSeconds: Date().timeIntervalSince(newest.created),
          tokensIn: nil, tokensOut: nil, failure: nil, finishedAt: nil))
    }

    let passed = trials.count { $0.status == "passed" }
    let failed = trials.count { $0.status == "failed" }
    let running = trials.count { $0.status == "running" }
    var record = CodingBenchRecord(
      dataset: dataset, agent: agent, model: model,
      total: total, passed: passed, failed: failed, running: running,
      pending: max(total - passed - failed - running, 0),
      tokensIn: trials.reduce(0) { $0 + ($1.tokensIn ?? 0) },
      tokensOut: trials.reduce(0) { $0 + ($1.tokensOut ?? 0) },
      startedAt: nil, finishedAt: nil, wallSeconds: nil,
      medianTaskSeconds: medianElapsed(trials), trials: trials)
    record.jobDir = jobDir
    record.effort = effort
    return record
  }

  /// Median of elapsedSeconds over trials with elapsed != nil; nil when none.
  private static func medianElapsed(_ trials: [CodingBenchTrial]) -> Double? {
    let values = trials.compactMap { $0.elapsedSeconds }.sorted()
    guard !values.isEmpty else { return nil }
    if values.count.isMultiple(of: 2) {
      return (values[values.count / 2 - 1] + values[values.count / 2]) / 2
    }
    return values[values.count / 2]
  }

  /// Trial directory names are `<task>__<hash>`; the task is everything
  /// before the last "__".
  private static func taskFromDirectory(_ name: String) -> String {
    guard let range = name.range(of: "__", options: .backwards) else { return name }
    return String(name[..<range.lowerBound])
  }

  /// Most recently closed failed trial → "<exception_type> — <task>, closed
  /// HH:mm" (local zone); reward failures carry no ": ", so the whole cell
  /// text ("reward 0") is the summary. nil when no failed trial.
  public static func lastErrorSummary(_ trials: [CodingBenchTrial]) -> String? {
    let failed = trials.filter { $0.status == "failed" && $0.finishedAt != nil }
    guard
      let latest = failed.max(by: { ($0.finishedAt ?? 0) < ($1.finishedAt ?? 0) }),
      let finishedAt = latest.finishedAt, let failure = latest.failure
    else { return nil }
    let text = failure.components(separatedBy: ": ").first ?? failure
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "HH:mm"
    let clock = formatter.string(from: Date(timeIntervalSince1970: finishedAt))
    return "\(text) — \(latest.task), closed \(clock)"
  }

  /// Trial directories in name order; only entries carrying `trial_name` count,
  /// so nested `agent/` and `verifier/` artifacts are skipped.
  private static func trialDirectories(_ jobDir: String) -> [[String: Any]] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: jobDir))?.sorted() ?? []
    return names.compactMap { name in
      let url = URL(fileURLWithPath: jobDir).appendingPathComponent(name)
        .appendingPathComponent("result.json")
      guard let data = try? Data(contentsOf: url),
        let entry = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        entry["trial_name"] as? String != nil
      else { return nil }
      return entry
    }
  }

  private static func trialEntries(_ value: Any?) -> [[String: Any]] {
    value as? [[String: Any]] ?? []
  }

  /// One `trial_results` entry (or trial `result.json`) → a row. nil when the
  /// entry names no task.
  private static func makeTrial(_ entry: [String: Any]) -> CodingBenchTrial? {
    guard let task = entry["task_name"] as? String else { return nil }
    // Status order mirrors the contract: unfinished trial first, then
    // exception, then rewards.
    let finishedAt = entry["finished_at"]
    let isRunning = finishedAt == nil || finishedAt is NSNull
    let status: String
    let failure: String?
    if isRunning {
      status = "running"
      failure = nil
    } else if let exception = entry["exception_info"] as? [String: Any] {
      status = "failed"
      let parts = [
        exception["exception_type"] as? String, exception["exception_message"] as? String,
      ]
      .compactMap { $0 }
      failure = parts.isEmpty ? nil : parts.joined(separator: ": ")
    } else {
      let rewards =
        (entry["verifier_result"] as? [String: Any])?["rewards"] as? [String: Any] ?? [:]
      let numeric = rewards.compactMapValues { $0 as? NSNumber }
      let values = Array(numeric.values)
      if values.contains(where: { $0.doubleValue >= 1 }) {
        status = "passed"
        failure = nil
      } else {
        status = "failed"
        // Deterministic pick: the conventional "reward" metric first, then
        // the alphabetically first key (a dict's order is unspecified).
        let named = numeric["reward"] ?? numeric.keys.sorted().first.flatMap { numeric[$0] }
        if let first = named {
          let value = first.doubleValue
          failure = value == value.rounded() ? "reward \(Int(value))" : "reward \(value)"
        } else {
          failure = "no reward"
        }
      }
    }
    // Elapsed: the trial's own window first, the agent execution window as
    // the fallback. A running trial never has one.
    var elapsed: Double?
    if !isRunning {
      if let end = timestamp(finishedAt), let start = timestamp(entry["started_at"]) {
        elapsed = end - start
      } else if let agentExecution = entry["agent_execution"] as? [String: Any],
        let end = timestamp(agentExecution["finished_at"]),
        let start = timestamp(agentExecution["started_at"])
      {
        elapsed = end - start
      }
    }
    let agentResult = entry["agent_result"] as? [String: Any]
    return CodingBenchTrial(
      task: task, status: status, elapsedSeconds: elapsed,
      tokensIn: (agentResult?["n_input_tokens"] as? NSNumber)?.intValue,
      tokensOut: (agentResult?["n_output_tokens"] as? NSNumber)?.intValue,
      failure: failure, finishedAt: timestamp(finishedAt))
  }

  // MARK: - Timestamps

  // Python/pydantic emits ISO8601 with up to six fractional digits
  // ("2026-12-16T12:34:56.789012Z") and sometimes without ("…:56Z"); the
  // offset form is "+00:00". A stamp with no designator is handled below, in
  // the local zone. Floor everything so all forms land on the same whole-second
  // epoch.
  private static let isoFormatters: [ISO8601DateFormatter] = {
    let withFraction = ISO8601DateFormatter()
    withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let withoutFraction = ISO8601DateFormatter()
    withoutFraction.formatOptions = [.withInternetDateTime]
    return [withFraction, withoutFraction]
  }()

  /// Harbor 0.28 writes `started_at`/`finished_at` as **naive local** time
  /// (`2026-12-16T23:04:11.241695`) while `updated_at` is UTC-aware — read a
  /// designator-less stamp in the local zone, not UTC.
  private static let naiveFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
    return formatter
  }()

  private static func timestamp(_ value: Any?) -> Double? {
    guard let raw = value as? String else { return nil }
    for formatter in isoFormatters {
      if let date = formatter.date(from: raw) {
        return floor(date.timeIntervalSince1970)
      }
    }
    // Fractional digits are irrelevant here: everything floors to whole seconds.
    let head = raw.split(separator: ".").first.map(String.init) ?? raw
    if let date = naiveFormatter.date(from: head) {
      return floor(date.timeIntervalSince1970)
    }
    return nil
  }
}
