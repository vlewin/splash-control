import Combine
import Foundation
import SplashControlKit

// Drives `harbor run` against the local Splash endpoint: preflight probes,
// process launch, result.json polling, and a persisted run history kept in
// the same Application Support folder as stats.json.

// MARK: - Preflight

struct CodingBenchPreflight: Equatable {
  var docker: Bool = false
  var harborVersion: String? = nil
  var endpoint: Bool = false
  var hasKey: Bool = false

  var harbor: Bool { harborVersion != nil }
  var ready: Bool { docker && harbor && endpoint }

  /// First failing check in order docker -> harbor -> endpoint; nil when ready.
  var blockedReason: String? {
    if !docker { return "Start Docker to run." }
    if !harbor { return "Install Harbor (uv tool install harbor) to run." }
    if !endpoint { return "The Splash endpoint is not answering." }
    return nil
  }
}

// MARK: - History

struct CodingBenchHistory: Codable, Equatable {
  var records: [CodingBenchRecord] = []

  nonisolated static var defaultURL: URL {
    ModelStats.directory.appendingPathComponent("coding-bench-history.json")
  }

  /// Empty history on missing or corrupt file. Records whose job directory no
  /// longer exists — and records that never recorded one — are dropped here,
  /// in memory only: the file keeps them until the next save writes the pruned
  /// set back.
  static func load(from url: URL = defaultURL) -> CodingBenchHistory {
    guard let data = try? Data(contentsOf: url) else { return CodingBenchHistory() }
    guard var history = try? JSONDecoder().decode(CodingBenchHistory.self, from: data) else {
      return CodingBenchHistory()
    }
    history.records = history.records.filter { record in
      guard let jobDir = record.jobDir else { return false }
      return FileManager.default.fileExists(atPath: jobDir)
    }
    return history
  }

  /// Atomic write; creates the containing directory when needed.
  func save(to url: URL = defaultURL) {
    let fm = FileManager.default
    try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let data = try? JSONEncoder().encode(self) else { return }
    try? data.write(to: url, options: .atomic)
  }

  /// Append, keeping only the newest 50 records.
  func appending(_ record: CodingBenchRecord) -> CodingBenchHistory {
    var copy = self
    copy.records.append(record)
    if copy.records.count > 50 { copy.records = Array(copy.records.suffix(50)) }
    return copy
  }

  /// Scan from the end: first record with matching dataset+agent+effort AND
  /// task count (record.total) whose (model, finishedAt) pair differs from
  /// `before`'s; nil if none. The pair check also skips `before` itself when
  /// it is stored. A different task count or effort is not a comparable
  /// baseline.
  func previous(
    dataset: String, agent: String, effort: String = "none", before: CodingBenchRecord
  ) -> CodingBenchRecord? {
    for record in records.reversed() {
      guard record.dataset == dataset, record.agent == agent else { continue }
      guard record.recordedEffort == effort else { continue }
      guard record.total == before.total else { continue }
      if record.model == before.model && record.finishedAt == before.finishedAt { continue }
      return record
    }
    return nil
  }
}

// MARK: - Engine

@MainActor
final class CodingBenchEngine: ObservableObject {
  enum Phase: Equatable {
    case idle
    case running
    /// Job result closed; the save/discard decision is still pending.
    case finished(CodingBenchRecord)
    case failed(String)
    /// The finished record was stored; undoable until a new run or a new save.
    case saved(CodingBenchRecord)
    /// The finished record was rejected; undoable the same way.
    case discarded(CodingBenchRecord)
  }

  @Published private(set) var phase: Phase = .idle
  @Published private(set) var live: CodingBenchRecord?
  /// Directory of the in-flight job (`<jobsDir>/<jobName>`); the RUN LOG card
  /// tails `<jobDir>/job.log`, which the view cannot locate otherwise.
  @Published private(set) var currentJobDir: String?
  @Published private(set) var preflight = CodingBenchPreflight()
  @Published private(set) var history: CodingBenchHistory
  /// Where the history persists. The app uses the default; tests point it at a
  /// temp file so they never touch Application Support.
  let historyURL: URL

