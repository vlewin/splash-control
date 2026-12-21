import Foundation
import Testing

@testable import SplashControl

// CodingBenchEngine contract: harbor argv shape, job-name format, preflight
// blocked-reason order, and persisted history behaviour. No process spawning,
// no network, no refreshPreflight calls.

private func record(
  dataset: String = "d", agent: String = "a", model: String = "m", finishedAt: Double? = nil,
  jobDir: String? = nil, total: Int = 1, effort: String? = nil
) -> CodingBenchRecord {
  var rec = CodingBenchRecord(
    dataset: dataset, agent: agent, model: model, jobDir: jobDir, total: total, passed: 0,
    failed: 0,
    running: 1, pending: 0, tokensIn: 0, tokensOut: 0, startedAt: nil, finishedAt: finishedAt,
    wallSeconds: nil, medianTaskSeconds: nil, trials: [])
  rec.effort = effort
  return rec
}

@Test func argumentsEmptyJobsDirUsesDefault() {
  let expected = [
    "run", "-d", "dataset-x", "-c", "/tmp/cfg.json", "-n", "1", "--n-tasks", "10",
    "-o", CodingBenchEngine.defaultJobsDir, "--job-name", "job-x",
    "--effort", "none",
    "--base-url", "http://127.0.0.1:8000/v1",
    "--api-key-name", "OPENAI_API_KEY",
    "--skip-model-parsing-and-provider-mapping",
    "--api-format", "openai_chat_completions",
  ]
  #expect(
    CodingBenchEngine.arguments(
      model: "model-x", dataset: "dataset-x", agent: "terminus-2", jobsDir: "", jobName: "job-x",
      port: 8000, taskCount: 10, configPath: "/tmp/cfg.json") == expected)
}

@Test func argumentsCustomJobsDirWithSpaces() {
  let custom = "/tmp/my jobs dir"
  let args = CodingBenchEngine.arguments(
    model: "m", dataset: "d", agent: "terminus-2", jobsDir: custom, jobName: "j", port: 1234,
    taskCount: 10, configPath: "/tmp/cfg.json")
  #expect(args == [
    "run", "-d", "d", "-c", "/tmp/cfg.json", "-n", "1", "--n-tasks", "10",
    "-o", custom, "--job-name", "j",
    "--effort", "none",
    "--base-url", "http://127.0.0.1:1234/v1",
    "--api-key-name", "OPENAI_API_KEY",
    "--skip-model-parsing-and-provider-mapping",
    "--api-format", "openai_chat_completions",
  ])
}

// Harbor's installed/* agents (claude-code, codex, mini-swe-agent) call the
// endpoint from inside the task container, where 127.0.0.1 is the container.
@Test func argumentsInstalledAgentUsesDockerAlias() {
  let args = CodingBenchEngine.arguments(
    model: "m", dataset: "d", agent: "mini-swe-agent", jobsDir: "", jobName: "j", port: 9000,
    taskCount: 10, configPath: "/tmp/c.json")
  #expect(args.contains("http://host.docker.internal:9000/v1"))
  #expect(!args.contains("127.0.0.1"))
}

// Tasks per run is configurable; a hand-edited 0 or negative must not reach
// harbor as --n-tasks 0.
@Test func argumentsTaskCountFlowsThroughAndClamps() {
  func taskCountArg(_ taskCount: Int) -> String? {
    let args = CodingBenchEngine.arguments(
      model: "m", dataset: "d", agent: "terminus-2", jobsDir: "", jobName: "j", port: 8000,
      taskCount: taskCount, configPath: "/tmp/c.json")
    guard let index = args.firstIndex(of: "--n-tasks") else { return nil }
    return args[args.index(after: index)]
  }
  #expect(taskCountArg(25) == "25")
  #expect(taskCountArg(0) == "1")
}

