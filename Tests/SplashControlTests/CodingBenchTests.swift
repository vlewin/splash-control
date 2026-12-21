import Foundation
import Testing

@testable import SplashControl

// Harbor result.json parsing: per-trial status rules, aggregate counts,
// median/tokens/wall seconds, the three ISO8601 shapes pydantic emits, and
// nil on malformed input. Pure logic — no fixtures, no process spawning.

private var utcCalendar: Calendar = {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(identifier: "UTC")!
  return calendar
}()

private let isoOutput: ISO8601DateFormatter = {
  let formatter = ISO8601DateFormatter()
  formatter.formatOptions = [.withInternetDateTime]
  return formatter
}()

private func utcDate(hour: Int, minute: Int = 0, second: Int = 0) -> Date {
  utcCalendar.date(
    from: DateComponents(
      year: 2026, month: 12, day: 16, hour: hour, minute: minute, second: second))!
}

/// An ISO8601 stamp on 2026-12-16, so trial windows read as offsets from noon.
private func stamp(hour: Int, minute: Int = 0, second: Int = 0) -> String {
  isoOutput.string(from: utcDate(hour: hour, minute: minute, second: second))
}

/// One trial_results entry; only the keys given are present.
private func makeTrial(
  task: String? = "task",
  started: String? = nil,
  finished: String? = nil,
  rewards: [String: Any]? = nil,
  exception: [String: Any]? = nil,
  tokensIn: Int? = nil,
  tokensOut: Int? = nil,
  agentStarted: String? = nil,
  agentFinished: String? = nil
) -> [String: Any] {
  var dict: [String: Any] = [:]
  if let task { dict["task_name"] = task }
  if let started { dict["started_at"] = started }
  if let finished { dict["finished_at"] = finished }
  if let rewards { dict["verifier_result"] = ["rewards": rewards] }
  if let exception { dict["exception_info"] = exception }
  if tokensIn != nil || tokensOut != nil {
    dict["agent_result"] = [
      "n_input_tokens": tokensIn.map { $0 as Any } ?? NSNull(),
      "n_output_tokens": tokensOut.map { $0 as Any } ?? NSNull(),
    ]
  }
  if agentStarted != nil || agentFinished != nil {
    dict["agent_execution"] = [
      "started_at": agentStarted.map { $0 as Any } ?? NSNull(),
      "finished_at": agentFinished.map { $0 as Any } ?? NSNull(),
    ]
  }
  return dict
}

private func parse(_ object: [String: Any]) throws -> CodingBenchRecord? {
  CodingBenchParser.parse(
    try JSONSerialization.data(withJSONObject: object),
    model: "test-model", dataset: "test-dataset", agent: "test-agent")
}

