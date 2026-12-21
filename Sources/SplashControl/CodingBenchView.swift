import AppKit
import SwiftUI

/// Statistics sub-tab three: the Harbor coding benchmark (10 pass/fail
/// agentic tasks) against the local endpoint. DESIGN.md § 2.1–2.3, § 2.6.
struct CodingBenchView: View {
  @Environment(\.uiScale) private var uiScale
  @ObservedObject var config: ConfigStore
  @ObservedObject var engine: CodingBenchEngine

  /// Wipes the SSD prefix cache and restarts the server before the run
  /// (config.codingFreshStart), applying `adapter` as a temporary LoRA
  /// override for this run only (nil = none). Returns false when the server
  /// did not come back, in which case the run is abandoned. Injected from
  /// DashboardView.
  var prepareFreshServer: ((String?) async -> Bool)? = nil

  /// Record picked in the saved-runs list (State 7); nil renders the phase's
  /// own record. Cleared when a new run starts.
  @State private var selected: CodingBenchRecord?

  /// Record awaiting the native delete confirmation (mockup State 7).
  @State private var pendingDelete: CodingBenchRecord?

  /// True while the Copy path icon is showing its checkmark (mockup State 4).
  @State private var copiedPath = false

  /// The Adapter row's pick for this run only: "" means None. Never persisted
  /// and never read from the config — the run applies it as a temporary
  /// server override, and the server returns to its normal setting afterwards.
  @State private var benchAdapter: String = ""

  /// True while the fresh-start server prepare runs after a Run click: the
  /// Run button is disabled and shows a spinner, so repeat clicks cannot
  /// stack server restarts. Cleared when the prepare returns, success or
  /// failure.
  @State private var isPreparing = false

  private var f: ScaledFont { ScaledFont(s: uiScale) }

  private var statusColWidth: CGFloat { 64 * uiScale }
  private var elapsedColWidth: CGFloat { 84 * uiScale }
  private var tokenColWidth: CGFloat { 84 * uiScale }