// --effort is per-agent: CodingBenchEffort decides the flag and coerces the
// menu value (claude-code has no "none"); agents without a menu omit it.
@Test func argumentsCarriesPerAgentEffort() {
  func effortArgs(agent: String, effort: String) -> [String] {
    let args = CodingBenchEngine.arguments(
      model: "m", dataset: "d", agent: agent, effort: effort, jobsDir: "", jobName: "j",
      port: 8000, taskCount: 10, configPath: "/tmp/c.json")
    guard let index = args.firstIndex(of: "--effort") else { return [] }
    return [args[index], args[args.index(after: index)]]
  }
  #expect(effortArgs(agent: "terminus-2", effort: "high") == ["--effort", "high"])
  #expect(effortArgs(agent: "claude-code", effort: "none") == ["--effort", "low"])
  #expect(effortArgs(agent: "pi", effort: "off") == ["--effort", "off"])
  #expect(effortArgs(agent: "opencode-v2", effort: "high") == ["--effort", "high"])
  #expect(effortArgs(agent: "custom-agent", effort: "high") == [])
}

@Test func jobConfigCapsTrialTime() throws {
  let data = CodingBenchEngine.jobConfig(
    model: "m", agent: "terminus-2", suite: CodingBenchEngine.suite(for: "livecodebench/livecodebench"))
  let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
  let agents = try #require(root["agents"] as? [[String: Any]])
  #expect(agents.count == 1)
  #expect(agents[0]["name"] as? String == "terminus-2")
  #expect(agents[0]["model_name"] as? String == "m")
  #expect(agents[0]["override_timeout_sec"] as? Int == CodingBenchEngine.agentTimeoutSeconds)
  let verifier = try #require(root["verifier"] as? [String: Any])
  #expect(verifier["override_timeout_sec"] as? Int == CodingBenchEngine.verifierTimeoutSeconds)
}

@Test func jobNameFormatIsUTCString() {
  var components = DateComponents()
  components.year = 2026
  components.month = 12
  components.day = 16
  components.hour = 12
  components.minute = 34
  components.second = 56
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(identifier: "UTC")!
  let date = calendar.date(from: components)!
  #expect(CodingBenchEngine.jobName(for: date) == "coding-20261216-123456")
}

@Test func blockedReasonFollowsCheckOrder() {
  #expect(
    CodingBenchPreflight(docker: true, harborVersion: "1.2", endpoint: true).blockedReason == nil)
  #expect(
    CodingBenchPreflight(docker: false, harborVersion: nil, endpoint: false).blockedReason
      == "Start Docker to run.")
  #expect(
    CodingBenchPreflight(docker: true, harborVersion: nil, endpoint: false).blockedReason
      == "Install Harbor (uv tool install harbor) to run.")
  #expect(
    CodingBenchPreflight(docker: true, harborVersion: "1.2", endpoint: false).blockedReason
      == "The Splash endpoint is not answering.")
}

@Test func historyMissingFileIsEmpty() {
  let url = FileManager.default.temporaryDirectory
    .appendingPathComponent("cb-missing-\(UUID().uuidString).json")
  #expect(CodingBenchHistory.load(from: url) == CodingBenchHistory())
}

@Test func historySaveLoadRoundTrip() throws {
  let url = FileManager.default.temporaryDirectory
    .appendingPathComponent("cb-roundtrip-\(UUID().uuidString).json")
  // An existing job dir: load() drops records whose directory is gone.
  let jobDir = FileManager.default.temporaryDirectory.path
  let history = CodingBenchHistory()
    .appending(record(model: "m1", finishedAt: 100, jobDir: jobDir))
    .appending(record(model: "m2", finishedAt: 200, jobDir: jobDir))
  history.save(to: url)
  #expect(CodingBenchHistory.load(from: url) == history)
}