@Test("a completed ten-trial job aggregates counts, median, tokens and failure text")
func completedJob() throws {
  let record = try #require(
    try parse([
      "n_total_trials": 10,
      "started_at": stamp(hour: 12),
      "finished_at": stamp(hour: 13),
      "trial_results": [
        makeTrial(
          task: "t1", started: stamp(hour: 12), finished: stamp(hour: 12, second: 10),
          rewards: ["tests": 1], tokensIn: 100, tokensOut: 50),
        makeTrial(
          task: "t2", started: stamp(hour: 12), finished: stamp(hour: 12, second: 20),
          rewards: ["tests": 2]),
        makeTrial(
          task: "t3", started: stamp(hour: 12), finished: stamp(hour: 12, second: 30),
          rewards: ["tests": 0]),
        makeTrial(
          task: "t4", started: stamp(hour: 12), finished: stamp(hour: 12, second: 40),
          rewards: ["tests": 0.5]),
        makeTrial(
          task: "t5", started: stamp(hour: 12), finished: stamp(hour: 12, second: 50),
          exception: ["exception_type": "AgentTimeoutError", "exception_message": "boom"],
          tokensIn: 7, tokensOut: 3),
        makeTrial(
          task: "t6", started: stamp(hour: 12), finished: stamp(hour: 12, second: 60),
          exception: ["exception_type": "AgentError"]),
        // Finished but no trial-level start: elapsed falls back to the
        // agent_execution window.
        makeTrial(
          task: "t7", finished: stamp(hour: 12, second: 70),
          agentStarted: stamp(hour: 12, minute: 1, second: 40),
          agentFinished: stamp(hour: 12, minute: 2, second: 10)),
        makeTrial(
          task: "t8", started: stamp(hour: 12), finished: stamp(hour: 12, second: 80),
          rewards: [:]),
        makeTrial(task: "t9", started: stamp(hour: 12), tokensIn: 5, tokensOut: 2),
        // No task_name: the entry is skipped, not counted.
        makeTrial(task: nil, started: stamp(hour: 12), finished: stamp(hour: 12, second: 90)),
      ],
    ]))
  // Echoed caller values and root counts.
  #expect(record.model == "test-model")
  #expect(record.dataset == "test-dataset")
  #expect(record.agent == "test-agent")
  #expect(record.total == 10)
  #expect(record.passed == 2)
  #expect(record.failed == 6)
  #expect(record.running == 1)
  #expect(record.pending == 1)
  #expect(record.trials.count == 9)
  // Aggregates.
  #expect(record.wallSeconds == 3600)
  #expect(record.tokensIn == 112)
  #expect(record.tokensOut == 55)
  // sorted [10, 20, 30, 30, 40, 50, 60, 80] → even count, mean of middles.
  #expect(record.medianTaskSeconds == 35)
  #expect(record.trials[0].id == "t1")
  // Per-trial status and failure text.
  let byTask = Dictionary(uniqueKeysWithValues: record.trials.map { ($0.task, $0) })
  #expect(byTask["t1"]?.status == "passed")
  #expect(byTask["t2"]?.status == "passed")
  #expect(byTask["t2"]?.tokensIn == nil)  // agent_result absent
  #expect(byTask["t3"]?.status == "failed")
  #expect(byTask["t3"]?.failure == "reward 0")
  #expect(byTask["t4"]?.failure == "reward 0.5")
  #expect(byTask["t5"]?.failure == "AgentTimeoutError: boom")
  #expect(byTask["t6"]?.failure == "AgentError")  // missing message omitted
  #expect(byTask["t7"]?.failure == "no reward")  // verifier_result absent
  #expect(byTask["t7"]?.elapsedSeconds == 30)  // agent_execution window fallback
  #expect(byTask["t8"]?.failure == "no reward")  // rewards empty
  #expect(byTask["t9"]?.status == "running")
  #expect(byTask["t9"]?.elapsedSeconds == nil)
}

@Test("a running job reports nil finish, a running trial and the pending count")
func runningJob() throws {
  let record = try #require(
    try parse([
      "n_total_trials": 3,
      "started_at": stamp(hour: 12),
      "finished_at": NSNull(),
      "trial_results": [
        makeTrial(task: "run-a", started: stamp(hour: 12)),
        makeTrial(
          task: "run-b", started: stamp(hour: 12), finished: stamp(hour: 12, second: 5),
          rewards: ["tests": 1]),
      ],
    ]))
  #expect(record.startedAt != nil)
  #expect(record.finishedAt == nil)
  #expect(record.wallSeconds == nil)
  #expect(record.running == 1)
  #expect(record.passed == 1)
  #expect(record.failed == 0)
  #expect(record.pending == 1)  // 3 total, only 2 trials reported
  #expect(record.trials.first { $0.task == "run-a" }?.status == "running")
  #expect(record.trials.first { $0.task == "run-b" }?.status == "passed")
}