  private let datasetPresets: [(label: String, value: String)] = [
    ("Terminal-Bench 2.0", "terminal-bench@2.0"),
    ("Terminal-Bench quick (8)", CodingBenchEngine.quickTerminalBench),
    ("LiveCodeBench", "livecodebench/livecodebench"),
  ]
  private let agentPresets: [(label: String, value: String)] = [
    ("terminus-2", "terminus-2"), ("claude-code", "claude-code"),
    ("codex", "codex"), ("mini-swe-agent", "mini-swe-agent"),
    ("opencode-v2", "opencode-v2"), ("pi", "pi"),
  ]

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      switch engine.phase {
      case .idle, .failed:
        if let sel = selected {
          // State 8: viewing a saved run from setup.
          resultsCard(sel)
          resultsTableCard(sel)
          savedRunsCard
        } else {
          headerCard
          setupCard
          savedRunsCard
        }
      case .running:
        runningProgressCard
        runningTableCard
        CodingBenchLogCard(jobDir: engine.currentJobDir, record: engine.live)
      case .finished(let record):
        resultsCard(displayed(record))
        CodingBenchSaveCard(
          record: record, onSave: { engine.savePending() }, onDiscard: { engine.discardPending() })
        savedRunsCard
      case .saved(let record):
        resultsCard(displayed(record))
        decisionCard(record, title: "Saved to history")
        resultsTableCard(displayed(record))
        savedRunsCard
      case .discarded(let record):
        resultsCard(displayed(record))
        decisionCard(record, title: "Discarded")
        resultsTableCard(displayed(record))
        savedRunsCard
      }
    }
    .onAppear { ModelCatalog.refreshLocal() }
    .onChange(of: engine.phase) {
      // A new run supersedes any saved-run selection (State 7).
      if case .running = engine.phase { selected = nil }
    }
    .task(id: preflightKey) {
      // While blocked, re-probe until ready: starting Docker turns the line
      // green without switching tabs or relaunching.
      while !Task.isCancelled {
        await engine.refreshPreflight(
          port: config.config.port, hasKey: !(config.config.apiKey ?? "").isEmpty)
        if engine.preflight.ready { break }
        do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { break }
      }
    }
    // Native confirmation (mockup State 7): names what is lost and promises
    // the Harbor job folder survives. Same control as the Logs rotate dialog.
    .confirmationDialog(
      "Delete saved run?",
      isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
      presenting: pendingDelete
    ) { record in
      Button("Delete", role: .destructive) {
        // Deleting the phase record falls back to .finished inside the engine;
        // a selection of it would otherwise strand the "Viewing saved run"
        // badge, so clear it here just like Undo does.
        if selected == record { selected = nil }
        engine.deleteSaved(record)
      }
      Button("Cancel", role: .cancel) {}
    } message: { record in
      // One interpolated literal: a `+` chain of this length exceeds the CI
      // compiler's type-check time limit ("unable to type-check … in reasonable time").
      let model = ModelCatalog.displayName(for: record.model)
      let finished = when(record.finishedAt)
      Text(
        "Removes \(record.passed)/\(record.total) · \(model) · effort \(record.recordedEffort) · "
          + "\(finished) from the saved runs list and stops it feeding Δ comparisons. "
          + "Its Harbor job folder and logs stay on disk; they remain reachable via Open jobs folder."
      )
    }
  }

  // MARK: - Shared state

  private var preflightKey: String {
    let hasKey = (config.config.apiKey ?? "").isEmpty ? "nokey" : "key"
    let phaseToken: String
    switch engine.phase {
    case .idle: phaseToken = "idle"
    case .running: phaseToken = "running"
    case .finished(let record), .saved(let record), .discarded(let record):
      phaseToken = "fin-\(record.finishedAt ?? -1)"
    case .failed(let message): phaseToken = "fail-\(message)"
    }
    return "\(config.config.port)|\(hasKey)|\(phaseToken)"
  }

  /// Same trimming/tilde rule as CodingBenchEngine.start.
  private var resolvedJobsDir: String {
    let trimmed = config.config.codingJobsDir.trimmingCharacters(in: .whitespaces)
    let path = trimmed.isEmpty ? CodingBenchEngine.defaultJobsDir : trimmed
    return (path as NSString).expandingTildeInPath
  }

  /// Effort the current setup resolves to; "omitted" for agents that take none.
  private var selectedEffort: String {
    CodingBenchEffort.resolve(config.config.codingEffort, for: config.config.codingAgent)
      ?? "omitted"
  }

  private var lastMatchingRecord: CodingBenchRecord? {
    engine.history.records.last {
      $0.dataset == config.config.codingDataset && $0.agent == config.config.codingAgent
        && $0.recordedEffort == selectedEffort
    }
  }

  /// The record the header/table render: the saved-runs selection when set,
  /// else the phase's own record.
  private func displayed(_ record: CodingBenchRecord) -> CodingBenchRecord {
    selected ?? record
  }

  /// True in the setup phases, where a selection means browsing history
  /// (State 8) rather than a finished run's phase record.
  private var isSetupPhase: Bool {
    switch engine.phase {
    case .idle, .failed: return true
    case .running, .finished, .saved, .discarded: return false
    }
  }

  /// Saved-runs list (State 7): only when no run is in flight (the caller
  /// switches per phase) and the history is non-empty.
  @ViewBuilder
  private var savedRunsCard: some View {
    if !engine.history.records.isEmpty {
      CodingBenchHistoryCard(
        records: engine.history.records, selected: selected, onSelect: { selected = $0 },
        onRequestDelete: { pendingDelete = $0 })
    }
  }

  private func startRun() {
    // The fresh path restarts the server (~15 s) with no other feedback;
    // this guard backs the disabled button up against repeat clicks.
    guard !isPreparing else { return }
    // A picked adapter only takes effect on a server restart, so it forces
    // the fresh start regardless of the toggle — and so does a stored
    // everyday adapter: a no-adapter run must drop it.
    let storedAdapter = !(config.config.loraAdapter ?? "").isEmpty
    guard config.config.codingFreshStart || !benchAdapter.isEmpty || storedAdapter else {
      startEngineRun(freshStart: false)
      return
    }
    let prepare = prepareFreshServer
    isPreparing = true
    Task { @MainActor in
      defer { isPreparing = false }
      if let prepare, !(await prepare(benchAdapter.isEmpty ? nil : benchAdapter)) { return }
      startEngineRun(freshStart: true)
    }
  }

  private func startEngineRun(freshStart: Bool) {
    engine.start(
      model: config.config.model, dataset: config.config.codingDataset,
      agent: config.config.codingAgent, jobsDir: config.config.codingJobsDir,
      port: config.config.port, apiKey: config.config.apiKey,
      taskCount: config.config.codingTaskCount, effort: config.config.codingEffort,
      // The fresh path restarts under the run-only override (nil = none);
      // a plain run keeps the server's everyday adapter.
      lora: freshStart ? (benchAdapter.isEmpty ? nil : benchAdapter) : config.config.loraAdapter,
      serverEffort: config.config.reasoningEffort, freshStart: freshStart)
  }

  private func openJobsFolder() {
    let url = URL(fileURLWithPath: resolvedJobsDir)
    // start() creates the dir; opening before the first run must not be dead.
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    NSWorkspace.shared.open(url)
  }

  // MARK: - Formatting

  private func tokens(_ value: Int?) -> String {
    value?.formatted(.number.locale(Locale(identifier: "en_US_POSIX"))) ?? "—"
  }

  private func duration(_ seconds: Double?) -> String {
    guard let seconds, seconds.isFinite, seconds >= 0 else { return "—" }
    let total = Int(seconds.rounded())
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 { return "\(h) h \(m) min" }
    if m > 0 { return "\(m) min \(s) s" }
    return "\(s) s"
  }

  private func stamp(_ unix: Double?) -> String {
    guard let unix else { return "—" }
    let text = SplashLog.stamp.string(from: Date(timeIntervalSince1970: unix))
      .replacingOccurrences(of: "T", with: " ")
    return String(text.prefix(19))
  }

  /// The saved-runs list's "MMM d HH:mm" stamp; same formatter as
  /// CodingBenchHistoryCard's When cells.
  private static let whenFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "MMM d HH:mm"
    return formatter
  }()

  private func when(_ unix: Double?) -> String {
    guard let unix else { return "—" }
    return Self.whenFormatter.string(from: Date(timeIntervalSince1970: unix))
  }

  private func statusColor(_ status: String) -> Color {
    switch status {
    case "passed": return .green
    case "failed": return .red
    default: return .orange
    }
  }

  // MARK: - Cards

  private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    content()
      .padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
      .overlay(
        RoundedRectangle(cornerRadius: 12)
          .stroke(Color.primary.opacity(0.06), lineWidth: 0.5))
  }

  // MARK: - Idle / failed

  private var headerCard: some View {
    card {
      HStack(alignment: .center, spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text("Coding Benchmark")
            .font(f(.title3, .semibold))
            .lineLimit(1)
          Text("Pass/fail on agentic tasks, through Harbor against the local endpoint.")
            .font(f(.caption))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        Spacer(minLength: 12)
        // Permanent container (DESIGN.md § 2.11.3): the badge never vanishes.
        Text(lastBadgeText)
          .font(f(.caption2))
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .padding(.horizontal, 10)
          .padding(.vertical, 5)
          .background(Color.primary.opacity(0.04), in: Capsule())
      }
    }
  }

  private var lastBadgeText: String {
    guard let record = lastMatchingRecord else { return "No coding run recorded" }
    return "Last: \(record.passed)/\(record.total) · \(stamp(record.finishedAt))"
  }

  /// Pluralized Run label; follows the configured task count (mockup State 2).
  /// Tasks the run schedules: a pinned suite overrides the configured count.
  private var effectiveTaskCount: Int {
    CodingBenchEngine.taskCount(
      config.config.codingTaskCount,
      suite: CodingBenchEngine.suite(for: config.config.codingDataset))
  }

  private var runButtonLabel: String {
    let n = effectiveTaskCount
    return n == 1 ? "Run 1 Task" : "Run \(n) Tasks"
  }

  /// The prominent Run button (setup card and finished-results header). While
  /// a fresh-start prepare is in flight it shows a spinner + "Restarting
  /// server…" and is disabled, so repeat clicks cannot stack restarts.
  private var runButton: some View {
    Button {
      startRun()
    } label: {
      if isPreparing {
        HStack(spacing: 6) {
          ProgressView()
            .controlSize(.small)
          Text("Restarting server…")
        }
      } else {
        Label(runButtonLabel, systemImage: "play.fill")
      }
    }
    .buttonStyle(.borderedProminent)
    .tint(.blue)
    .disabled(!engine.preflight.ready || isPreparing)
  }

  private var setupCard: some View {
    card {
      VStack(alignment: .leading, spacing: 10) {
        Text("RUN SETUP")
          .font(f(.caption2, .bold))
          .foregroundStyle(.secondary)

        setupRow("Model", "Model served for the run") { modelMenu }
        setupRow("Dataset", "Harbor dataset · quick pins 8 tasks") { datasetMenu }
        setupRow("Agent", "Harness that drives the model") { agentMenu }
        setupRow("Effort", "Reasoning effort sent per request") { effortControl }
        // The adapter is the run's variable under test: it only loads at
        // server start, so the fresh restart below is what applies it.
        setupRow("Adapter", adapterCaption) { adapterMenu }
        // A picked adapter only applies on a restart, so the run forces a
        // fresh start: the switch is drawn locked ON (dimmed) while one is
        // selected; None restores the stored setting (mockup State 7).
        setupRow("Fresh server", "Restart and clear the prefix cache before the run") {
          ZoomSwitch(
            isOn: Binding(
              get: { !benchAdapter.isEmpty || config.config.codingFreshStart },
              set: { config.config.codingFreshStart = $0 }
            )
          )
          .disabled(!benchAdapter.isEmpty)
        }
        setupRow(
          "Tasks per run",
          pinnedTaskSuite ? "Fixed by the quick suite" : "Tasks sampled from the dataset"
        ) { taskCountControl }
        setupRow("Jobs folder", "Harbor writes each run here") { jobsField }
        if let record = lastMatchingRecord, (record.medianTaskSeconds ?? 0) > 0 {
          setupRow("Estimate", "From the last saved run of this setup") {
            Text(estimateText(record))
              .font(f(.caption))
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
        }
        preflightLine
        if let reason = warnText { warnBox(reason) }
        if !engine.preflight.harbor { installHintRow }

        HStack(spacing: 10) {
          Spacer()
          Button {
            openJobsFolder()
          } label: {
            Label("Open jobs folder", systemImage: "folder")
          }
          .buttonStyle(.bordered)
          runButton
        }
        if isPreparing {
          Text("Fresh server: clearing the prefix cache · the run starts when the server is ready")
            .font(f(size: 11))
            .foregroundStyle(.secondary)
        }
      }
    }
  }

  /// A setup row on the shared two-column form row (DESIGN.md §2.6): label in
  /// the label column, leading-aligned control, caption under the control.
  private func setupRow<Control: View>(
    _ title: String, _ caption: String = "", @ViewBuilder control: @escaping () -> Control
  ) -> some View {
    FormRow(title: title, subtitle: caption) { control() }
  }

  /// True when the dataset pins its own task list (the quick suite): the
  /// per-run count does not apply and the pinned list's length wins.
  private var pinnedTaskSuite: Bool {
    !CodingBenchEngine.suite(for: config.config.codingDataset).tasks.isEmpty
  }

  /// The Adapter row's caption: always present so the row never jumps (§2.6).
  private var adapterCaption: String {
    benchAdapter.isEmpty
      ? "Run with the model's own weights"
      : "This run only · the server returns to its normal setting afterwards."
  }

  /// Presets plus the stored value when it is not one of them.
  private func menuOptions(
    _ presets: [(label: String, value: String)], _ current: String
  ) -> [(label: String, value: String)] {
    var options = presets
    if !options.contains(where: { $0.value == current }) {
      options.append((label: current, value: current))
    }
    return options
  }

  private var datasetMenu: some View {
    SelectField(
      selection: Binding(
        get: { config.config.codingDataset }, set: { config.config.codingDataset = $0 }),
      options: menuOptions(datasetPresets, config.config.codingDataset), width: .l)
  }

  /// Shared by the number field and the stepper; a hand-typed 0 or negative
  /// clamps to 1 so harbor never gets --n-tasks 0. Reads the effective count
  /// so a pinned suite shows the 8 its own list pins, not the stored value.
  private var taskCountBinding: Binding<Int> {
    Binding(
      get: { effectiveTaskCount }, set: { config.config.codingTaskCount = max($0, 1) })
  }

  /// Number field pinned to the .s token plus the native stepper beside it
  /// (mockup State 2): trailing-aligned with the other setup rows.
  private var taskCountControl: some View {
    HStack(spacing: 4) {
      TextField("10", value: taskCountBinding, format: .number.grouping(.never))
        .zoomField()
        .controlWidth(.s, scale: uiScale)
      Stepper("Tasks per run", value: taskCountBinding, in: 1...Int.max)
        .labelsHidden()
    }
    // A pinned suite fixes its own task list; the count does not apply.
    .disabled(pinnedTaskSuite)
  }

  private var agentMenu: some View {
    SelectField(
      selection: Binding(
        get: { config.config.codingAgent },
        set: { newAgent in
          config.config.codingAgent = newAgent
          // Keep the stored effort when the new agent accepts it, else its default;
          // omitting agents (opencode-v2/custom) keep the stored value untouched.
          if let resolved = CodingBenchEffort.resolve(config.config.codingEffort, for: newAgent) {
            config.config.codingEffort = resolved
          }
        }),
      options: menuOptions(agentPresets, config.config.codingAgent), width: .l)
  }

  /// Per-agent effort menu; agents without options show a disabled "Omitted".
  @ViewBuilder
  private var effortControl: some View {
    if let options = CodingBenchEffort.options(for: config.config.codingAgent) {
      SelectField(
        selection: Binding(
          get: {
            CodingBenchEffort.resolve(config.config.codingEffort, for: config.config.codingAgent)
              ?? options[0]
          },
          set: { config.config.codingEffort = $0 }),
        options: options.map { (label: $0, value: $0) },
        width: .m)
    } else {
      SelectField(selection: .constant("omitted"), options: [("Omitted", "omitted")], width: .m)
        .disabled(true)
    }
  }

  /// Sentinel for the "Choose folder…" menu entry: selecting it opens the
  /// folder panel instead of becoming the selection.
  private static let adapterChooseSentinel = "__choose__"

  /// Panel settings copied from SettingsView.chooseLoRAAdapter. The pick is
  /// run-only: it never touches the stored config.
  private func chooseAdapterFolder() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.message = "Choose a PEFT LoRA adapter folder"
    panel.prompt = "Choose"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    benchAdapter = url.path
  }

  /// None first, then the served model's family's installed adapters, the
  /// picked folder when it is not one of them (never a blank menu), then
  /// Choose folder…. Every entry carries a value, so the selection always
  /// matches a tag.
  private var adapterOptions: [(label: String, value: String)] {
    var options: [(label: String, value: String)] = [("None", "")]
    let folders = LoRAAdapters.localAdapters(forModel: config.config.model)
    for folder in folders {
      options.append((label: (folder as NSString).lastPathComponent, value: folder))
    }
    if !benchAdapter.isEmpty, !folders.contains(benchAdapter) {
      options.append((label: (benchAdapter as NSString).lastPathComponent, value: benchAdapter))
    }
    options.append((label: "Choose folder…", value: Self.adapterChooseSentinel))
    return options
  }

  private var adapterMenu: some View {
    SelectField(
      selection: Binding(
        get: { benchAdapter },
        set: { value in
          if value == Self.adapterChooseSentinel {
            chooseAdapterFolder()
          } else {
            benchAdapter = value
          }
        }),
      options: adapterOptions, width: .l)
  }

  private var modelMenu: some View {
    var models = ModelCatalog.sortedByDisplayName(ModelCatalog.selectable())
    // Union in the configured id (DESIGN.md § 2.11.4): never an empty menu.
    if !models.contains(config.config.model) { models.insert(config.config.model, at: 0) }
    return SelectField(
      selection: Binding(
        get: { config.config.model }, set: { config.setModel($0) }),
      options: models.map { (label: ModelCatalog.displayName(for: $0), value: $0) },
      width: .xl)
  }

  private var jobsField: some View {
    TextField(
      displayPath(CodingBenchEngine.defaultJobsDir),
      text: Binding(
        get: { displayPath(config.config.codingJobsDir) },
        set: { config.config.codingJobsDir = $0 })
    )
    .zoomField()
    .controlWidth(.xl, scale: uiScale)
  }

  /// Home-abbreviated for display only; the stored value keeps its full form
  /// and the engine expands "~" when the run starts.
  private func displayPath(_ path: String) -> String {
    path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
  }

  private func estimateText(_ record: CodingBenchRecord) -> String {
    let n = effectiveTaskCount
    let trials = max(record.trials.count, 1)
    let seconds = (record.medianTaskSeconds ?? 0) * Double(n)
    let inTokens = Int((Double(record.tokensIn) / Double(trials) * Double(n)).rounded())
    let outTokens = Int((Double(record.tokensOut) / Double(trials) * Double(n)).rounded())
    return "≈ \(duration(seconds)) · ~\(tokens(inTokens)) in / \(tokens(outTokens)) out tokens"
  }

  private var preflightLine: some View {
    let p = engine.preflight
    let endpoint = "127.0.0.1:\(config.config.port)"
    return HStack(spacing: 12) {
      checkItem(p.docker, "Docker running", "Docker not running")
      checkItem(p.harbor, p.harborVersion.map { "Harbor \($0)" } ?? "", "Harbor missing")
      checkItem(p.endpoint, "Endpoint \(endpoint) answers", "Endpoint \(endpoint) not answering")
      checkItem(p.hasKey, "API key set", "API key unset")
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func checkItem(_ ok: Bool, _ okText: String, _ failText: String) -> some View {
    Text(ok ? okText : failText)
      .font(f(.caption))
      .foregroundStyle(ok ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.orange))
      .lineLimit(1)
  }

  /// Blocked reason wins; a failed launch message shows when preflight is
  /// otherwise ready.
  private var warnText: String? {
    if let reason = engine.preflight.blockedReason { return reason }
    if case .failed(let message) = engine.phase { return message }
    return nil
  }

  private func warnBox(_ message: String) -> some View {
    HStack(spacing: 8) {
      Image(systemName: "exclamationmark.triangle.fill")
        .font(f(.caption))
        .foregroundStyle(.orange)
      Text(message)
        .font(f(.caption))
        .foregroundStyle(.orange)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
  }

  /// The one blocked reason with a command behind it: a selectable monospaced
  /// tile plus a copy button (same shape as BenchScenarioPreview's prompt).
  private var installHintRow: some View {
    HStack(spacing: 8) {
      Text("uv tool install harbor")
        .font(f(size: 11, design: .monospaced))
        .foregroundStyle(.primary)
        .textSelection(.enabled)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.04)))
      Button {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("uv tool install harbor", forType: .string)
      } label: {
        Label("Copy", systemImage: "doc.on.doc")
          .font(f(size: 10))
      }
      .buttonStyle(.link)
    }
  }

  // MARK: - Running

  private var runningProgressCard: some View {
    card {
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .center, spacing: 12) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Coding Benchmark · running")
              .font(f(.title3, .semibold))
              .lineLimit(1)
            Text(runningSubtitle)
              .font(f(.caption))
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
          Spacer(minLength: 12)
          Button {
            engine.cancel()
          } label: {
            Label("Cancel Run", systemImage: "stop.fill")
          }
          .buttonStyle(.borderedProminent)
          .tint(.red)
        }
        progressBar
        TimelineView(.periodic(from: .now, by: 1)) { context in
          Text(runningLine(now: context.date))
            .font(f(.caption))
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .lineLimit(1)
        }
      }
    }
  }

  private var runningSubtitle: String {
    let record = engine.live
    return "\(record?.dataset ?? config.config.codingDataset) · "
      + "\(record?.agent ?? config.config.codingAgent) · "
      + "effort \(record?.recordedEffort ?? selectedEffort) · "
      + ModelCatalog.displayName(for: record?.model ?? config.config.model)
  }

  private var progressBar: some View {
    GeometryReader { geo in
      let fraction = min(1, max(0, runFraction))
      ZStack(alignment: .leading) {
        RoundedRectangle(cornerRadius: 4)
          .fill(Color.primary.opacity(0.06))
        RoundedRectangle(cornerRadius: 4)
          .fill(Color.accentColor)
          .frame(width: fraction * geo.size.width)
      }
    }
    .frame(height: 8)
  }

  private var runFraction: Double {
    guard let record = engine.live else { return 0 }
    return Double(record.passed + record.failed + record.running)
      / Double(max(record.total, 1))
  }

  private func runningLine(now: Date) -> String {
    guard let record = engine.live else { return "Starting Harbor…" }
    var text =
      "\(record.passed + record.failed + record.running) of \(record.total) tasks"
      + " · \(record.passed) passed · \(record.failed) failed"
    if let started = record.startedAt {
      text += " · \(duration(now.timeIntervalSince(Date(timeIntervalSince1970: started))))"
    }
    return text
  }

  private var runningTableCard: some View {
    card {
      VStack(alignment: .leading, spacing: 8) {
        Text("TASKS")
          .font(f(.caption2, .bold))
          .foregroundStyle(.secondary)
        taskTableHeader(failure: true, statusLabel: "STATUS")
        if let record = engine.live {
          let closed = record.trials.filter { $0.status != "running" }
          let visible = cappedClosedRows(closed)
          ForEach(visible) { trial in
            taskRow(trial, failure: true)
          }
          // Hidden between trials: the running row only exists while one runs.
          if let running = record.trials.first(where: { $0.status == "running" }) {
            taskRow(running, failure: true)
          }
          if closed.count > visible.count {
            Text("… \(closed.count - visible.count) more")
              .font(f(.caption))
              .foregroundStyle(.tertiary)
          }
          if record.pending > 0 {
            Text("… \(record.pending) queued")
              .font(f(.caption))
              .foregroundStyle(.tertiary)
          }
        } else {
          Text("Starting Harbor…")
            .font(f(.caption))
            .foregroundStyle(.tertiary)
        }
      }
    }
  }

  /// At most 5 closed rows, oldest-closed first (State 3): when the cap
  /// bites, failed rows survive preferentially and the remaining slots go
  /// to the newest passed rows.
  private func cappedClosedRows(_ closed: [CodingBenchTrial]) -> [CodingBenchTrial] {
    let byClose = { (a: CodingBenchTrial, b: CodingBenchTrial) in
      (a.finishedAt ?? 0) < (b.finishedAt ?? 0)
    }
    let ordered = closed.sorted(by: byClose)
    guard ordered.count > 5 else { return ordered }
    let failed = ordered.filter { $0.status == "failed" }
    guard failed.count < 5 else { return Array(failed.suffix(5)) }
    let passed = ordered.filter { $0.status == "passed" }
    return (failed + passed.suffix(5 - failed.count)).sorted(by: byClose)
  }

  /// Failures first, then everything else — concatenated filters keep each
  /// group's original order (sorted(by:) is not guaranteed stable).
  private func orderedTrials(_ record: CodingBenchRecord, first: String) -> [CodingBenchTrial] {
    record.trials.filter { $0.status == first } + record.trials.filter { $0.status != first }
  }

  private func taskTableHeader(failure: Bool, statusLabel: String = "RESULT") -> some View {
    HStack(spacing: 12) {
      Text("TASK").frame(maxWidth: .infinity, alignment: .leading)
      Text(statusLabel).frame(width: statusColWidth, alignment: .leading)
      Text("ELAPSED").frame(width: elapsedColWidth, alignment: .trailing)
      Text("TOKENS IN").frame(width: tokenColWidth, alignment: .trailing)
      Text("TOKENS OUT").frame(width: tokenColWidth, alignment: .trailing)
      if failure {
        Text("FAILURE").frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .font(f(size: 10, weight: .bold))
    .foregroundStyle(.tertiary)
  }

  private func numCell(_ text: String, width: CGFloat, color: Color = .secondary) -> some View {
    Text(text)
      .font(f(size: 11, design: .monospaced))
      .monospacedDigit()
      .foregroundStyle(color)
      .frame(width: width, alignment: .trailing)
  }

  private func taskRow(_ trial: CodingBenchTrial, failure: Bool) -> some View {
    HStack(spacing: 12) {
      Text(trial.task)
        .font(f(size: 11, design: .monospaced))
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(maxWidth: .infinity, alignment: .leading)
      Text(trial.status)
        .font(f(size: 11))
        .foregroundStyle(statusColor(trial.status))
        .frame(width: statusColWidth, alignment: .leading)
      numCell(duration(trial.elapsedSeconds), width: elapsedColWidth, color: .primary)
      numCell(tokens(trial.tokensIn), width: tokenColWidth)
      numCell(tokens(trial.tokensOut), width: tokenColWidth)
      if failure {
        Text(trial.failure ?? "—")
          .font(f(size: 11, design: .monospaced))
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .truncationMode(.tail)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  // MARK: - Finished

  private func resultsCard(_ record: CodingBenchRecord) -> some View {
    card {
      VStack(alignment: .leading, spacing: 14) {
        HStack(alignment: .center, spacing: 12) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Coding Benchmark")
              .font(f(.title3, .semibold))
              .lineLimit(1)
            Text(
              "\(record.dataset) · \(record.total) tasks · \(record.agent) · \(record.contextLabel) · "
                + ModelCatalog.displayName(for: record.model)
            )
            .font(f(.caption))
            .foregroundStyle(.secondary)
            .lineLimit(1)
          }
          Spacer(minLength: 12)
          // The Run button anchors the row height, so the conditional badge
          // cannot make the row jump (DESIGN.md § 2.11.3).
          if let sel = selected, isSetupPhase || sel != engine.history.records.last {
            HStack(spacing: 8) {
              Text("Viewing saved run · \(when(sel.finishedAt))")
                .font(f(.caption2))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.04), in: Capsule())
              Button(isSetupPhase ? "Back to setup" : "Latest") { selected = nil }
                .buttonStyle(.link)
            }
          } else {
            Text("Finished \(stamp(record.finishedAt)) · \(duration(record.wallSeconds))")
              .font(f(.caption2))
              .foregroundStyle(.secondary)
              .lineLimit(1)
              .padding(.horizontal, 10)
              .padding(.vertical, 5)
              .background(Color.primary.opacity(0.04), in: Capsule())
          }
          if let jobDir = record.jobDir {
            Button {
              NSPasteboard.general.clearContents()
              NSPasteboard.general.setString(jobDir, forType: .string)
              copiedPath = true
              Task {
                try? await Task.sleep(for: .seconds(1.5))
                copiedPath = false
              }
            } label: {
              Image(systemName: copiedPath ? "checkmark" : "doc.on.doc")
                .font(f(.caption))
            }
            .buttonStyle(.borderless)
            .help(copiedPath ? "Copied" : "Copy the job folder path")
            .accessibilityLabel(copiedPath ? "Job folder path copied" : "Copy job folder path")
          }
          runButton
        }
        if let reason = engine.preflight.blockedReason { warnBox(reason) }
        heroRow(record)
        statsRow(record)
      }
    }
  }

  private func heroRow(_ record: CodingBenchRecord) -> some View {
    HStack(spacing: 10) {
      Text("\(record.passed)/\(record.total)")
        .font(f(size: 40, weight: .bold, design: .monospaced))
        .monospacedDigit()
      Text("tasks passed")
        .font(f(.subheadline))
        .foregroundStyle(.secondary)
      if let prev = engine.history.previous(
        dataset: record.dataset, agent: record.agent, effort: record.recordedEffort,
        before: record)
      {
        let delta = record.passed - prev.passed
        let arrow = delta > 0 ? "▲ +\(delta)" : (delta < 0 ? "▼ \(delta)" : "• 0")
        Text(
          "\(arrow) vs. \(ModelCatalog.displayName(for: prev.model)) (\(prev.passed)/\(prev.total))"
        )
        .font(f(.caption))
        .foregroundStyle(delta > 0 ? Color.green : (delta < 0 ? Color.red : Color.secondary))
        .lineLimit(1)
      }
    }
  }

  private func statsRow(_ record: CodingBenchRecord) -> some View {
    HStack(spacing: 24) {
      stat("Wall clock", duration(record.wallSeconds))
      stat("Median task", duration(record.medianTaskSeconds))
      stat("Tokens in", tokens(record.tokensIn))
      stat("Tokens out", tokens(record.tokensOut))
      stat("Failed", "\(record.failed)")
    }
  }

  private func stat(_ label: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(label)
        .font(f(.caption))
        .foregroundStyle(.tertiary)
        .lineLimit(1)
      Text(value)
        .font(f(size: 13, weight: .semibold, design: .monospaced))
        .monospacedDigit()
        .lineLimit(1)
    }
  }

  private func resultsTableCard(_ record: CodingBenchRecord) -> some View {
    let ordered = orderedTrials(record, first: "failed")
    let visible = Array(ordered.prefix(5))
    let truncated = ordered.count > visible.count
    return card {
      VStack(alignment: .leading, spacing: 8) {
        Text("TASKS")
          .font(f(.caption2, .bold))
          .foregroundStyle(.secondary)
        taskTableHeader(failure: true)
        ForEach(visible) { trial in
          taskRow(trial, failure: true)
        }
        if truncated {
          Text("… \(ordered.count - visible.count) more · \(record.passed) passed")
            .font(f(.caption))
            .foregroundStyle(.tertiary)
          Text(
            "Rows are capped to five (failures first) to keep the results card compact; the Coding tab's height exception is in DESIGN.md § 2.9."
          )
          .font(f(size: 10))
          .foregroundStyle(.tertiary)
          .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
  }

  // MARK: - Saved / discarded

  /// The undo row (mockup State 6): stays until a new run or a new save
  /// supersedes the decision — no timer anywhere.
  private func decisionCard(_ record: CodingBenchRecord, title: String) -> some View {
    card {
      HStack(alignment: .center, spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text("\(title) · \(stamp(record.finishedAt))")
            .font(f(.title3, .semibold))
            .lineLimit(1)
          Text(
            "\(record.passed)/\(record.total) · \(record.dataset) · \(record.agent) · effort \(record.recordedEffort) · "
              + ModelCatalog.displayName(for: record.model)
          )
          .font(f(.caption))
          .foregroundStyle(.secondary)
          .lineLimit(1)
        }
        Spacer(minLength: 12)
        // Mockup State 6: "Change setup" is a bordered secondary button —
        // navigation, visually distinct from the blue Undo link that reverts
        // the decision — and returns to the prefilled RUN SETUP card.
        HStack(spacing: 14) {
          Button("Change setup") {
            selected = nil
            engine.returnToSetup()
          }
          .buttonStyle(.bordered)
          Button("Undo") {
            // Undoing a save removes the record from history; a selection of it
            // would otherwise strand the "Viewing saved run" badge.
            if selected == record { selected = nil }
            engine.undoLastDecision()
          }
          .buttonStyle(.link)
        }
      }
    }
  }
}