// A record whose job directory is gone is dead weight: harbor deletes job dirs,
// and the History tab would keep showing runs nobody can open.
@Test func loadDropsRecordsWhoseJobDirIsGone() throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent("cb-gc-\(UUID().uuidString)")
  try fm.createDirectory(at: root, withIntermediateDirectories: true)
  let url = root.appendingPathComponent("history.json")
  let history = CodingBenchHistory(records: [
    record(model: "alive", finishedAt: 100, jobDir: root.path),
    record(model: "deleted", finishedAt: 200, jobDir: root.appendingPathComponent("gone").path),
    record(model: "unknown", finishedAt: 300, jobDir: nil),
  ])
  history.save(to: url)
  #expect(CodingBenchHistory.load(from: url).records.map(\.model) == ["alive"])
  // In-memory prune only: the file still holds all three until the next save.
  let onDisk = try JSONDecoder().decode(
    CodingBenchHistory.self, from: Data(contentsOf: url))
  #expect(onDisk.records.count == 3)
  try? fm.removeItem(at: root)
}

@Test func appendingKeepsLastFifty() {
  var history = CodingBenchHistory()
  for index in 0..<60 { history = history.appending(record(model: "m\(index)")) }
  #expect(history.records.count == 50)
  #expect(history.records.first == record(model: "m10"))
  #expect(history.records.last == record(model: "m59"))
}

@Test func previousSkipsOtherPairsAndBeforeItself() {
  let before = record(dataset: "d1", agent: "a1", model: "m1", finishedAt: 100)
  let history = CodingBenchHistory(records: [
    before,  // same pair as before: skipped
    record(dataset: "d2", agent: "a1", model: "m2", finishedAt: 200),  // other dataset
    record(dataset: "d1", agent: "a2", model: "m3", finishedAt: 300),  // other agent
    record(dataset: "d1", agent: "a1", model: "m2", finishedAt: 200),  // newest match
    record(dataset: "d1", agent: "a1", model: "m4", finishedAt: 400, total: 5),  // other count
  ])
  #expect(history.previous(dataset: "d1", agent: "a1", before: before)
    == record(dataset: "d1", agent: "a1", model: "m2", finishedAt: 200))
  #expect(history.previous(dataset: "d9", agent: "a1", before: before) == nil)
  #expect(
    CodingBenchHistory(records: [before])
      .previous(dataset: "d1", agent: "a1", before: before) == nil)
}

// The Δ baseline compares like with like: a run at a different task count is
// not comparable, so the search skips it and lands on the next equal-total
// record.
@Test func previousSkipsDifferentTotals() {
  let before = record(dataset: "d", agent: "a", model: "m1", finishedAt: 100, total: 10)
  let otherTotal = record(dataset: "d", agent: "a", model: "m9", finishedAt: 300, total: 5)
  let sameTotal = record(dataset: "d", agent: "a", model: "m2", finishedAt: 200, total: 10)
  let history = CodingBenchHistory(records: [before, sameTotal, otherTotal])
  #expect(history.previous(dataset: "d", agent: "a", before: before) == sameTotal)
}

// The Δ baseline is effort-specific: a run at a different reasoning effort
// is not comparable, so the search skips it.
@Test func previousSkipsDifferentEfforts() {
  let before = record(dataset: "d", agent: "a", model: "m1", finishedAt: 100, effort: "high")
  let otherEffort = record(dataset: "d", agent: "a", model: "m9", finishedAt: 300, effort: "low")
  let sameEffort = record(dataset: "d", agent: "a", model: "m2", finishedAt: 200, effort: "high")
  let history = CodingBenchHistory(records: [before, sameEffort, otherEffort])
  #expect(history.previous(dataset: "d", agent: "a", effort: "high", before: before) == sameEffort)
}

// Legacy records (no effort field) match the "none" effort.
@Test func previousMatchesLegacyNilEffortAsNone() {
  let before = record(dataset: "d", agent: "a", model: "m1", finishedAt: 100)
  let legacy = record(dataset: "d", agent: "a", model: "m2", finishedAt: 200, effort: nil)
  #expect(
    CodingBenchHistory(records: [before, legacy]).previous(
      dataset: "d", agent: "a", before: before) == legacy)
}