@Test("the three harbor timestamp formats parse to the same epoch")
func timestampFormats() throws {
  let expected = utcDate(hour: 12, minute: 34, second: 56).timeIntervalSince1970
  for started in [
    "2026-12-16T12:34:56.789012Z",  // pydantic six-digit fraction
    "2026-12-16T12:34:56+00:00",  // offset form
    "2026-12-16T12:34:56Z",  // no fraction
  ] {
    let record = try #require(
      try parse([
        "n_total_trials": 0, "started_at": started,
        "finished_at": "2026-12-16T12:35:06Z",
      ]))
    #expect(record.startedAt == expected)
    #expect(record.wallSeconds == 10)
  }
}

@Test("malformed input returns nil")
func malformedInput() throws {
  #expect(
    CodingBenchParser.parse(
      Data("not json".utf8), model: "m", dataset: "d", agent: "a") == nil)
  #expect(
    CodingBenchParser.parse(
      try JSONSerialization.data(withJSONObject: [1, 2]),
      model: "m", dataset: "d", agent: "a") == nil)  // array, not object
  #expect(try parse(["started_at": stamp(hour: 12)]) == nil)  // no n_total_trials
  #expect(try parse(["n_total_trials": "10"]) == nil)  // non-numeric
  #expect(try parse(["n_total_trials": NSNull()]) == nil)
}

@Test("a record without trial_results keeps the trial list empty")
func emptyTrials() throws {
  let record = try #require(try parse(["n_total_trials": 0, "started_at": stamp(hour: 12)]))
  #expect(record.trials.isEmpty)
  #expect(record.medianTaskSeconds == nil)
  #expect(record.pending == 0)
}
// What `harbor run` (0.28.0) really writes: `started_at`/`finished_at` as naive
// LOCAL stamps with six fractional digits and no `trial_results` key — a
// finished job whose per-task rows live in the trial directories.
@Test("harbor 0.28.0 job result parses naive local stamps and no trial rows")
func harbor028JobResultParses() throws {
  let stampFormat = DateFormatter()
  stampFormat.locale = Locale(identifier: "en_US_POSIX")
  stampFormat.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
  let start = Date().addingTimeInterval(-120)
  let startStamp = stampFormat.string(from: start)
  let finishStamp = stampFormat.string(from: start.addingTimeInterval(2))
  let json = """
    {"schema_version":1,"id":"297b1389","started_at":"\(startStamp).658547",
     "updated_at":"\(finishStamp)Z","finished_at":"\(finishStamp).400286",
     "n_total_trials":10,"stats":{"n_completed_trials":10,"n_errored_trials":10}}
    """
  let record = try #require(
    CodingBenchParser.parse(Data(json.utf8), model: "m", dataset: "d", agent: "a"))
  #expect(record.total == 10)
  #expect(record.pending == 10)
  #expect(record.trials.isEmpty)
  // A designator-less stamp read as UTC would land an hour off and make
  // wallSeconds negative; both must come out exact.
  #expect(record.startedAt == start.timeIntervalSince1970.rounded(.down))
  #expect(record.wallSeconds == 2)
}

// Harbor 0.28+ writes no `trial_results` into the job result: the per-task rows
// live in `<job dir>/<trial>/result.json`.
@Test("trial directories feed the rows when the job result carries none")
func trialDirectoriesFeedRows() throws {
  let dir = FileManager.default.temporaryDirectory
    .appendingPathComponent("coding-bench-\(UUID().uuidString)")
  for name in ["task-a__1", "task-b__2"] {
    try FileManager.default.createDirectory(
      at: dir.appendingPathComponent(name), withIntermediateDirectories: true)
  }
  let json: [String: String] = [
    "task-a__1": #"{"task_name":"task-a","trial_name":"task-a__1","started_at":"2026-12-16T12:00:00Z","finished_at":"2026-12-16T12:05:00Z","verifier_result":{"rewards":{"reward":1}}}"#,
    "task-b__2": #"{"task_name":"task-b","trial_name":"task-b__2","started_at":"2026-12-16T12:06:00Z","finished_at":"2026-12-16T12:09:00Z","exception_info":{"exception_type":"RuntimeError","exception_message":"boom"}}"#,
  ]
  for (name, body) in json {
    try body.write(
      to: dir.appendingPathComponent(name).appendingPathComponent("result.json"),
      atomically: true, encoding: .utf8)
  }
  let job = #"{"n_total_trials":2,"started_at":"2026-12-16T11:59:00Z","finished_at":"2026-12-16T12:09:30Z"}"#
  let record = try #require(
    CodingBenchParser.parse(
      Data(job.utf8), model: "m", dataset: "d", agent: "a", jobDir: dir.path))
  #expect(record.trials.map(\.task) == ["task-a", "task-b"])
  #expect(record.passed == 1)
  #expect(record.failed == 1)
  #expect(record.pending == 0)
  #expect(record.trials[1].failure == "RuntimeError: boom")
  #expect(record.jobDir == dir.path)  // the job dir rides along for load-time pruning
  try? FileManager.default.removeItem(at: dir)
}