  init(historyURL: URL = CodingBenchHistory.defaultURL) {
    self.historyURL = historyURL
    self.history = CodingBenchHistory.load(from: historyURL)
  }

  private var process: Process?
  private var pollTask: Task<Void, Never>?
  private var configURL: URL?

  nonisolated static var defaultJobsDir: String {
    ModelStats.directory.appendingPathComponent("harbor-jobs").path
  }

  nonisolated static func jobName(for date: Date) -> String {
    let formatter = DateFormatter()
    // Quoted prefix: c/o/d/i/n/g are reserved DateFormatter pattern letters.
    formatter.dateFormat = "'coding-'yyyyMMdd-HHmmss"
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.locale = Locale(identifier: "en_US_POSIX")
    return formatter.string(from: date)
  }

  /// Default tasks per run (`--n-tasks`); the config's `codingTaskCount`
  /// overrides it, minimum 1, no ceiling.
  nonisolated static let defaultTaskCount = 10

  /// Per-trial caps: terminal-bench's own agent timeouts run 900–12000 s
  /// (7h15m for the 10 tasks), so the suite is bounded here instead.
  nonisolated static let agentTimeoutSeconds = 300
  /// Verifier includes container exec and test startup; 30 s tripped
  /// VerifierTimeoutError on LiveCodeBench (120 s matches its shortest cap).
  nonisolated static let verifierTimeoutSeconds = 120

  /// Job config written per run: Harbor exposes no CLI flag for a flat
  /// timeout override, so the agent and verifier caps live here. The CLI
  /// fills base-url, key name, format, and reasoning effort on this agent.
  /// Dataset value of the pinned Terminal-Bench subset (`quickTasks`).
  nonisolated static let quickTerminalBench = "terminal-bench@2.0:quick"
  /// Easy/medium Terminal-Bench 2.0 tasks whose own agent cap is <= 900 s,
  /// one per category where possible, none needing a model download or a VM.
  /// Pinned so every run (base vs. adapter) scores the same tasks.
  nonisolated static let quickTasks = [
    "fix-git", "prove-plus-comm", "overfull-hbox", "cobol-modernization",
    "openssl-selfsigned-cert", "nginx-request-logging", "polyglot-c-py", "regex-log",
  ]

  /// What one dataset value runs: the Harbor dataset, an optional pinned
  /// task list, and per-trial caps sized to that benchmark.
  struct Suite: Equatable {
    let dataset: String
    let tasks: [String]
    let agentTimeout: Int
    let verifierTimeout: Int
  }

  /// Terminal-Bench trials run multi-step agent work in containers (900 s is
  /// the cap most of its easy/medium tasks declare); the 300/120 s defaults
  /// fit LiveCodeBench's single-answer tasks and would fail them on time.
  nonisolated static func suite(for value: String) -> Suite {
    if value == quickTerminalBench {
      return Suite(
        dataset: "terminal-bench@2.0", tasks: quickTasks, agentTimeout: 900, verifierTimeout: 600)
    }
    if value.hasPrefix("terminal-bench") {
      return Suite(dataset: value, tasks: [], agentTimeout: 900, verifierTimeout: 600)
    }
    return Suite(
      dataset: value, tasks: [], agentTimeout: agentTimeoutSeconds,
      verifierTimeout: verifierTimeoutSeconds)
  }

  /// Tasks a run schedules: the pinned list when the suite has one.
  nonisolated static func taskCount(_ requested: Int, suite: Suite) -> Int {
    suite.tasks.isEmpty ? max(requested, 1) : suite.tasks.count
  }

  /// Direct subfolders of `root` holding an `adapter_config.json` (a PEFT
  /// LoRA folder), as absolute paths sorted by name; [] when root is missing.
  nonisolated static func adapterFolders(in root: String = "~/lora") -> [String] {
    LoRAAdapters.adapterFolders(in: root)
  }