@Test func toolEnvironmentAddsGUIHiddenToolDirectories() {
  let env = CodingBenchEngine.toolEnvironment()
  let path = env["PATH"] ?? ""
  // GUI apps get launchd's bare PATH; uv installs and /usr/local/bin shims
  // (Kiri's docker, Docker Desktop) live in directories that PATH lacks.
  #expect(path.contains(NSHomeDirectory() + "/.local/bin"))
  #expect(path.contains("/usr/local/bin"))
  #expect(path.contains("/opt/homebrew/bin"))
}

/// A trial row for transition tests.
private func trialRow(
  _ task: String, _ status: String, finishedAt: Double? = nil, failure: String? = nil
) -> CodingBenchTrial {
  CodingBenchTrial(
    task: task, status: status, elapsedSeconds: nil, tokensIn: nil, tokensOut: nil,
    failure: failure, finishedAt: finishedAt)
}

@Test func newlyClosedTrialsReportsRunningAndAbsentOnly() {
  let runningA = trialRow("a", "running")
  let failedA = trialRow("a", "failed", finishedAt: 10, failure: "reward 0")
  let passedB = trialRow("b", "passed", finishedAt: 20)
  let runningC = trialRow("c", "running")
  // running → failed and absent → passed are reported; still-running is not.
  #expect(
    CodingBenchEngine.newlyClosedTrials(
      previous: [runningA, runningC], current: [failedA, runningC, passedB]) == [failedA, passedB])
  // Already-closed trials are not reported again.
  #expect(CodingBenchEngine.newlyClosedTrials(previous: [failedA], current: [failedA]) == [])
  // A still-running trial is not reported.
  #expect(CodingBenchEngine.newlyClosedTrials(previous: [runningC], current: [runningC]) == [])
}

@Test func tailReturnsLastLines() throws {
  let fm = FileManager.default
  let dir = fm.temporaryDirectory.appendingPathComponent("cb-tail-\(UUID().uuidString)")
  try fm.createDirectory(at: dir, withIntermediateDirectories: true)
  let lines = (1...100).map { "line \($0)" }
  try lines.joined(separator: "\n")
    .appending("\n")
    .write(to: dir.appendingPathComponent("job.log"), atomically: true, encoding: .utf8)
  #expect(CodingBenchEngine.tail(dir.path, lines: 6) == Array(lines.suffix(6)))
  // More requested than exist → all, in order.
  #expect(CodingBenchEngine.tail(dir.path, lines: 200) == lines)
  try? fm.removeItem(at: dir)
}

@Test func tailDropsPartialFirstLineInWindow() throws {
  // ~1.4 MB: larger than the 1 MiB read window, so the first window line
  // is a fragment and must be dropped.
  let fm = FileManager.default
  let dir = fm.temporaryDirectory.appendingPathComponent("cb-tail-big-\(UUID().uuidString)")
  try fm.createDirectory(at: dir, withIntermediateDirectories: true)
  let lines = (1...20000).map { "line \($0) " + String(repeating: "x", count: 60) }
  try lines.joined(separator: "\n")
    .appending("\n")
    .write(to: dir.appendingPathComponent("job.log"), atomically: true, encoding: .utf8)
  // 1500 of 20000 lines: the window starts inside an earlier line.
  #expect(CodingBenchEngine.tail(dir.path, lines: 1500) == Array(lines[18500...]))
  try? fm.removeItem(at: dir)
}

@Test func tailMissingFileIsEmpty() {
  let dir = FileManager.default.temporaryDirectory
    .appendingPathComponent("cb-tail-nope-\(UUID().uuidString)")
  #expect(CodingBenchEngine.tail(dir.path, lines: 6) == [])
}

// MARK: - Adapter folders