/// A trial row for aggregate/summary tests.
private func trialRow(
  _ task: String, _ status: String, finishedAt: Double? = nil, failure: String? = nil
) -> CodingBenchTrial {
  CodingBenchTrial(
    task: task, status: status, elapsedSeconds: nil, tokensIn: nil, tokensOut: nil,
    failure: failure, finishedAt: finishedAt)
}

@Test("a trial's finishedAt parses Z-suffixed and naive local stamps")
func trialFinishedAtFormats() throws {
  // Z-suffixed: the epoch second of the stamp, floored.
  let zRecord = try #require(
    try parse([
      "n_total_trials": 1,
      "trial_results": [
        makeTrial(task: "z", started: stamp(hour: 12), finished: "2026-12-16T12:34:56.789012Z"),
      ],
    ]))
  #expect(
    zRecord.trials[0].finishedAt
      == utcDate(hour: 12, minute: 34, second: 56).timeIntervalSince1970)
  // Naive local: written and read back in the local zone.
  let formatter = DateFormatter()
  formatter.locale = Locale(identifier: "en_US_POSIX")
  formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
  let date = Date().addingTimeInterval(-60)
  let naiveRecord = try #require(
    try parse([
      "n_total_trials": 1,
      "trial_results": [
        makeTrial(
          task: "n", started: formatter.string(from: date), finished: formatter.string(from: date)),
      ],
    ]))
  #expect(naiveRecord.trials[0].finishedAt == date.timeIntervalSince1970.rounded(.down))
}

// While the job runs there is no job-level result.json to read: the rows come
// from the trial directories, and the newest directory without one is the
// running trial.
@Test("parseLive rows: closed dirs plus one running row from the newest bare dir")
func parseLiveRows() throws {
  let fm = FileManager.default
  let dir = fm.temporaryDirectory.appendingPathComponent("cb-live-\(UUID().uuidString)")
  func writeResult(_ name: String, _ json: String) throws {
    let trialDir = dir.appendingPathComponent(name)
    try fm.createDirectory(at: trialDir, withIntermediateDirectories: true)
    try json.write(
      to: trialDir.appendingPathComponent("result.json"), atomically: true, encoding: .utf8)
  }
  try writeResult(
    "alpha__aaaa111",
    #"{"task_name":"alpha","trial_name":"alpha__aaaa111","started_at":"2026-12-16T12:00:00Z","finished_at":"2026-12-16T12:05:00Z","verifier_result":{"rewards":{"reward":1}}}"#
  )
  try writeResult(
    "beta__bbbb222",
    #"{"task_name":"beta","trial_name":"beta__bbbb222","started_at":"2026-12-16T12:06:00Z","finished_at":"2026-12-16T12:08:00Z","exception_info":{"exception_type":"RuntimeError","exception_message":"boom"}}"#
  )
  // In-flight: created now, no result.json.
  try fm.createDirectory(at: dir.appendingPathComponent("gamma__cccc333"), withIntermediateDirectories: true)
  let record = try #require(
    CodingBenchParser.parseLive(dir.path, total: 10, model: "m", dataset: "d", agent: "a"))
  #expect(record.total == 10)
  #expect(record.jobDir == dir.path)
  #expect(record.passed == 1)
  #expect(record.failed == 1)
  #expect(record.running == 1)
  #expect(record.pending == 7)
  let byTask = Dictionary(uniqueKeysWithValues: record.trials.map { ($0.task, $0) })
  #expect(byTask["alpha"]?.status == "passed")
  #expect(byTask["beta"]?.status == "failed")
  #expect(byTask["beta"]?.failure == "RuntimeError: boom")
  let running = try #require(byTask["gamma"])
  #expect(running.task == "gamma")  // dir prefix before the last "__"
  #expect((running.elapsedSeconds ?? 0) > 0)
  #expect(running.finishedAt == nil)
  #expect(running.tokensIn == nil)
  try? fm.removeItem(at: dir)
}