  nonisolated static func jobConfig(model: String, agent: String, suite: Suite) -> Data {
    let json: [String: Any] = [
      "agents": [
        [
          // OpenCode splits provider/model at the first "/" and sends only the
          // model part; a "splash/" prefix keeps the full Hub id on the wire.
          "name": agent, "model_name": agent.hasPrefix("opencode") ? "splash/\(model)" : model,
          "override_timeout_sec": suite.agentTimeout,
        ]
      ],
      "verifier": ["override_timeout_sec": suite.verifierTimeout],
    ]
    return (try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]))
      ?? Data("{}".utf8)
  }

  nonisolated static func arguments(
    model: String, dataset: String, agent: String, effort: String = "none", jobsDir: String,
    jobName: String, port: Int, taskCount: Int, configPath: String
  ) -> [String] {
    let trimmed = jobsDir.trimmingCharacters(in: .whitespaces)
    let resolved = trimmed.isEmpty ? defaultJobsDir : (trimmed as NSString).expandingTildeInPath
    let suite = suite(for: dataset)
    var args = [
      "run", "-d", suite.dataset, "-c", configPath, "-n", "1",
      "--n-tasks", String(Self.taskCount(taskCount, suite: suite)),
      "-o", resolved, "--job-name", jobName,
    ]
    for task in suite.tasks { args += ["-i", task] }
    // Reasoning effort is per-agent: agents without a Harbor menu
    // (custom) omit --effort entirely.
    args += CodingBenchEffort.arguments(effort, for: agent)
    // The model client's home decides the address: terminus-2 calls the
    // endpoint from Harbor's host process, where host.docker.internal does
    // not resolve; Harbor's installed/* agents (claude-code, codex,
    // mini-swe-agent) run inside the task container, where 127.0.0.1 is the
    // container itself and nothing listens.
    args += [
      "--base-url",
      "http://\(agent == "terminus-2" ? "127.0.0.1" : "host.docker.internal"):\(port)/v1",
      "--api-key-name", "OPENAI_API_KEY",
      "--skip-model-parsing-and-provider-mapping",
      "--api-format", "openai_chat_completions",
    ]
    return args
  }

  /// Last `lines` lines of <jobDir>/job.log; [] when the file is missing.
  /// Reads the last 1 MiB from the end instead of the whole file: job.log
  /// can reach megabytes and the RUN LOG card only needs the tail.
  nonisolated static func tail(_ jobDir: String, lines: Int) -> [String] {
    guard lines > 0 else { return [] }
    let url = URL(fileURLWithPath: jobDir).appendingPathComponent("job.log")
    guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
    defer { try? handle.close() }
    let size = handle.seekToEndOfFile()
    let window = min(size, UInt64(1024 * 1024))
    handle.seek(toFileOffset: size - window)
    guard let data = try? handle.read(upToCount: Int(window)), !data.isEmpty else { return [] }
    var text = String(decoding: data, as: UTF8.self)
    if size > window, let newline = text.firstIndex(of: "\n") {
      // The window starts mid-line: the first piece is a fragment.
      text = String(text[text.index(after: newline)...])
    }
    var pieces = text.components(separatedBy: "\n")
    // A trailing newline leaves one empty piece that is not a line.
    if pieces.last == "" { pieces.removeLast() }
    // The window already holds the whole file, or enough lines: done.
    if size <= window || pieces.count >= lines { return Array(pieces.suffix(lines)) }
    // The window held too few lines (pathologically long lines): read all.
    handle.seek(toFileOffset: 0)
    guard let full = try? handle.read(upToCount: Int(size)), !full.isEmpty else { return [] }
    pieces = String(decoding: full, as: UTF8.self).components(separatedBy: "\n")
    if pieces.last == "" { pieces.removeLast() }
    return pieces
  }

  /// Trials that closed between two polls: absent or running before,
  /// passed or failed now. Keyed by task; order follows `current`.
  nonisolated static func newlyClosedTrials(
    previous: [CodingBenchTrial], current: [CodingBenchTrial]
  ) -> [CodingBenchTrial] {
    let previousStatuses = Dictionary(
      previous.map { ($0.task, $0.status) }, uniquingKeysWith: { _, new in new })
    return current.filter { trial in
      guard trial.status == "passed" || trial.status == "failed" else { return false }
      switch previousStatuses[trial.task] {
      case "running", .none: return true
      default: return false
      }
    }
  }

  // MARK: - Preflight

  /// GUI apps inherit launchd's bare PATH, which hides `uv tool` installs
  /// (`~/.local/bin`), Homebrew and Docker Desktop's `/usr/local/bin` shim.
  nonisolated static func toolEnvironment() -> [String: String] {
    var env = ProcessInfo.processInfo.environment
    let current = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
    var dirs = current.split(separator: ":").map(String.init)
    for dir in [
      "/opt/homebrew/bin", "/usr/local/bin",
      NSHomeDirectory() + "/.local/bin", NSHomeDirectory() + "/.cargo/bin",
    ] where !dirs.contains(dir) {
      dirs.append(dir)
    }
    env["PATH"] = dirs.joined(separator: ":")
    return env
  }

  func refreshPreflight(port: Int, hasKey: Bool) async {
    let checks = await Task.detached {
      // docker info: exit status only, output to null.
      let dockerProcess = Process()
      dockerProcess.executableURL = URL(fileURLWithPath: "/usr/bin/env")
      dockerProcess.arguments = ["docker", "info"]
      dockerProcess.environment = CodingBenchEngine.toolEnvironment()
      dockerProcess.standardOutput = FileHandle.nullDevice
      dockerProcess.standardError = FileHandle.nullDevice
      var dockerUp = false
      do {
        try dockerProcess.run()
        dockerProcess.waitUntilExit()
        dockerUp = dockerProcess.terminationStatus == 0
      } catch {}

      // harbor --version: trimmed stdout when it exits 0 and output is non-empty.
      let versionProcess = Process()
      versionProcess.executableURL = URL(fileURLWithPath: "/usr/bin/env")
      versionProcess.arguments = ["harbor", "--version"]
      versionProcess.environment = CodingBenchEngine.toolEnvironment()
      versionProcess.standardError = FileHandle.nullDevice
      let pipe = Pipe()
      versionProcess.standardOutput = pipe
      do { try versionProcess.run() } catch { pipe.fileHandleForReading.closeFile() }
      let versionData = pipe.fileHandleForReading.readDataToEndOfFile()
      versionProcess.waitUntilExit()
      var version: String?
      if versionProcess.terminationStatus == 0,
        let text = String(data: versionData, encoding: .utf8)?
          .trimmingCharacters(in: .whitespacesAndNewlines),
        !text.isEmpty
      {
        version = text
      }

      let endpointUp = await SplashClient().health(port: port)
      return (dockerUp, version, endpointUp)
    }.value

    preflight = CodingBenchPreflight(
      docker: checks.0, harborVersion: checks.1, endpoint: checks.2, hasKey: hasKey)
  }

  // MARK: - Run lifecycle

  func start(
    model: String, dataset: String, agent: String, jobsDir: String, port: Int, apiKey: String?,
    taskCount: Int = CodingBenchEngine.defaultTaskCount, effort: String = "none",
    lora: String? = nil, serverEffort: String? = nil, freshStart: Bool = false
  ) {
    guard phase != .running else { return }
    let jobName = Self.jobName(for: Date())
    let recordEffort = CodingBenchEffort.resolve(effort, for: agent) ?? "omitted"
    // Same trimming/tilde rule as arguments(), so the poll reads the dir harbor writes to.
    let trimmed = jobsDir.trimmingCharacters(in: .whitespaces)
    let resolvedJobsDir =
      trimmed.isEmpty ? Self.defaultJobsDir : (trimmed as NSString).expandingTildeInPath
    try? FileManager.default.createDirectory(
      at: URL(fileURLWithPath: resolvedJobsDir), withIntermediateDirectories: true)

    let configURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("splash-control-harbor-\(UUID().uuidString).json")
    do {
      try Self.jobConfig(model: model, agent: agent, suite: Self.suite(for: dataset))
        .write(to: configURL, options: .atomic)
    } catch {
      phase = .failed("Harbor config could not be written: \(error.localizedDescription)")
      return
    }

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments =
      ["harbor"]
      + Self.arguments(
        model: model, dataset: dataset, agent: agent, effort: effort, jobsDir: jobsDir,
        jobName: jobName, port: port, taskCount: taskCount, configPath: configURL.path
      )
    var environment = Self.toolEnvironment()
    environment["OPENAI_API_KEY"] = (apiKey?.isEmpty == false) ? apiKey! : "dummy"
    process.environment = environment
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do {
      try process.run()
    } catch {
      try? FileManager.default.removeItem(at: configURL)
      phase = .failed("Harbor could not start: \(error.localizedDescription)")
      return
    }
    self.process = process
    self.configURL = configURL
    phase = .running
    currentJobDir = "\(resolvedJobsDir)/\(jobName)"
    live = nil
    // Harbor's own stdout/stderr go to /dev/null, so the tray log carries the
    // pointers: the job directory holds job.log and the per-trial results.
    SplashLog.shared.log(
      "coding_run_start job=\(jobName) tasks=\(Self.taskCount(taskCount, suite: Self.suite(for: dataset))) jobsDir=\(resolvedJobsDir) port=\(port)"
    )

    pollTask = Task { [weak self] in
      guard let self else { return }
      let resultURL = URL(fileURLWithPath: resolvedJobsDir)
        .appendingPathComponent(jobName)
        .appendingPathComponent("result.json")
      let jobDir = resultURL.deletingLastPathComponent().path
      // The server-side context a run cannot be compared without.
      func stamped(_ record: CodingBenchRecord) -> CodingBenchRecord {
        var record = record
        record.lora = lora.flatMap { $0.isEmpty ? nil : $0 }
        record.serverEffort = serverEffort
        record.freshStart = freshStart
        return record
      }
      func currentRecord() -> CodingBenchRecord? {
        guard let data = try? Data(contentsOf: resultURL) else { return nil }
        return CodingBenchParser.parse(
          data, model: model, dataset: dataset, agent: agent, jobDir: jobDir, effort: recordEffort
        ).map(stamped)
      }
      var previousTrials: [CodingBenchTrial] = []
      // One tray-log line per trial close, so the trail survives a closed
      // window; `previousTrials` is the previous tick's row set.
      func logClosures(_ trials: [CodingBenchTrial]) {
        for trial in CodingBenchEngine.newlyClosedTrials(previous: previousTrials, current: trials)
        {
          SplashLog.shared.log(
            "coding_trial_done task=\(trial.task) result=\(trial.status) reason=\(trial.failure ?? "-")"
          )
        }
        previousTrials = trials
      }
      while !Task.isCancelled {
        if let record = currentRecord(), record.finishedAt != nil {
          self.live = record
          logClosures(record.trials)
          SplashLog.shared.log(
            "coding_run_done job=\(jobName) total=\(record.total) passed=\(record.passed) failed=\(record.failed) detail=\(jobDir)/\(jobName)/job.log"
          )
          self.finish(record)
          return
        }
        // Job result unreadable or not finished yet: rows from the trial
        // directories, the in-flight trial included.
        if let liveRecord = CodingBenchParser.parseLive(
          jobDir, total: Self.taskCount(taskCount, suite: Self.suite(for: dataset)), model: model,
          dataset: dataset, agent: agent, effort: recordEffort
        ).map(stamped) {
          logClosures(liveRecord.trials)
          self.live = liveRecord
        }
        if let process = self.process, !process.isRunning {
          // Process exited: one final read decides finished vs failed.
          if let record = currentRecord(), record.finishedAt != nil {
            logClosures(record.trials)
            self.finish(record)
          } else {
            SplashLog.shared.log(
              "coding_run_failed job=\(jobName) status=\(process.terminationStatus) detail=\(jobDir)/\(jobName)/job.log"
            )
            self.cleanupConfig()
            self.phase = .failed("Harbor exited with status \(process.terminationStatus)")
            self.live = nil
          }
          return
        }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
      }
    }
  }

  /// True while a harbor child is running — quit/restart must not orphan it.
  var hasActiveRun: Bool { process?.isRunning == true }

  func cancel() {
    pollTask?.cancel()
    pollTask = nil
    if let process, process.isRunning {
      process.terminate()
      let pid = process.processIdentifier
      // SIGTERM is Harbor's graceful cancel; SIGKILL if it does not exit.
      DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
        if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
      }
    }
    cleanupConfig()
    process = nil
    live = nil
    currentJobDir = nil
    phase = .idle
  }

  /// Quit/restart path: stop Harbor before the app exits so a fresh instance
  /// cannot spawn a second job alongside an orphaned one.
  func stopForQuit() async {
    guard let process, process.isRunning else {
      cancel()
      return
    }
    pollTask?.cancel()
    pollTask = nil
    process.terminate()
    for _ in 0..<30 where process.isRunning {
      try? await Task.sleep(nanoseconds: 100_000_000)
    }
    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    cleanupConfig()
    self.process = nil
    live = nil
    currentJobDir = nil
    phase = .idle
  }

  /// The job result closed. Nothing is stored here: the record waits in memory
  /// for the user's save or discard decision (`savePending`/`discardPending`),
  /// and a new `start()` supersedes it.
  func finish(_ record: CodingBenchRecord) {
    pollTask?.cancel()
    pollTask = nil
    cleanupConfig()
    phase = .finished(record)
    live = nil
    process = nil
  }

  private func cleanupConfig() {
    if let configURL { try? FileManager.default.removeItem(at: configURL) }
    configURL = nil
  }

  /// Store the record the user kept: appended to history and written to disk.
  /// `.saved` keeps the record on screen until a new run or a new save.
  func savePending() {
    guard case .finished(let record) = phase else { return }
    history = history.appending(record)
    history.save(to: historyURL)
    phase = .saved(record)
  }

  /// Drop the record the user rejected. Nothing is persisted; the record stays
  /// on screen until a new run or a new save.
  func discardPending() {
    guard case .finished(let record) = phase else { return }
    phase = .discarded(record)
  }

  /// Undo the last save or discard: back to `.finished`, still undecided. A
  /// saved record leaves history and disk again; no timer is involved anywhere.
  func undoLastDecision() {
    switch phase {
    case .saved(let record):
      var copy = history
      // Newest match first: the saved record sits at the end of the window.
      let byJob = copy.records.lastIndex {
        $0.jobDir == record.jobDir && $0.finishedAt == record.finishedAt
      }
      if let index = byJob ?? copy.records.lastIndex(where: { $0 == record }) {
        copy.records.remove(at: index)
      }
      history = copy
      history.save(to: historyURL)
      phase = .finished(record)
    case .discarded(let record):
      phase = .finished(record)
    case .idle, .running, .finished, .failed:
      break
    }
  }

  /// Delete a stored record from history: the newest matching entry leaves
  /// `history.records` and the persisted file. The job directory on disk is
  /// untouched. When the deleted record is the one the `.saved` prompt shows,
  /// the phase falls back to `.finished` — same effect as Undo.
  func deleteSaved(_ record: CodingBenchRecord) {
    var copy = history
    // Newest match first: the saved record sits at the end of the window.
    let byJob = copy.records.lastIndex {
      $0.jobDir == record.jobDir && $0.finishedAt == record.finishedAt
    }
    if let index = byJob ?? copy.records.lastIndex(where: { $0 == record }) {
      copy.records.remove(at: index)
    }
    history = copy
    history.save(to: historyURL)
    if case .saved(let current) = phase,
      current.jobDir == record.jobDir, current.finishedAt == record.finishedAt
    {
      phase = .finished(current)
    }
  }

  /// Mockup rule: "Change setup" only appears once the record is decided. The
  /// running guard stops an accidental discard of an in-flight run.
  func returnToSetup() {
    guard phase != .running else { return }
    phase = .idle
  }
}