// The Adapter menu only offers folders that actually hold a PEFT adapter:
// direct subfolders of the root containing adapter_config.json.
@Test func adapterFoldersListsOnlyAdapterConfigFolders() throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent("cb-lora-\(UUID().uuidString)")
  try fm.createDirectory(at: root, withIntermediateDirectories: true)
  let withAdapter = root.appendingPathComponent("adapter-a")
  let withoutAdapter = root.appendingPathComponent("adapter-b")
  try fm.createDirectory(at: withAdapter, withIntermediateDirectories: true)
  try fm.createDirectory(at: withoutAdapter, withIntermediateDirectories: true)
  try Data("{}".utf8).write(to: withAdapter.appendingPathComponent("adapter_config.json"))
  // A plain file beside the folders is not a candidate.
  try Data("x".utf8).write(to: root.appendingPathComponent("plain-file"))
  #expect(CodingBenchEngine.adapterFolders(in: root.path) == [withAdapter.path])
  try? fm.removeItem(at: root)
}

@Test func adapterFoldersMissingRootIsEmpty() {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("cb-lora-nope-\(UUID().uuidString)")
  #expect(CodingBenchEngine.adapterFolders(in: root.path) == [])
}

// MARK: - Save decision (States 5–6)

/// A temp root with a real job dir and a history-file URL inside it. The caller
/// builds the engine, because the engine reads its history once at init. Tests
/// never touch the real Application Support folder.
private func tempRoot() throws -> (root: URL, url: URL, jobDir: String) {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("cb-decide-\(UUID().uuidString)")
  let jobDir = root.appendingPathComponent("coding-20261216-120000").path
  try FileManager.default.createDirectory(atPath: jobDir, withIntermediateDirectories: true)
  return (root, root.appendingPathComponent("history.json"), jobDir)
}

/// The records on disk at `url`; empty when no file was ever written.
private func recordsOnDisk(_ url: URL) throws -> [CodingBenchRecord] {
  guard let data = try? Data(contentsOf: url) else { return [] }
  return try JSONDecoder().decode(CodingBenchHistory.self, from: data).records
}

@Test @MainActor func finishStoresNothing() throws {
  let setup = try tempRoot()
  defer { try? FileManager.default.removeItem(at: setup.root) }
  // A run already on disk: finish() must leave history alone.
  let older = record(model: "older", finishedAt: 50, jobDir: setup.jobDir)
  CodingBenchHistory(records: [older]).save(to: setup.url)
  let engine = CodingBenchEngine(historyURL: setup.url)

  let finished = record(model: "fresh", finishedAt: 100, jobDir: setup.jobDir)
  engine.finish(finished)
  #expect(engine.phase == .finished(finished))
  #expect(engine.history.records == [older])  // loaded at init, not appended to
  #expect(try recordsOnDisk(setup.url) == [older])
}

@Test @MainActor func savePendingPersistsTheRecord() throws {
  let setup = try tempRoot()
  defer { try? FileManager.default.removeItem(at: setup.root) }
  let engine = CodingBenchEngine(historyURL: setup.url)
  let finished = record(model: "fresh", finishedAt: 100, jobDir: setup.jobDir)
  engine.finish(finished)

  engine.savePending()
  #expect(engine.phase == .saved(finished))
  #expect(try recordsOnDisk(setup.url) == [finished])  // survives a reload
  // One-shot: a second save changes nothing.
  engine.savePending()
  #expect(try recordsOnDisk(setup.url).count == 1)
}

@Test @MainActor func discardPendingWritesNothing() throws {
  let setup = try tempRoot()
  defer { try? FileManager.default.removeItem(at: setup.root) }
  let older = record(model: "older", finishedAt: 50, jobDir: setup.jobDir)
  CodingBenchHistory(records: [older]).save(to: setup.url)
  let engine = CodingBenchEngine(historyURL: setup.url)
  let finished = record(model: "fresh", finishedAt: 100, jobDir: setup.jobDir)
  engine.finish(finished)

  engine.discardPending()
  #expect(engine.phase == .discarded(finished))
  #expect(try recordsOnDisk(setup.url) == [older])
}