@Test("parseLive in-flight is the newest-created bare dir, hidden once all close")
func parseLiveInFlightSelection() throws {
  let fm = FileManager.default
  let dir = fm.temporaryDirectory.appendingPathComponent("cb-live-newest-\(UUID().uuidString)")
  try fm.createDirectory(at: dir, withIntermediateDirectories: true)
  try fm.createDirectory(at: dir.appendingPathComponent("old__1111111"), withIntermediateDirectories: true)
  Thread.sleep(forTimeInterval: 0.05)  // distinct creation stamps
  try fm.createDirectory(at: dir.appendingPathComponent("new__2222222"), withIntermediateDirectories: true)
  let record = try #require(
    CodingBenchParser.parseLive(dir.path, total: 5, model: "m", dataset: "d", agent: "a"))
  #expect(record.running == 1)
  #expect(record.trials.first { $0.status == "running" }?.task == "new")
  // Both bare dirs close: no running row between trials.
  for name in ["old__1111111", "new__2222222"] {
    let task = String(name.split(separator: "_", omittingEmptySubsequences: false).first!)
    let json = #"{"task_name":"\#(task)","trial_name":"\#(name)","finished_at":"2026-12-16T12:00:00Z","verifier_result":{"rewards":{"reward":1}}}"#
    try json.write(
      to: dir.appendingPathComponent(name).appendingPathComponent("result.json"),
      atomically: true, encoding: .utf8)
  }
  let after = try #require(
    CodingBenchParser.parseLive(dir.path, total: 5, model: "m", dataset: "d", agent: "a"))
  #expect(after.running == 0)
  #expect(after.passed == 2)
  try? fm.removeItem(at: dir)
}

@Test("parseLive on a missing job dir is nil")
func parseLiveMissingDir() {
  #expect(
    CodingBenchParser.parseLive(
      FileManager.default.temporaryDirectory
        .appendingPathComponent("cb-nope-\(UUID().uuidString)").path,
      total: 10, model: "m", dataset: "d", agent: "a") == nil)
}

@Test("lastErrorSummary reports the newest closed failed trial")
func lastErrorSummaryBranches() {
  let formatter = DateFormatter()
  formatter.locale = Locale(identifier: "en_US_POSIX")
  formatter.dateFormat = "HH:mm"
  func closed(_ when: Double) -> String {
    formatter.string(from: Date(timeIntervalSince1970: when))
  }
  // Exception branch: only the first ": "-separated component.
  #expect(
    CodingBenchParser.lastErrorSummary([
      trialRow("t-pass", "passed", finishedAt: 300),
      trialRow("t-run", "running"),
      trialRow(
        "t-err", "failed", finishedAt: 100, failure: "ConnectionRefusedError: connect refused"),
    ]) == "ConnectionRefusedError — t-err, closed \(closed(100))")
  // Reward branch: no ": ", so the whole cell text is the summary.
  #expect(
    CodingBenchParser.lastErrorSummary([trialRow("t-err", "failed", finishedAt: 200, failure: "reward 0")])
      == "reward 0 — t-err, closed \(closed(200))")
  // The most recently closed failed trial wins.
  #expect(
    CodingBenchParser.lastErrorSummary([
      trialRow("t-old", "failed", finishedAt: 100, failure: "RuntimeError: boom"),
      trialRow("t-new", "failed", finishedAt: 200, failure: "reward 0"),
    ]) == "reward 0 — t-new, closed \(closed(200))")
  // No failed trial: hidden.
  #expect(CodingBenchParser.lastErrorSummary([trialRow("t-pass", "passed", finishedAt: 1)]) == nil)
  #expect(CodingBenchParser.lastErrorSummary([]) == nil)
}