@Test @MainActor func undoFromSavedRemovesItFromDisk() throws {
  let setup = try tempRoot()
  defer { try? FileManager.default.removeItem(at: setup.root) }
  let engine = CodingBenchEngine(historyURL: setup.url)
  let finished = record(model: "fresh", finishedAt: 100, jobDir: setup.jobDir)
  engine.finish(finished)
  engine.savePending()

  engine.undoLastDecision()
  #expect(engine.phase == .finished(finished))
  #expect(engine.history.records.isEmpty)
  #expect(try recordsOnDisk(setup.url).isEmpty)
  // One-shot: from .finished the phase is already back.
  engine.undoLastDecision()
  #expect(engine.phase == .finished(finished))
}

@Test @MainActor func undoFromDiscardedReturnsToPending() throws {
  let setup = try tempRoot()
  defer { try? FileManager.default.removeItem(at: setup.root) }
  let engine = CodingBenchEngine(historyURL: setup.url)
  let finished = record(model: "fresh", finishedAt: 100, jobDir: setup.jobDir)
  engine.finish(finished)
  engine.discardPending()

  engine.undoLastDecision()
  #expect(engine.phase == .finished(finished))
  #expect(try recordsOnDisk(setup.url).isEmpty)  // a discard never wrote anything
}

// MARK: - Delete saved record / return to setup

@Test @MainActor func deleteSavedRemovesRecordButKeepsJobDir() throws {
  let setup = try tempRoot()
  defer { try? FileManager.default.removeItem(at: setup.root) }
  let kept = record(model: "kept", finishedAt: 50, jobDir: setup.jobDir)
  let gone = record(model: "gone", finishedAt: 100, jobDir: setup.jobDir)
  CodingBenchHistory(records: [kept, gone]).save(to: setup.url)
  let engine = CodingBenchEngine(historyURL: setup.url)

  engine.deleteSaved(gone)
  #expect(engine.history.records == [kept])
  #expect(CodingBenchHistory.load(from: setup.url).records == [kept])  // persisted
  // The job directory itself survives: only the history JSON changes.
  #expect(FileManager.default.fileExists(atPath: setup.jobDir))
}

@Test @MainActor func deleteSavedOnCurrentPhaseFallsBackToFinished() throws {
  let setup = try tempRoot()
  defer { try? FileManager.default.removeItem(at: setup.root) }
  let engine = CodingBenchEngine(historyURL: setup.url)
  let saved = record(model: "saved", finishedAt: 100, jobDir: setup.jobDir)
  engine.finish(saved)
  engine.savePending()

  engine.deleteSaved(saved)
  #expect(engine.phase == .finished(saved))
  #expect(engine.history.records.isEmpty)
}

@Test @MainActor func deleteSavedOtherRecordLeavesPhase() throws {
  let setup = try tempRoot()
  defer { try? FileManager.default.removeItem(at: setup.root) }
  let recordA = record(model: "a", finishedAt: 100, jobDir: setup.jobDir)
  let recordB = record(model: "b", finishedAt: 200, jobDir: setup.jobDir)
  // B already on disk; A is the freshly saved one driving the phase.
  CodingBenchHistory(records: [recordB]).save(to: setup.url)
  let engine = CodingBenchEngine(historyURL: setup.url)
  engine.finish(recordA)
  engine.savePending()

  engine.deleteSaved(recordB)
  #expect(engine.phase == .saved(recordA))
  #expect(engine.history.records == [recordA])
}

@Test @MainActor func returnToSetupFromDecidedStates() throws {
  let setup = try tempRoot()
  defer { try? FileManager.default.removeItem(at: setup.root) }
  let engine = CodingBenchEngine(historyURL: setup.url)
  let record = record(model: "m", finishedAt: 100, jobDir: setup.jobDir)
  engine.finish(record)

  engine.savePending()
  engine.returnToSetup()
  #expect(engine.phase == .idle)

  engine.finish(record)
  engine.discardPending()
  engine.returnToSetup()
  #expect(engine.phase == .idle)
}

@Test @MainActor func deleteSavedRebaselinesPrevious() throws {
  let setup = try tempRoot()
  defer { try? FileManager.default.removeItem(at: setup.root) }
  let older = record(
    dataset: "d", agent: "a", model: "m1", finishedAt: 50, jobDir: setup.jobDir)
  let newest = record(
    dataset: "d", agent: "a", model: "m2", finishedAt: 100, jobDir: setup.jobDir)
  CodingBenchHistory(records: [older, newest]).save(to: setup.url)
  let engine = CodingBenchEngine(historyURL: setup.url)

  engine.deleteSaved(newest)
  // Δ baseline falls back to the next-earlier matching record.
  #expect(engine.history.previous(dataset: "d", agent: "a", before: newest) == older)
}

@Test @MainActor func decisionsAreNoOpsOutsideFinished() throws {
  let setup = try tempRoot()
  defer { try? FileManager.default.removeItem(at: setup.root) }
  let engine = CodingBenchEngine(historyURL: setup.url)
  // Nothing has finished: no decision is pending, so all three do nothing.
  engine.savePending()
  engine.discardPending()
  engine.undoLastDecision()
  #expect(engine.phase == .idle)
  #expect(engine.history.records.isEmpty)
  #expect(try recordsOnDisk(setup.url).isEmpty)
}


@Test func terminalBenchGetsLongerCapsThanLiveCodeBench() {
  let lcb = CodingBenchEngine.suite(for: "livecodebench/livecodebench")
  #expect(lcb.agentTimeout == CodingBenchEngine.agentTimeoutSeconds)
  #expect(lcb.verifierTimeout == CodingBenchEngine.verifierTimeoutSeconds)
  let tb = CodingBenchEngine.suite(for: "terminal-bench@2.0")
  #expect(tb.dataset == "terminal-bench@2.0")
  #expect(tb.tasks.isEmpty)
  #expect(tb.agentTimeout == 900 && tb.verifierTimeout == 600)
}

@Test func quickSuitePinsItsTasksAndIgnoresTaskCount() {
  let args = CodingBenchEngine.arguments(
    model: "m", dataset: CodingBenchEngine.quickTerminalBench, agent: "pi", jobsDir: "/j",
    jobName: "n", port: 9000, taskCount: 3, configPath: "/c")
  #expect(args[args.firstIndex(of: "-d")! + 1] == "terminal-bench@2.0")
  #expect(args[args.firstIndex(of: "--n-tasks")! + 1] == String(CodingBenchEngine.quickTasks.count))
  let included = args.indices.filter { args[$0] == "-i" }.map { args[$0 + 1] }
  #expect(included == CodingBenchEngine.quickTasks)
}

@Test func fullDatasetKeepsRequestedCountAndNoFilter() {
  let args = CodingBenchEngine.arguments(
    model: "m", dataset: "terminal-bench@2.0", agent: "pi", jobsDir: "/j", jobName: "n",
    port: 9000, taskCount: 3, configPath: "/c")
  #expect(args[args.firstIndex(of: "--n-tasks")! + 1] == "3")
  #expect(!args.contains("-i"))
}

@Test func jobConfigPrefixesOpenCodeModelWithProvider() throws {
  func name(_ agent: String) throws -> String? {
    let data = CodingBenchEngine.jobConfig(
      model: "org/m:q", agent: agent, suite: CodingBenchEngine.suite(for: "d"))
    let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    return (json?["agents"] as? [[String: Any]])?.first?["model_name"] as? String
  }
  #expect(try name("opencode-v2") == "splash/org/m:q")
  #expect(try name("pi") == "org/m:q")
}