// The caller records the run's effort level; rows written before it existed
// read back as "none".
@Test("effort rides through parse and recordedEffort defaults to none")
func effortRoundTrip() throws {
  let json = #"{"n_total_trials":0}"#
  let withEffort = try #require(
    CodingBenchParser.parse(
      Data(json.utf8), model: "m", dataset: "d", agent: "a", effort: "high"))
  #expect(withEffort.effort == "high")
  #expect(withEffort.recordedEffort == "high")
  #expect(
    try JSONDecoder().decode(CodingBenchRecord.self, from: JSONEncoder().encode(withEffort))
      == withEffort)
  let withoutEffort = try #require(
    CodingBenchParser.parse(Data(json.utf8), model: "m", dataset: "d", agent: "a"))
  #expect(withoutEffort.recordedEffort == "none")
}

// The job dir rides in the record so a stale history entry can be recognised
// and dropped; records written before it existed must still decode.
@Test("jobDir round-trips through encode/decode and is optional in older history files")
func jobDirRoundTrip() throws {
  let record = try #require(
    CodingBenchParser.parse(
      Data(#"{"n_total_trials":0}"#.utf8), model: "m", dataset: "d", agent: "a",
      jobDir: "/jobs/coding-20261216-120000"))
  #expect(record.jobDir == "/jobs/coding-20261216-120000")
  let encoded = try JSONEncoder().encode(record)
  #expect(try JSONDecoder().decode(CodingBenchRecord.self, from: encoded) == record)
  // The shape an older build wrote: no jobDir key at all.
  let legacy = #"{"dataset":"d","agent":"a","model":"m","total":0,"passed":0,"failed":0,"#
    + #""running":0,"pending":0,"tokensIn":0,"tokensOut":0,"trials":[]}"#
  let decoded = try #require(
    try JSONDecoder().decode(CodingBenchRecord.self, from: Data(legacy.utf8)))
  #expect(decoded.jobDir == nil)
  #expect(decoded.recordedEffort == "none")  // no effort key, same as jobDir
}

@Test func contextLabelShowsServerEffortAndAdapter() {
  var r = CodingBenchRecord(
    dataset: "d", agent: "opencode-v2", model: "m", total: 0, passed: 0, failed: 0, running: 0,
    pending: 0, tokensIn: 0, tokensOut: 0, trials: [])
  r.effort = "omitted"
  r.serverEffort = "xhigh"
  r.lora = "/tmp/lora/qwen4-opencode"
  #expect(r.contextLabel == "effort server xhigh · LoRA qwen4-opencode")
  r.effort = "high"
  r.lora = nil
  #expect(r.contextLabel == "effort high")
  r.freshStart = true
  #expect(r.contextLabel == "effort high · fresh")
  r.freshStart = false
  #expect(r.contextLabel == "effort high")
  r.freshStart = nil
  #expect(r.contextLabel == "effort high")
}

@Test func recordWithoutContextKeysStillDecodes() throws {
  let json = #"{"dataset":"d","agent":"a","model":"m","total":1,"passed":1,"failed":0,"running":0,"pending":0,"tokensIn":0,"tokensOut":0,"trials":[]}"#
  let r = try JSONDecoder().decode(CodingBenchRecord.self, from: Data(json.utf8))
  #expect(r.lora == nil && r.serverEffort == nil && r.freshStart == nil)
}
