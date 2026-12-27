import AppKit
import SplashControlKit
import SwiftUI

/// Settings, organized across seven compact single-purpose sub-tabs so every
/// tab fits on laptop displays without vertical scrolling:
/// - Memory: RAM and concurrency sizing.
/// - Compute: Precision (NVFP4 on Qwen4), PLE file cache, activations, verification, and Neural Engine split.
/// - Storage: Streaming RAM caches and persistent SSD prefix tier.
/// - Network: HTTP endpoint, port, auth, allowed hosts, body limits, WebUI.
/// - Model: Alias, reasoning effort, strict thinking, image pixel limit, language-only toggle;
///   plus a Looped Qwen4 section (switch, folder, download hint) on Qwen4 targets.
/// - App: Login/launch/quit/sleep lifecycle and menu bar / polling preferences.
/// - CLI: Splash executable override, raw Extra Serve Args, and live command.
///
/// Every row goes through `FormRow` (DESIGN.md § 2.6): a fixed label column,
/// the control leading-aligned beside it, and the explanation caption under it.
struct SettingsView: View {
  @Environment(\.uiScale) private var uiScale
  private var f: ScaledFont { ScaledFont(s: uiScale) }
  @ObservedObject var config: ConfigStore
  @ObservedObject var process: SplashProcess
  @ObservedObject var stats: StatsModel
  var onClose: (() -> Void)? = nil
  /// The MCP switch state while this view renders. Normally mirrors the saved
  /// `config.config.mcpEnabled`; the `mcp-settings` snap builds the card with
  /// this set from a local value, so the render never reads the user's saved
  /// settings and never binds the real listener. A `set` from the picture is
  /// dropped: the override is a fact about the render, not a new setting.
  var mcpOverride: Bool? = nil
  /// Local stand-in for the saved key's Set/None verdict (snap only), so the
  /// picture shows "Set" without reading `config.config.apiKey`.
  var mcpHasAPIKey: Bool? = nil

  enum SettingsSubTab: String, CaseIterable, Identifiable {
    case model = "Model"
    case memory = "Memory"
    case compute = "Compute"
    case storage = "Storage"
    case network = "Network"
    case app = "App"
    case cli = "CLI"

    var id: String { rawValue }
  }

  static let subTabDefaultsKey = "settings_subtab_v2"
  @AppStorage(SettingsView.subTabDefaultsKey) private var subTab: SettingsSubTab = .memory
  @State private var copiedEndpoint = false
  /// True for the moment after the MCP address or key Copy was pressed.
  @State private var copiedMCP: String? = nil
  @State private var extraArgsFocused = false
  @State private var envFocused = false
  @State private var hostsFocused = false
  @State private var modelIdDraft: String = ""
  /// True while the Model row's "Other Hub id…" field is open; the pop-up then
  /// shows the sentinel instead of a model. Hidden after a commit or a listed pick.
  @State private var showOtherHubId = false
  /// True while the Idle Release field is open for a value outside the rows.
  /// Picking "Custom…" must not write a made-up duration, so the reveal lives
  /// here rather than in the config.
  @State private var idleEditingCustom = false
  /// The LoRA caption's "Harness adapters…" link opens the catalog sheet
  /// (docs/mockups/lora-adapters.html state 1).
  @State private var showLoRACatalog = false

  // Effective server defaults, shown in inline placeholders.
  private let defMaxRequestSize = "128M"  // server default

  // Measured sub-tab bar height (DESIGN.md § 2.1): folded into the window
  // report below so the window fits the whole tab body, bar included.
  @State private var subTabBarHeight: CGFloat = 0
  /// The docked RestartBar (0 while hidden) also sits outside the ScrollView.
  @State private var restartBarHeight: CGFloat = 0
  /// The cards' last report. The bars are added in `windowReport`, not here:
  /// on open the cards report before the bars are measured, and a sum taken
  /// then stayed too short.
  @State private var cardsReport: ContentReport? = nil

  private var windowReport: ContentReport {
    guard let cardsReport else { return ContentReport(height: 0, source: "") }
    return ContentReport(
      height: cardsReport.height + subTabBarHeight + restartBarHeight,
      source: String(cardsReport.source.dropLast("-cards".count)))
  }

  var body: some View {
    // The bar reads the comparison computed here, not its own copy.
    let changes = pendingChanges
    VStack(spacing: 0) {
      // Nested Sub-Navigation (DESIGN.md § 2.1): 8 pt above and below as
      // seen on screen — the space above comes from the toolbar's own 8 pt,
      // so the bar sets only the bottom and the stack adds no top padding.
      FixedSegmented(
        width: 580, titles: SettingsSubTab.allCases.map(\.rawValue),
        values: SettingsSubTab.allCases, selection: $subTab,
        // Derived from the same array as the titles, so the two can never
        // drift out of index alignment.
        identifiers: SettingsSubTab.allCases.map { "settings.tab.\($0.rawValue.lowercased())" }
      )
      .fixedSize()
      .padding(.bottom, 8)
      .onGeometryChange(for: CGFloat.self) {
        $0.size.height
      } action: { h in
        subTabBarHeight = h
      }

      ScrollView {
        VStack(spacing: 12) {
          switch subTab {
          case .memory:
            MemoryBudgetBar(config: config, stats: stats, process: process) { s in
              // Hairline after the hub's summary block (§2.6 shapes 8/10).
              Divider().opacity(0.4)
              contextRow(s)
              lanesRow(s)
              kvFormatRow(s)
            }
            memoryCard
          case .compute:
            computeCard
          case .storage:
            ssdCacheCard
          case .network:
            networkCard
          case .model:
            ModelPresetsCard(config: config, stats: stats, process: process)
            modelCard
            streamingCard
            if SplashConfig.isQwen4Family(config.config.model) {
              loopCard
            }
          case .app:
            lifecycleCard
            mcpCard
          case .cli:
            cliCard
          }

          // No row at all without a button: an empty one left 16 pt below the cards.
          if let onClose {
            HStack {
              Spacer()
              Button("Close") { onClose() }
                .keyboardShortcut(.defaultAction)
                .controlSize(.small)
            }
            .padding(.top, 4)
          }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        // The cards' contribution to the window report: re-published outside
        // with the sub-tab bar's measured height added (see below). A
        // distinct source tag keeps the republished copy from colliding.
        .reportContentHeight("settings-\(subTab.rawValue)-cards")
      }
      .frame(minWidth: 760)
      .scrollIndicators(.automatic)
      .defaultScrollAnchor(.top)
      // Shape 11 (§2.6): sticky restart bar above the cards on every sub-tab;
      // renders nothing while no saved flag differs, and owns its own spacing
      // (RestartBar), so a hidden bar reserves no space.
      .safeAreaBar(edge: .top, spacing: 0) {
        RestartBar(config: config, stats: stats, process: process, changes: changes)
          .onGeometryChange(for: CGFloat.self) {
            $0.size.height
          } action: {
            restartBarHeight = $0
          }
      }
    }
    .frame(minWidth: 760)
    // The window report must cover the whole tab body — sub-tab bar and the
    // docked restart bar included: cards + both measured bar heights. The ScrollView reports only the cards, so
    // without this the window opens the bar too short and the last row of the
    // content stays hidden. Source tag stays "settings-<tab>" so
    // DashboardView's owner check keeps matching this tab.
    .onPreferenceChange(ContentHeightKey.self) { report in
      guard let report, report.source == "settings-\(subTab.rawValue)-cards" else { return }
      cardsReport = report
    }
    .background(
      ContentHeightPublisher(report: windowReport)
    )
    .onAppear {
      PowerMode.invalidate()
      clearFieldFocus()
    }
    .onChange(of: subTab) { _, _ in clearFieldFocus() }
    // Caption markdown links (FormRow) open here: splash://memory jumps to the
    // Memory sub-tab, splash://lora-catalog opens the LoRA catalog sheet;
    // everything else goes to the system.
    .environment(
      \.openURL,
      OpenURLAction { url in
        guard url.scheme == "splash" else { return .systemAction }
        switch url.host {
        case "memory":
          subTab = .memory
          return .handled
        case "lora-catalog":
          showLoRACatalog = true
          return .handled
        default:
          return .systemAction
        }
      }
    )
    .sheet(isPresented: $showLoRACatalog) {
      LoRACatalogSheet(modelId: config.config.model) { showLoRACatalog = false }
    }
  }

  /// SwiftUI makes the first text field of a window its first responder, so a
  /// stray keystroke lands in Model ID or the cache folder. Focus is only wanted
  /// when the user clicks a field.
  private func clearFieldFocus() {
    DispatchQueue.main.async { NSApp.keyWindow?.makeFirstResponder(nil) }
  }

  private func cardChrome<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      content()
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(12)
    .background(.surfaceCard, in: RoundedRectangle(cornerRadius: 12))
    .overlay(
      RoundedRectangle(cornerRadius: 12)
        .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
    )
  }

  private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content)
    -> some View
  {
    cardChrome {
      Text(title.uppercased())
        .font(f(.caption2, .bold))
        .foregroundStyle(.secondary)
      content()
    }
    .onGeometryChange(for: CGRect.self) {
      $0.frame(in: .global)
    } action: {
      CardFrames.record(CardFrames.slug(title), $0)
    }
  }

  // MARK: - Form Row Helpers

  /// Saved-vs-running differences, only while the server runs and its argv is
  /// known (restart bar, docs/mockups/restart-bar.html). Empty otherwise.
  private var pendingChanges: [PendingRestart.Change] {
    guard process.state == .running, let running = process.launchedArgs ?? process.adoptedArgs
    else { return [] }
    return PendingRestart.changes(saved: process.launchArgs, running: running)
  }

  private func formRow<Control: View>(
    _ title: String,
    _ subtitle: String,
    flags: [String] = [],
    status: String? = nil,
    warning: String? = nil,
    error: String? = nil,
    help: String? = nil,
    disabled: Bool = false,
    @ViewBuilder control: @escaping () -> Control
  ) -> some View {
    FormRow(
      title: title, subtitle: subtitle, status: rowStatus(flags, status: status),
      warning: warning, error: error,
      changed: flags.contains(where: isChanged)
    ) {
      control()
    }
    .disabled(disabled)
    .modifier(OptionalHelp(text: help))
  }

  /// Whether a pending change owns `flag` (shape 11: rows match changes by
  /// flag, never by row title).
  private func isChanged(_ flag: String) -> Bool {
    pendingChanges.contains { $0.flag == flag }
  }

  /// The changed dot for a hand-rolled row that cannot use `formRow` (the
  /// Allowed Hosts row, shape 5 with a top-aligned label).
  @ViewBuilder
  private func changedDot(flags: [String]) -> some View {
    if flags.contains(where: isChanged) { ChangedDot() }
  }

  /// A changed row's status leads with what the server is running (§2.6
  /// status-first); the API key's value is never shown, only set/none.
  private func rowStatus(_ flags: [String], status: String?) -> String? {
    guard let change = pendingChanges.first(where: { flags.contains($0.flag) }) else {
      return status
    }
    let prefix: String
    if change.flag == "--api-key" {
      prefix = "Running: \(change.running == nil ? "none" : "set")"
    } else if change.flag == "--model" {
      // A hub id is unreadable in a caption; the row names the model the way
      // every other model label in the app does.
      prefix = "Running: \(change.running.map(ModelCatalog.displayName(for:)) ?? "none")"
    } else {
      prefix = "Running: \(change.running ?? "none")"
    }
    guard let status, !status.isEmpty else { return prefix }
    return prefix + " · " + status
  }

  private func toggleRow(
    _ title: String,
    _ subtitle: String,
    flags: [String] = [],
    warning: String? = nil,
    isOn: Binding<Bool>,
    disabled: Bool = false,
    help: String? = nil
  ) -> some View {
    formRow(title, subtitle, flags: flags, warning: warning, help: help, disabled: disabled) {
      // Vector switch (ZoomSwitch), not `.toggleStyle(.switch)`: the AppKit
      // cell draws one of three fixed sizes and would sit stubby next to
      // step-scaled labels.
      ZoomSwitch(isOn: isOn)
    }
  }

  private func optionalTextRow(
    _ title: String,
    _ subtitle: String,
    flags: [String] = [],
    placeholder: String,
    field: Binding<String?>,
    width: ControlWidth = .xl,
    warning: String? = nil,
    help: String? = nil
  ) -> some View {
    formRow(title, subtitle, flags: flags, warning: warning, help: help) {
      TextField(
        placeholder,
        text: Binding(
          get: { field.wrappedValue ?? "" },
          set: { val in
            let trimmed = val.trimmingCharacters(in: .whitespaces)
            field.wrappedValue = trimmed.isEmpty ? nil : trimmed
          }
        )
      )
      .zoomField()
      .controlWidth(width, scale: uiScale)
    }
  }

  private func literalEditorBox(
    _ field: Binding<String?>, placeholder: String? = nil, focused: Binding<Bool>? = nil,
    minHeight: CGFloat = 56, maxHeight: CGFloat = 84
  ) -> some View {
    LiteralTextEditor(
      text: Binding(
        get: { field.wrappedValue ?? "" },
        set: { val in
          // Kept verbatim: trimming per keystroke deletes the space the
          // user just typed, so a second token can never be entered. The
          // launcher splits on whitespace, so stray edges are harmless.
          field.wrappedValue = val.isEmpty ? nil : val
        }
      ),
      focused: focused
    )
    .frame(minHeight: minHeight, maxHeight: maxHeight)
    .padding(4)
    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
    .overlay(alignment: .topLeading) {
      if let placeholder, (field.wrappedValue ?? "").isEmpty {
        Text(placeholder)
          .font(f(.body, nil, design: .monospaced))
          .foregroundStyle(.tertiary)
          .padding(.top, 2)
          .padding(.leading, 4)
          .allowsHitTesting(false)
      }
    }
    .modifier(EditorChrome(isFocused: focused?.wrappedValue == true))
  }

  private func applyComputeMode(_ mode: String) {
    config.config.computeMode = mode
    switch mode {
    case "deterministic":
      config.config.activations = "bf16"
      config.config.verifyRows = "all"
      config.config.cachedStates = "exact"
    case "balanced":
      config.config.activations = nil
      config.config.verifyRows = nil
      config.config.cachedStates = nil
    default:
      break
    }
  }

  /// Re-derives the Compute Mode label from the three fields after a manual
  /// edit, so the picker never claims a mode the fields contradict.
  private func syncComputeMode() {
    let a = config.config.activations
    let v = config.config.verifyRows
    let c = config.config.cachedStates
    if a == "bf16", v == "all", c == "exact" {
      config.config.computeMode = "deterministic"
    } else if a == nil, v == nil, c == nil {
      config.config.computeMode = "balanced"
    } else {
      config.config.computeMode = "custom"
    }
  }

  private func setKVFormat(_ value: String?) {
    config.config.kvFormat = value
    config.config.profilesByModel[config.config.model]?.kvFormat = value
  }

  private func setLoopAdapter(_ path: String?) {
    config.config.loopAdapter = path
    // Auto-detected from the path: a folder whose manifest validates is the
    // loop being on, and clearing the folder turns it off. A manual
    // toggle-off keeps the folder so the loop returns without retyping.
    let enabled = LaunchArguments.sanitizedLoopAdapter(path) != nil
    config.config.loopAdapterEnabled = enabled
    config.config.profilesByModel[config.config.model]?.loopAdapter = path
    config.config.profilesByModel[config.config.model]?.loopAdapterEnabled = enabled
  }

  private func setLoRAAdapter(_ path: String?) {
    config.config.loraAdapter = path
    config.config.profilesByModel[config.config.model]?.loraAdapter = path
  }

  private func chooseLoopAdapter() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.message = "Choose a Looped Qwen4 adapter folder"
    panel.prompt = "Choose"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    setLoopAdapter(url.path)
  }

  private func chooseLoRAAdapter() {
    guard let path = LoRAAdapters.chooseAdapterFolder() else { return }
    setLoRAAdapter(path)
  }

  private func chooseCacheDir() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.allowsMultipleSelection = false
    panel.message = "Choose a folder for the persistent prefix cache"
    panel.prompt = "Choose"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    config.config.cacheDir = url.path
  }

  private var loopAdapterWarning: String? {
    guard config.config.loopAdapterEnabled else { return nil }
    guard let raw = config.config.loopAdapter, !raw.isEmpty else {
      return "Loop is on but no folder is set"
    }
    if LaunchArguments.sanitizedLoopAdapter(raw) == nil {
      return "Folder must contain loop_adapter_mlx.json"
    }
    if !process.launchArgs.contains("--loop-adapter") {
      return "Passed only on splash 1.7.7+"
    }
    return nil
  }

  private var loraAdapterWarning: String? {
    guard let raw = config.config.loraAdapter, !raw.isEmpty else { return nil }
    // A missing folder is the caption's error line (LoRAAdapters.Status.missing);
    // this only carries the flags that survive a valid folder.
    if !process.launchArgs.contains("--lora") { return "Passed only on splash 1.8.1+" }
    // argparse takes the last value, so the extraArgs copy silently wins over Settings.
    let extra = (config.config.extraArgs ?? "").split(whereSeparator: \.isWhitespace)
    if extra.contains(where: { $0 == "--lora" || $0.hasPrefix("--lora=") }) {
      return "Also set in Extra Serve Args — that path wins; remove it there"
    }
    return nil
  }

  /// The pop-up plus the folder button beside it (docs/mockups/lora-adapters.html).
  private var loraAdapterControl: some View {
    HStack(spacing: 8) {
      SelectField(
        selection: Binding(
          get: { (config.config.loraAdapter ?? "").trimmingCharacters(in: .whitespaces) },
          set: { value in
            // The sentinel only opens the panel; the selection stays where it was.
            if value == LoRAAdapters.chooseSentinel {
              chooseLoRAAdapter()
            } else {
              setLoRAAdapter(value.isEmpty ? nil : value)
            }
          }
        ),
        options: LoRAAdapters.menuOptions(
          stored: config.config.loraAdapter, modelId: config.config.model, markMissing: true),
        width: .l
      )
      Button {
        chooseLoRAAdapter()
      } label: {
        Image(systemName: "folder")
          .foregroundStyle(.secondary)
          .frame(width: 18 * uiScale, height: 18 * uiScale)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Choose a LoRA adapter folder")
    }
  }

  /// The LoRA row. `LoRAAdapters.status` reads adapter_config.json from disk,
  /// so compute it once per render and feed the three helpers from that one
  /// value instead of letting each helper re-read it.
  private var loraRow: some View {
    let status = LoRAAdapters.status(
      adapterDir: config.config.loraAdapter, modelId: config.config.model)
    return formRow(
      "LoRA Adapter",
      loraCaption(status),
      flags: ["--lora"],
      warning: loraWarnings(status),
      error: loraError(status),
      help:
        "A local PEFT LoRA adapter folder, passed as --lora (splash 1.8.1+): applied at runtime without changing the model's weights. Stored per model, so switching models never passes an adapter to a target it was not trained on. Takes effect after Restart Server (⌘R). Remove any --lora from Extra Serve Args to avoid a second path."
    ) {
      loraAdapterControl
    }
  }

  /// The caption under the row: what splash does with the saved folder, and
  /// the catalog link wherever this model's family has published adapters.
  /// A saved-vs-running mismatch is the restart bar's job now (shape 11).
  private func loraCaption(_ status: LoRAAdapters.Status) -> String {
    let catalog = "[Harness adapters…](splash://lora-catalog)"
    switch status {
    case .none:
      return LoRAAdapters.catalogFamily(forModel: config.config.model) != nil
        ? "Run with the model's own weights · " + catalog
        : "Run with the model's own weights · no published harness adapters for this family"
    case .matches(let base):
      return "Matches \(base) · applied after Restart Server (⌘R) · " + catalog
    case .fineTune(let base):
      return "Trained on \(base) · applied after Restart Server (⌘R) · " + catalog
    case .mismatch(let base):
      return "Trained on \(base) · " + catalog
    case .missing:
      let path = config.config.loraAdapter ?? ""
      return "Saved: \((path as NSString).abbreviatingWithTildeInPath) · " + catalog
    case .unknown:
      return "PEFT adapter folder passed to --lora · applied after Restart Server (⌘R)"
    }
  }

  private func loraError(_ status: LoRAAdapters.Status) -> String? {
    switch status {
    case .mismatch(let base):
      return
        "Adapter base \(base) does not match this model — splash refuses to start (adapter shape check)"
    case .missing:
      return "Folder does not exist — not passed to the server"
    default:
      return nil
    }
  }

  private func loraFineTuneWarning(_ status: LoRAAdapters.Status) -> String? {
    if case .fineTune = status {
      return "Adapters were trained on the base model; on a fine-tune results may differ"
    }
    return nil
  }

  /// The row's warning line: the flag warnings, then the fine-tune notice.
  private func loraWarnings(_ status: LoRAAdapters.Status) -> String? {
    let lines = [loraAdapterWarning, loraFineTuneWarning(status)].compactMap { $0 }
    return lines.isEmpty ? nil : lines.joined(separator: " · ")
  }

  private var hasAPIKey: Bool {
    !(config.config.apiKey ?? "").trimmingCharacters(in: .whitespaces).isEmpty
  }

  private var exposeWarning: String? {
    guard config.config.bindScope != "loopback" else { return nil }
    if config.config.bindScope == "lan", SplashProcess.lanIPv4Address() == nil {
      return "No LAN IPv4 address right now — the server stays on 127.0.0.1"
    }
    if config.config.bindScope == "custom",
      (config.config.bindHost ?? "").trimmingCharacters(in: .whitespaces).isEmpty
    {
      return "No custom address set — the server stays on 127.0.0.1"
    }
    if process.state == .running, !process.launchArgs.contains("--host") {
      return "Not passed — the resolved splash does not advertise --host"
    }
    // Warning only: exposure is the user's call, but an unprotected server on
    // the LAN answers every device with no way to tell callers apart.
    return hasAPIKey ? nil : "No API key — every device on the LAN can call this server"
  }

  // The looped variant only exists over a Qwen4-35B-A3B target, so the row
  // appears only when the served model is that family.
  /// The looped variant over a Qwen4-35B-A3B target: switch, folder and the
  /// download hint. Shown only when the served model is that family.
  private var loopCard: some View {
    card("Looped Qwen4 (Qwen4-35B-A3B target)") {
      VStack(alignment: .leading, spacing: 10) {
        toggleRow(
          "Enable Loop Adapter",
          config.config.loopAdapterEnabled
            ? "Middle layers loop over the target · --loop-adapter"
            : "Off · the folder is kept for later",
          flags: ["--loop-adapter"],
          warning: loopAdapterWarning,
          isOn: Binding(
            get: { config.config.loopAdapterEnabled },
            set: {
              config.config.loopAdapterEnabled = $0
              config.config.profilesByModel[config.config.model]?.loopAdapterEnabled = $0
            }
          ),
          help:
            "The switch, not the folder, decides whether --loop-adapter reaches the server. Turning it off keeps the folder so the loop returns without retyping the path."
        )
        formRow(
          "Adapter folder",
          "Looped-Qwen4-35B-A3B bundle · validated for loop_adapter_mlx.json",
          flags: ["--loop-adapter"],
          help:
            "Passed as --loop-adapter (splash 1.7.7+). The folder holds loop_adapter_mlx.json and its .safetensors, as Looped-Qwen4-35B-A3B ships them; upstream runs the loop's middle layers two or three times per token over the Qwen4-35B-A3B target, with the KV and state of each pass. The T=2 bundle (mlx/default_t2) trades a little quality for fewer passes. Stored per model, so switching models never passes a Qwen4-only adapter to another target. Takes effect after Restart Server (⌘R). Remove any --loop-adapter from Extra Serve Args to avoid a second path."
        ) {
          IconField(
            placeholder: "Adapter folder",
            text: Binding(
              get: { config.config.loopAdapter ?? "" },
              set: { value in
                let trimmed = value.trimmingCharacters(in: .whitespaces)
                setLoopAdapter(trimmed.isEmpty ? nil : trimmed)
              }
            ),
            icon: "folder", iconLabel: "Choose an adapter folder", width: .xl, scale: uiScale
          ) {
            chooseLoopAdapter()
          }
        }

        // The bundle is two files the HF web UI only downloads one at a time,
        // so the terminal command is the practical path and the chip spares
        // transcription errors. No download happens in the app: its only peer
        // is the local splash server.
        VStack(alignment: .leading, spacing: 4) {
          HStack {
            Text("DOWNLOAD INSTRUCTIONS")
              .font(f(.caption2, .bold))
              .foregroundStyle(.secondary)
            Spacer()
            Button {
              NSPasteboard.general.clearContents()
              NSPasteboard.general.setString(Self.loopAdapterCommand, forType: .string)
            } label: {
              HStack(spacing: 3) {
                Image(systemName: "doc.on.doc")
                Text("Copy")
              }
              .font(f(.caption2, .medium))
              .padding(.horizontal, 6)
              .padding(.vertical, 2)
              .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
          }
          Text(Self.loopAdapterCommand)
            .font(f(.caption, nil, design: .monospaced))
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
          // hf download keeps repo paths, so the manifest lands one level
          // down and that subfolder — not the --local-dir — is the pick.
          Text("Lands in mlx/default_t3/ inside it — pick that subfolder above")
            .font(f(.caption2))
            .foregroundStyle(.tertiary)
        }
      }
    }
  }

  /// The Looped-Qwen4 bundle splash's MLX engine loads, exactly as the
  /// adapter repo ships it. `\\` keeps the shell line continuations.
  static let loopAdapterCommand = """
    hf download sliderforthewin/Looped-Qwen4-35B-A3B \\
      --include "mlx/default_t3/*" \\
      --local-dir "$HOME/Library/Application Support/SplashControl/loop-adapters/qwen4-t3"
    """

  // MARK: - Sub-Tab 1: Memory & Concurrency

  /// The sizing rows that live inside the budget card, above its verdict. Each
  /// control carries the hub's own verdict line, from the same numbers as the bar.
  private func contextRow(_ s: HubSummary) -> some View {
    let ctxVerdict = SettingsValidator.context(config.config.maxContext)
    let ctxWarning = ctxVerdict?.ok == false ? ctxVerdict?.text : nil
    let hostWarning = SplashConfig.contextHostWarning(
      config.config.maxContext, physicalGiB: HostMemory.physicalGiB)
    let ctxSubtitle =
      ctxWarning == nil
      ? (ctxVerdict?.text ?? "Maximum token limit per request · Auto = engine decides")
      : ""
    return formRow(
      "Context Window", ctxSubtitle, flags: ["--max-context"], status: contextVerdict(s),
      warning: ctxWarning ?? hostWarning,
      help:
        "The enforced context window. Keep it equal to what your client caps at, or a request is rejected before it reaches the engine. Auto lets the engine decide; 256K is the model's native window, and the rows above it (512K, 1M) stretch it with YaRN, which changes output at every length. On Macs under 64 GiB, sizes above 128K show a warning: they may spill to SSD or fail to load."
    ) {
      SelectField(
        selection: Binding(
          get: { config.config.maxContext ?? "" },
          set: { config.config.maxContext = $0.isEmpty ? nil : $0 }
        ),
        options: [("Auto", "")] + contextWindowRows.map { row in (row, row) }
      )
    }
  }

  /// Nil when the KV page size is unknown (before the first model load).
  private func contextVerdict(_ s: HubSummary) -> String? {
    switch s.verdict {
    case .spills(let gig):
      return "may spill \(HubSummary.gib(gig)) GiB with \(s.lanes) full lanes"
    case .exceedsSSD(let over):
      return "\(HubSummary.gib(over)) GiB past the SSD cache"
    case .fitsInRAM:
      return "fits in RAM"
    case .unknown:
      return nil
    }
  }

  private func lanesRow(_ s: HubSummary) -> some View {
    // Concurrent Requests (splash 1.7.1+)
    return formRow(
      "Concurrent Requests",
      "Parallel engine lanes (--max-concurrent-requests) · default 4",
      flags: ["--max-concurrent-requests"],
      status: s.demandGiB.map {
        "up to \(HubSummary.gib($0)) GiB if \(s.lanes) × \(s.contextLabel) run at once"
      },
      help:
        "Maximum requests the engine runs at once (--max-concurrent-requests, 1 to 8). More lanes serve more clients together at slightly higher per-lane state memory. splash 1.7.1+."
    ) {
      SelectField(
        selection: Binding(
          get: { config.config.maxConcurrentRequests ?? 0 },
          set: { config.config.maxConcurrentRequests = $0 == 0 ? nil : $0 }
        ),
        options: [("Default (4)", 0)]
          + SplashConfig.maxConcurrentRequestsRange.map { n in
            let label = "\(n) \(n == 1 ? "lane" : "lanes")"
            return (label, n)
          }
      )
    }
  }

  private var memoryCard: some View {
    card("Memory options") {
      VStack(alignment: .leading, spacing: 10) {
        stateFormatRow

        // Idle Release
        let (idleSub, idleWarn) = idleReleaseSubtitle()
        // The four intervals worth offering, plus the field: a synced or
        // hand-set duration (90s, 2h) stays visible and editable instead of
        // being forced onto one of the rows.
        let idleChoices = ["", "off", "15m", "30m", "1h"]
        let currentIdle = (config.config.idleRelease ?? "").trimmingCharacters(in: .whitespaces)
        let idleIsCustom = !currentIdle.isEmpty && !idleChoices.contains(currentIdle)
        formRow(
          "Idle Release", idleSub, flags: ["--idle-release"], warning: idleWarn,
          help:
            "How long the engine keeps weights in memory without a request. A longer interval keeps the model ready and the memory figure honest; off keeps weights allocated between requests."
        ) {
          HStack(spacing: 6) {
            SelectField(
              selection: Binding(
                get: { (idleEditingCustom || idleIsCustom) ? "custom" : currentIdle },
                set: {
                  if $0 == "custom" {
                    idleEditingCustom = true
                  } else {
                    idleEditingCustom = false
                    config.config.idleRelease = $0.isEmpty ? nil : $0
                  }
                }
              ),
              options: [
                ("10m (Default)", ""), ("Off", "off"), ("15m", "15m"), ("30m", "30m"),
                ("1h", "1h"), ("Custom…", "custom"),
              ],
              width: .l
            )
            // The field is for a duration outside the rows: opened by picking
            // "Custom…", or already open for a synced value like `15`.
            if idleEditingCustom || idleIsCustom {
              TextField(
                "10m (Default)",
                text: Binding(
                  get: { config.config.idleRelease ?? "" },
                  set: { val in
                    let trimmed = val.trimmingCharacters(in: .whitespaces)
                    config.config.idleRelease = trimmed.isEmpty ? nil : trimmed
                  }
                )
              )
              .zoomField()
              .controlWidth(.s, scale: uiScale)
            }
          }
        }

        toggleRow(
          "Free Memory Under Pressure",
          "Unloads weights on critical memory pressure while idle · next request reloads",
          isOn: $config.config.autoPurgeOnPressure,
          help:
            "Off by default. Uses the same release as the tray's Free Model Memory. Idle Release still frees memory after the idle time."
        )
      }
    }
  }

  // MARK: - Sub-Tab 2: Compute & Precision

  private var computeCard: some View {
    card("Precision & compute") {
      VStack(alignment: .leading, spacing: 10) {
        formRow(
          "Compute Mode",
          "Balanced · auto activations and verification, compact cache",
          flags: ["--activations", "--verify-rows", "--cached-states"],
          help:
            "A quality/parity choice, not a hardware tier. Balanced uses server defaults, so activations and verification stay auto and cached states stay compact. Deterministic sets bf16 activations, verifies all draft rows and keeps exact cached states — reproducible output, but pair it with a fresh cache directory."
        ) {
          SelectField(
            selection: Binding(
              get: { config.config.computeMode },
              set: { applyComputeMode($0) }
            ),
            options: [
              ("Balanced", "balanced"),
              ("Deterministic", "deterministic"),
              ("Custom", "custom"),
            ]
          )
        }

        // Activations (splash 1.6.1+; model-dependent default in 1.7.4+)
        formRow(
          "Activations", "GPU activation precision · Server default chooses per model",
          flags: ["--activations"],
          help:
            "Passed as --activations. Server default chooses BF16 for Inkling-2 and auto (INT8 on M5+ where faster) for other models; choose bf16 for parity runs. splash 1.6.1+."
        ) {
          SelectField(
            selection: Binding(
              get: { config.config.activations ?? "" },
              set: {
                config.config.activations = $0.isEmpty ? nil : $0
                syncComputeMode()
              }
            ),
            options: [
              ("Default (Server)", ""),
              ("Auto (Prefer INT8)", "auto"),
              ("bf16 (Parity)", "bf16"),
            ]
          )
        }

        // Draft Verification
        formRow(
          "Draft Verification",
          config.config.verifyRows == "all"
            ? "All rows — reproducible output"
            : "Auto — a learned budget, faster",
          flags: ["--verify-rows"],
          help:
            "Rows of each draft block the engine decodes verifies (--verify-rows). auto is faster but greedy output then differs run to run; all repeats. splash 1.4.0+; from 1.7.0 it applies to every model, not only ones whose experts stream."
        ) {
          SelectField(
            selection: Binding(
              get: { config.config.verifyRows ?? "auto" },
              set: {
                config.config.verifyRows = $0 == "auto" ? nil : $0
                syncComputeMode()
              }
            ),
            options: [
              ("Auto (Default)", "auto"),
              ("All (Reproducible)", "all"),
            ]
          )
        }

        Divider().opacity(0.4)

        formRow(
          "GPU Share",
          "100 % · no pacing — the engine may use the whole GPU",
          flags: ["--gpu-share"],
          warning: config.config.gpuShare < 100
            ? "\(config.config.gpuShare) % · answers proportionally slower, fans quieter — --gpu-share \(config.config.gpuShare) (splash 1.8.1+)"
            : nil,
          help:
            "Caps how much of the GPU the engine may hold (--gpu-share, splash 1.8.1+). Lower values cut fan noise and slow generation roughly in proportion. 100 % is the server default and passes no flag. Stored server-wide, applied on the next server start."
        ) {
          SelectField(
            selection: Binding(
              get: { String(config.config.gpuShare) },
              set: { config.config.gpuShare = SplashConfig.clampedGpuShare(Int($0) ?? 100) }
            ),
            options: [("100 % (No Pacing)", "100")]
              + stride(from: 50, through: 95, by: 5).reversed().map { ("\($0) %", "\($0)") }
          )
        }

        toggleRow(
          "Disable Neural Engine", "GPU-only prefill FFN (--disable-ane)",
          flags: ["--disable-ane"],
          warning: config.config.disableAne && !process.launchArgs.contains("--disable-ane")
            ? "On but not passed — the resolved splash binary predates 1.3.0" : nil,
          isOn: $config.config.disableAne,
          help: "1.3.0 enables the ANE split by default; this keeps the FFN on the GPU.")
      }
    }
  }

  private var weightsFormatRow: some View {
    // Weights Format (splash 1.7.4+)
    formRow(
      "Weights Format",
      "Original preserves checkpoint precision · Auto quantizes BF16/F16 to Q8_0",
      flags: ["--weights"],
      help:
        "How a model's weights load (--weights). original keeps tensors as stored; auto loads BF16 and F16 projections, experts and output head in Q8_0 at roughly half memory. splash 1.7.4+."
    ) {
      SelectField(
        selection: Binding(
          get: { config.config.weights ?? "original" },
          set: { config.config.weights = $0 == "original" ? nil : $0 }
        ),
        options: [
          ("Original (Default)", "original"),
          ("Auto (Q8_0 on BF16/F16)", "auto"),
        ]
      )
    }
  }
  private func kvFormatRow(_ s: HubSummary) -> some View {
    // KV Cache Precision. The 4-bit values are target- and binary-gated:
    // nvfp4 is Qwen4-only (1.8.0+), q4_gs32_zpf16 is Muse Glimmer-only
    // (1.9.1+); each is offered only when both hold, and stored per model.
    formRow(
      "KV Cache Precision",
      "INT8 halves RAM usage · BF16 keeps full precision · 4-bit on some models",
      flags: ["--kv-format"],
      status: s.kvBytesPerToken.map { String(format: "%.1f KB/token", $0 / 1000) },
      help:
        "int8 halves the KV cache footprint. bf16 keeps full precision at roughly twice the cache cost. nvfp4 stores the 4-bit KV Qwen4-35B-A3B was trained with in about 0.58 times int8's memory, and is offered only on that target with splash 1.8.0+. q4_gs32_zpf16 is Muse Glimmer's 4-bit KV: 39% less memory per token in its full-attention layers, but short chats can use more; splash 1.9.1+. Stored per model."
    ) {
      SelectField(
        selection: Binding(
          get: {
            SplashConfig.displayedKVFormat(
              config.config.kvFormat, model: config.config.model,
              supportsNVFP4: process.supportsNVFP4, supportsQ4KV: process.supportsQ4KV)
          },
          set: { setKVFormat($0 == "int8" ? nil : $0) }
        ),
        options: [
          ("INT8 (Compact, Default)", "int8"),
          ("BF16 (Full Precision)", "bf16"),
        ]
          + (SplashConfig.isQwen4Family(config.config.model) && process.supportsNVFP4
            ? [("NVFP4 (4-bit, Qwen4)", "nvfp4")] : [])
          + (SplashConfig.isMuseGlimmer(config.config.model) && process.supportsQ4KV
            ? [("Q4 (4-bit, Muse Glimmer)", "q4_gs32_zpf16")] : [])
      )
    }
  }
  private var stateFormatRow: some View {
    // Recurrent State Format (splash 1.3.2+)
    formRow(
      "Recurrent State Format",
      "FP32 default · BF16 halves running-request state RAM",
      flags: ["--state-format"],
      help:
        "Format for running requests' recurrent state (--state-format). bf16 halves each state's size, doubling how many fit in RAM."
    ) {
      SelectField(
        selection: Binding(
          get: { config.config.stateFormat ?? "fp32" },
          set: { config.config.stateFormat = $0 == "fp32" ? nil : $0 }
        ),
        options: [
          ("FP32 (Default)", "fp32"),
          ("BF16 (Half Size)", "bf16"),
        ]
      )
    }
  }
  private var pleFileCacheRow: some View {
    toggleRow(
      "PLE File Cache",
      config.config.pleFileCache
        ? "On · --ple-file-cache on (splash 1.8.0+)"
        : "Off · streamed PLE rows read uncached",
      flags: ["--ple-file-cache"],
      isOn: $config.config.pleFileCache,
      help:
        "Reads an MLX checkpoint's streamed PLE scales and biases through the macOS file cache when memory permits, turning a three-read row into one. Outside --max-memory; dropped under pressure. GGUF rows are uncached either way. Requires splash 1.8.0+."
    )
  }
  private var expertFileCacheRow: some View {
    toggleRow(
      "Expert File Cache",
      config.config.expertFileCache
        ? "On · --expert-file-cache on (splash 1.9.1+)"
        : "Off · streamed experts read uncached",
      flags: ["--expert-file-cache"],
      isOn: $config.config.expertFileCache,
      help:
        "Reads a model's streamed experts through the macOS file cache during decode (--expert-file-cache). Repeated reads can be faster, a cache miss can take longer. Only for models too large for memory. Uses reclaimable memory outside --max-memory. Requires splash 1.9.1+."
    )
  }
  private var cachedStatesRow: some View {
    // Cached States (splash 1.7.0+)
    formRow(
      "Cached States",
      "INT8 default · Exact preserves full recurrent state on reuse",
      flags: ["--cached-states"],
      help:
        "Storage format for cached recurrent states (--cached-states). int8 keeps compact INT8 codes; exact retains --state-format precision for exact restores. splash 1.7.0+."
    ) {
      SelectField(
        selection: Binding(
          get: { config.config.cachedStates ?? "int8" },
          set: {
            config.config.cachedStates = $0 == "int8" ? nil : $0
            syncComputeMode()
          }
        ),
        options: [
          ("INT8 (Compact, Default)", "int8"),
          ("Exact (Full Precision)", "exact"),
        ]
      )
    }
  }

  // MARK: - Sub-Tab 3: Storage (Streaming Stores + SSD Prefix Cache)

  // Streaming stores (splash 1.4.0+). The engine splits one memory budget
  // between weights, context and these caches; a store smaller than what fits
  // is read from the SSD tier instead of failing.

  private var streamingCard: some View {
    card("Model memory (weights & streaming)") {
      weightsFormatRow
      storeRow(
        "Expert RAM", $config.config.expertMemory, placeholder: "Auto", allowOff: true,
        flags: ["--expert-memory"],
        live: SettingsValidator.expertAuto(
          config.config.expertMemory, store: stats.latest?.streamedExperts),
        help:
          "RAM slots for the routed experts of a MoE model (--expert-memory). Auto loads every expert where memory holds them, otherwise what the context leaves; off loads them all. splash 1.4.0+ · e.g. 16G."
      )
      expertFileCacheRow
      storeRow(
        "PLE RAM", $config.config.pleMemory, placeholder: "Auto", allowOff: true,
        flags: ["--ple-memory"],
        help:
          "RAM row cache of a Qwen3.8-Flash-Next PLE n-gram table (--ple-memory); the rest streams from the SSD. off loads the whole table, tens of GiB. splash 1.4.0+ · e.g. 2G."
      )
      storeRow(
        "Sparse KV RAM", $config.config.sparseKvMemory, placeholder: "Auto", allowOff: false,
        flags: ["--sparse-kv-memory"],
        help:
          "RAM cache of the KV blocks a block-sparse model reads back from the SSD cache (--sparse-kv-memory). splash 1.4.0+ · e.g. 1200M."
      )
    }
  }

  /// Mockup § 12: does this SSD cache hold the worst-case KV spill? Same
  /// calculator as the hub. §2.6 folds the old standalone line into the Disk
  /// Cache Tier caption: the verdict is the row's status, with a markdown link
  /// to the Memory sub-tab (opened via the ambient openURL action).
  private var diskSpillStatus: String? {
    let v = MemoryBudgetBar<EmptyView>.hubVerdict(config: config, stats: stats, process: process)
    guard v.verdict != .unknown else { return nil }
    let cache = HubSummary.gib(v.ssdCacheGiB)
    let at = "\(v.lanes) × \(v.contextLabel)"
    let text: String =
      switch v.verdict {
      case .fitsInRAM:
        "\(cache) GiB · no KV spill at \(at)"
      case .spills(let gib):
        "\(cache) GiB · holds the \(HubSummary.gib(gib)) GiB spill at \(at)"
          + (v.ssdCacheGiB >= 2 * gib ? " with room to spare" : "")
      case .exceedsSSD(let over):
        "\(cache) GiB · too small: the spill at \(at) overflows it by \(HubSummary.gib(over)) GiB"
      case .unknown:
        ""
      }
    return text + " · [Memory →](splash://memory)"
  }

  private var ssdCacheCard: some View {
    card("SSD prefix cache") {
      VStack(alignment: .leading, spacing: 10) {
        let diskVerdict = SettingsValidator.diskTier(
          config.config.maxCacheDisk,
          autoGiB: MemoryBudgetBar<EmptyView>.autoSSDCacheGiB(cacheDir: config.config.cacheDir))
        let diskWarning = diskVerdict?.ok == false ? diskVerdict?.text : nil
        let diskSubtitle =
          diskWarning == nil
          ? (diskVerdict?.text ?? "SSD quota for cached KV pages and states · Auto = up to 32 GiB")
          : ""
        let currentDiskVal = config.config.maxCacheDisk ?? "auto"
        let standardTiers = ["auto", "0", "5G", "10G", "16G", "32G", "48G", "64G"]
        let isCustomTier = !standardTiers.contains(currentDiskVal)
        formRow(
          "Disk Cache Tier", diskSubtitle, flags: ["--max-cache-disk"], status: diskSpillStatus,
          warning: diskWarning,
          help:
            "SSD quota for cached KV pages and states (--max-cache-disk). Auto follows volume free space up to 32G, 0 disables. Temporary unless Persist Cache is on."
        ) {
          HStack(spacing: 6) {
            SelectField(
              selection: Binding(
                get: {
                  if isCustomTier { return "custom" }
                  return currentDiskVal
                },
                set: { val in
                  if val == "custom" {
                    if config.config.maxCacheDisk == nil || config.config.maxCacheDisk == "auto" {
                      config.config.maxCacheDisk = "20G"
                    }
                  } else if val == "auto" {
                    config.config.maxCacheDisk = nil
                  } else {
                    config.config.maxCacheDisk = val
                  }
                }
              ),
              options: [
                ("Auto (Default)", "auto"),
                ("Off (Disabled)", "0"),
                ("5 GiB", "5G"),
                ("10 GiB", "10G"),
                ("16 GiB", "16G"),
                ("32 GiB", "32G"),
                ("48 GiB", "48G"),
                ("64 GiB", "64G"),
              ] + (isCustomTier ? [("Custom (\(currentDiskVal))", "custom")] : [])
            )

            if isCustomTier {
              TextField(
                "Size",
                text: Binding(
                  get: { config.config.maxCacheDisk ?? "" },
                  set: { val in
                    let trimmed = val.trimmingCharacters(in: .whitespaces)
                    config.config.maxCacheDisk = trimmed.isEmpty ? nil : trimmed
                  }
                )
              )
              .zoomField()
              .controlWidth(.s, scale: uiScale)
            }
          }
        }

        let diskTierEnabled = SettingsValidator.diskTierEnabled(config.config.maxCacheDisk)
        toggleRow(
          "Persist Cache Across Restarts",
          diskTierEnabled
            ? "Keeps prompts and recent replies on the SSD, unencrypted"
            : "Requires Disk Cache Tier above 0",
          flags: ["--persistent-cache"],
          isOn: $config.config.persistentCache,
          disabled: !diskTierEnabled,
          help:
            "Preserves the prefix KV cache on disk between server restarts. Requires a disk cache tier to be configured."
        )

        let cacheDir = config.config.cacheDir ?? ""
        let cacheDirWarning: String? =
          cacheDir.isEmpty || cacheDir.hasPrefix("/") || cacheDir.hasPrefix("~")
          ? nil : "Use an absolute path or ~/…"
        formRow(
          "Cache Folder",
          cacheDirWarning
            ?? "--cache-dir · restart-surviving prompt cache · blank = ~/Library/Caches/Splash/prefix-cache",
          flags: ["--cache-dir"],
          warning: cacheDirWarning,
          help:
            "splash serve --cache-dir: where the persistent prefix cache keeps KV pages and states, so a conversation's earlier turns restore instead of re-prefilling after a restart. Blank keeps the server's own default. Needs Persist Cache on, since the server refuses the flag alone; another folder starts cold, because the files already written are not moved. The server creates the folder when it is missing.",
          disabled: !(config.config.persistentCache && diskTierEnabled)
        ) {
          IconField(
            placeholder: "Default",
            text: Binding(
              get: { config.config.cacheDir ?? "" },
              set: { val in
                let trimmed = val.trimmingCharacters(in: .whitespaces)
                config.config.cacheDir = trimmed.isEmpty ? nil : trimmed
              }
            ),
            icon: "folder", iconLabel: "Choose a cache folder", width: .xl, scale: uiScale
          ) {
            chooseCacheDir()
          }
        }
        cachedStatesRow
        pleFileCacheRow
      }
    }
  }

  /// One size field for the streaming-store flags, with the verdict coming from
  /// the same sanitizer the launcher uses so a typo shows here rather than as a
  /// flag the spawn silently dropped.
  private func storeRow(
    _ title: String,
    _ field: Binding<String?>,
    placeholder: String,
    allowOff: Bool,
    flags: [String],
    live: SettingsValidator.Verdict? = nil,
    help: String
  ) -> some View {
    let value = field.wrappedValue
    let verdict = live ?? SettingsValidator.storeSize(value, allowOff: allowOff)
    let warning = verdict?.ok == false ? verdict?.text : nil
    let subtitle = verdict?.text ?? "Auto — engine decides from the memory budget"
    return formRow(title, subtitle, flags: flags, warning: warning, help: help) {
      TextField(
        placeholder,
        text: Binding(
          get: { value ?? "" },
          set: { val in
            let trimmed = val.trimmingCharacters(in: .whitespaces)
            field.wrappedValue = trimmed.isEmpty ? nil : trimmed
          }
        )
      )
      .zoomField()
      .controlWidth(.s, scale: uiScale)
    }
  }

  private func idleReleaseSubtitle() -> (subtitle: String, warning: String?) {
    let configured = SettingsValidator.idleRelease(config.config.idleRelease)
    let effective = SettingsValidator.idleReleaseEffective(
      configured: config.config.idleRelease,
      weights: stats.latest?.weights
    )
    if let configured, !configured.ok {
      return ("", configured.text)
    }
    if let effective, !effective.ok {
      return ("", effective.text)
    }
    if let effective {
      return (effective.text, nil)
    }
    if let configured {
      return (configured.text, nil)
    }
    return ("Unload weights during inactivity · blank = 10m", nil)
  }

  // MARK: - Sub-Tab 4: Network & API Access

  /// The "Listen on" row's segments in display order, each paired with the
  /// stored `bindScope` value it writes — the value the old Expose switch and
  /// bind-scope picker wrote for the equivalent choice: the first segment is
  /// the switch off, the rest are the switch on + that scope. Single source of
  /// truth for the picker's titles, values, width and caption.
  static let listenOnSegments: [(title: String, scope: String)] = [
    ("This Mac only", "loopback"),
    ("LAN IP", "lan"),
    ("All interfaces", "all"),
    ("Custom…", "custom"),
  ]

  /// §2.6: the picker's width is its content with all segments equal to the
  /// widest. FixedSegmented pins each segment to `width / count`, so the total
  /// is the widest label plus AppKit's per-segment bezel padding (~24 pt
  /// measured; 28 leaves slack), times the count. Measured at the 100 % font —
  /// the zoom step scales the labels and the width together.
  private var listenOnWidth: CGFloat {
    let font = NSFont.systemFont(ofSize: FixedSegmented<String>.baseFontSize)
    let titles = Self.listenOnSegments.map(\.title)
    let widest =
      titles.map {
        ($0 as NSString).size(withAttributes: [.font: font]).width
      }.max() ?? 0
    return CGFloat(titles.count) * (widest + 28)
  }

  /// The row's one-line caption: what the stored scope means in practice.
  private var listenOnCaption: String {
    switch config.config.bindScope {
    case "loopback":
      return "Only apps on this Mac can connect · 127.0.0.1:\(config.config.port)"
    case "lan", "all":
      return "Reachable from your LAN at \(process.endpointHost):\(config.config.port)"
    default:  // "custom" — the closed set's last value.
      return "Bind to a specific address"
    }
  }

  private var networkCard: some View {
    card("Network & API access") {
      VStack(alignment: .leading, spacing: 10) {
        // API Endpoint
        formRow(
          "API Endpoint",
          config.config.bindScope == "loopback"
            ? "This Mac only · base URL for OpenAI and Anthropic clients"
            : "Reachable from your LAN · base URL for clients on other devices",
          help:
            "Base URL for OpenAI- and Anthropic-shaped clients: append /chat/completions, /responses or /messages."
        ) {
          HStack(spacing: 6) {
            Text(process.endpointURL)
              .font(f(.callout, nil, design: .monospaced))
              .lineLimit(1)
              .minimumScaleFactor(0.7)
              .textSelection(.enabled)
              // The text fills the token like IconField's TextField does, so
              // the URL leads the control column and the copy button lands at
              // the token's trailing edge instead of the pair drifting right.
              .frame(maxWidth: .infinity, alignment: .leading)
              // Field chrome on the text only, as IconField does: the copy icon
              // stays outside the bezel, inside the same width token. Read-only,
              // so it never takes a ring and renders at the disabled dim.
              .zoomField(editable: false)
              .disabled(true)
            Button {
              let pb = NSPasteboard.general
              pb.clearContents()
              pb.setString(process.endpointURL, forType: .string)
              copiedEndpoint = true
              DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                copiedEndpoint = false
              }
            } label: {
              Image(systemName: copiedEndpoint ? "checkmark" : "doc.on.doc")
                .foregroundStyle(copiedEndpoint ? Color.green : Color.secondary)
                .frame(width: 18 * uiScale, height: 18 * uiScale)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Copy API endpoint")
            .help("Copy \(process.endpointURL)")
          }
          .controlWidth(.xl, scale: uiScale)
        }

        // Port
        let portVerdict = SettingsValidator.port(
          config.config.port,
          inUse: process.portListening,
          running: process.isActivelyServing(on: config.config.port)
        )
        let portWarning = portVerdict?.ok == false ? portVerdict?.text : nil
        let portSubtitle =
          portWarning == nil ? (portVerdict?.text ?? "HTTP port splash listens on") : ""
        formRow(
          "Port", portSubtitle, warning: portWarning,
          help:
            "The port splash serve listens on. It is also this app's base URL, and the port the tray polls."
        ) {
          TextField("8000", value: $config.config.port, format: .number.grouping(.never))
            .zoomField()
            .controlWidth(.s, scale: uiScale)
        }

        Divider().opacity(0.4)

        // The access group — who may reach the server, what it answers to, and
        // under which names. The request limits sit below it, behind a rule.
        // "Listen on" (docs/mockups/form-layout.html) replaces the Expose
        // switch + bind-scope picker: every segment writes the stored value
        // the two old controls wrote, and exposeWarning (nil for loopback)
        // still guards the exposure itself.
        formRow(
          "Listen on",
          listenOnCaption,
          flags: ["--host"],
          warning: exposeWarning,
          help:
            "Binds splash serve to a network interface (--host). 'This Mac only' leaves it on 127.0.0.1. An exposed server answers every device on the LAN; an API key is recommended, not required. Takes effect after Restart Server (⌘R)."
        ) {
          FixedSegmented(
            width: listenOnWidth, titles: Self.listenOnSegments.map(\.title),
            values: Self.listenOnSegments.map(\.scope),
            selection: $config.config.bindScope
          )
          .fixedSize()
        }

        if config.config.bindScope == "custom" {
          // The address sits directly under the row, in the control column,
          // with its caption under it (the mockup's "Custom…" state).
          VStack(alignment: .leading, spacing: 2 * uiScale) {
            TextField(
              "10.0.0.5",
              text: Binding(
                get: { config.config.bindHost ?? "" },
                set: { val in
                  let trimmed = val.trimmingCharacters(in: .whitespaces)
                  config.config.bindHost = trimmed.isEmpty ? nil : trimmed
                }
              )
            )
            .zoomField()
            .controlWidth(.xl, scale: uiScale)
            .help(
              "Passed as --host. An address this Mac does not have fails the server's startup, so prefer a scope over a literal."
            )
            Text("Address or name this Mac binds")
              .font(f(size: 11))
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
          .padding(.leading, 212 * uiScale)
        }

        formRow(
          "API Key", "Bearer token for client authentication · blank = none",
          flags: ["--api-key"],
          help:
            "Sent through SPLASH_API_KEY. Clients must send the same value; blank allows local loopback without a token."
        ) {
          IconField(
            placeholder: "Optional",
            text: Binding(
              get: { config.config.apiKey ?? "" },
              set: { value in
                let trimmed = value.trimmingCharacters(in: .whitespaces)
                config.config.apiKey = trimmed.isEmpty ? nil : trimmed
              }
            ),
            icon: "dice", iconLabel: "Generate API key",
            width: .xl, scale: uiScale
          ) {
            config.config.apiKey = SplashConfig.newAPIKey()
          }
        }

        VStack(alignment: .leading, spacing: 2 * uiScale) {
          HStack(alignment: .top, spacing: 12 * uiScale) {
            HStack(spacing: 6 * uiScale) {
              Text("Allowed Hosts")
                .font(f(size: 13, weight: .semibold))
              changedDot(flags: ["--allowed-host"])
            }
            .frame(width: 200 * uiScale, alignment: .leading)
            .padding(.top, 4 * uiScale)
            literalEditorBox(
              $config.config.allowedHost, focused: $hostsFocused, minHeight: 48, maxHeight: 72
            )
            .frame(maxWidth: .infinity)
          }
          VStack(alignment: .leading, spacing: 2 * uiScale) {
            let caption = "Extra Host names a client may use · blank = none"
            Text(rowStatus(["--allowed-host"], status: caption) ?? caption)
              .font(f(size: 11))
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
          .padding(.leading, 212 * uiScale)
        }
        .modifier(
          OptionalHelp(
            text:
              "Host names the server answers to beyond its bind address and localhost. Repeatable via --allowed-host. Clients on the LAN by IP address are already served; this is for a name such as mymac.local, and it keeps DNS-rebound pages out."
          ))

        Divider().opacity(0.4)

        optionalTextRow(
          "Max Request Size",
          "Largest accepted HTTP request body · blank = \(defMaxRequestSize)",
          flags: ["--max-request-size"],
          placeholder: "\(defMaxRequestSize) (Default)", field: $config.config.maxRequestSize,
          width: .m,
          help: "Largest accepted request body. Blank uses the server default of 128M."
        )

        toggleRow(
          "Disable Web UI", "Disable the browser chat interface (--no-webui)",
          flags: ["--no-webui"],
          isOn: $config.config.noWebUI)

      }
    }
  }

  // MARK: - Sub-Tab 5: Model & Input

  /// Sentinel for the Model row's last option. Not a hub id (those are in
  /// `org/name` form), so it can never collide with a configured model.
  private static let otherHubIdSentinel = "__other__"

  private func commitModelId() {
    let id = modelIdDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !id.isEmpty else {
      modelIdDraft = config.config.model
      return
    }
    guard id != config.config.model else { return }
    config.deferRestart = true
    config.setModel(id)
    showOtherHubId = false
  }

  private var modelIdRow: some View {
    // Options exactly as Statistics → Coding builds them (ModelCatalog.menuOptions),
    // plus the "Other Hub id…" disclosure last.
    let options =
      ModelCatalog.menuOptions(selected: config.config.model)
      + [(label: "Other Hub id…", value: Self.otherHubIdSentinel)]
    // Busy caption and spinner mirror Live's header (DashboardView.header):
    // the configured model is loading, and the caption names it. A pending
    // Model pick gets the "Running: …" status prefix (§2.6, restart bar).
    // "Running" claims the server is up: stopped or failed it stays blank.
    let status =
      process.isBusy
      ? "Loading \(ModelCatalog.displayName(for: config.config.model))…"
      : isChanged("--model")
        ? nil
        : process.state == .running ? "Running" : nil
    let subtitle =
      isChanged("--model")
      ? "that model's own settings load on restart"
      : "switching restarts the server with that model's own settings"
    return formRow("Model", subtitle, flags: ["--model"], status: status) {
      HStack(spacing: 8) {
        SelectField(
          selection: Binding(
            get: { showOtherHubId ? Self.otherHubIdSentinel : config.config.model },
            set: { value in
              guard value != Self.otherHubIdSentinel else {
                showOtherHubId = true
                return
              }
              // A Settings pick is a pending change: no confirmation and no
              // restart, the restart bar applies it (docs/mockups/restart-bar.html).
              if value != config.config.model {
                showOtherHubId = false
                config.deferRestart = true
                config.setModel(value)
              } else {
                showOtherHubId = false
              }
            }
          ),
          options: options,
          width: .xl
        )
        .accessibilityIdentifier("settings.model.picker")
        if process.isBusy {
          ProgressView()
            .controlSize(.small)
            .tint(.orange)
        }
      }
    }
  }

  private var modelCard: some View {
    card("Model identity & input") {
      VStack(alignment: .leading, spacing: 10) {
        modelIdRow

        if showOtherHubId {
          // The field sits under the row in the control column with its caption
          // under it (the mockup's "Other Hub id…" state, as Listen on's custom).
          VStack(alignment: .leading, spacing: 2 * uiScale) {
            TextField("mlx-community/Qwen3.8-27B-4bit", text: $modelIdDraft)
              .zoomField()
              .controlWidth(.xl, scale: uiScale)
              .onSubmit(commitModelId)
              .onAppear { modelIdDraft = config.config.model }
              .help(
                "The cache is the one CLI → Environment Variables points at (HF_HUB_CACHE or HF_HOME). Not a folder path. Setting an id clears the local model folder; splash reports at Start Server whether it can serve the id."
              )
            Text("Hub id passed to --model · Return to switch · downloads on first start")
              .font(f(size: 11))
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
          .padding(.leading, 212 * uiScale)
        }

        optionalTextRow(
          "Model Alias", "Extra name clients can use instead of the model id · blank = none",
          flags: ["--served-model-name"],
          placeholder: "default", field: $config.config.servedModelName,
          help:
            "Passed as --served-model-name. Clients using the alias keep working across model switches. Remove any --served-model-name from Extra Serve Args to avoid a second alias."
        )

        toggleRow(
          "Announce Alias",
          "Report the alias first in /v1/models and replies (--announce-served-name)",
          flags: ["--announce-served-name"],
          isOn: $config.config.announceServedName,
          disabled: (config.config.servedModelName?.trimmingCharacters(in: .whitespaces).isEmpty
            ?? true),
          help: "Needs a Model Alias above; without one the flag is never passed.")

        formRow(
          "Reasoning Effort", "Default thinking depth for chat clients · blank = model template",
          flags: ["--default-reasoning-effort"],
          help:
            "Passed as --default-reasoning-effort. Shapes the prompt via the chat template; a model whose template ignores it is unaffected. Upstream's off alias is accepted and stored as none, which older binaries also accept."
        ) {
          SelectField(
            selection: Binding(
              get: { config.config.reasoningEffort ?? "" },
              set: { config.config.reasoningEffort = $0.isEmpty ? nil : $0 }
            ),
            options: [("Model Template", "")]
              + SplashConfig.reasoningEffortValues.map { v in
                (v == "none" ? "Off (None)" : v.capitalized, v)
              }
          )
        }

        formRow(
          "Strict Thinking",
          config.config.strictThinking == "off"
            ? "Off · a stop token may end a reply inside thinking"
            : config.config.strictThinking == "on"
              ? "On · --strict-thinking (splash 1.7.8+)"
              : "Auto · only requests that offer tools — --strict-thinking auto (splash 1.8.1+)",
          flags: ["--strict-thinking"],
          warning: config.config.strictThinking == "auto"
            && process.state == .running && !process.launchArgs.contains("auto")
            ? "Auto needs splash 1.8.1+ — this binary would reject it" : nil,
          help:
            "Server-wide, not per model: while a reply's thinking block is open, a stop token never ends the output. Off holds nothing, On holds every thinking request, Auto holds only requests that offer tools. Auto and the value form need splash 1.8.1+."
        ) {
          SelectField(
            selection: Binding(
              get: { config.config.strictThinking },
              set: { config.config.strictThinking = $0 }
            ),
            options: [
              ("Off", "off"),
              ("On", "on"),
              ("Auto (Tool Requests)", "auto"),
            ]
          )
        }

        loraRow

        optionalTextRow(
          "Max Image Pixels", "Maximum image resolution for vision models · blank = server default",
          flags: ["--max-image-pixels"],
          placeholder: "Server default", field: $config.config.maxImagePixels,
          help: "Largest image the vision path will encode, in pixels. Blank uses server default."
        )

        toggleRow(
          "Language Only", "Skip vision weights to conserve memory (--language-only)",
          flags: ["--language-only"],
          isOn: $config.config.languageOnly)
      }
    }
  }

  // MARK: - Sub-Tab 6: App Behavior

  private var lifecycleCard: some View {
    card("Application & lifecycle") {
      VStack(alignment: .leading, spacing: 11) {
        formRow(
          "Theme", "Auto follows macOS · Dark uses the navy window",
          help:
            "The app window appearance. Auto follows the macOS appearance; Light and Dark pin it. Applies immediately — no server restart."
        ) {
          FixedSegmented(
            width: 180, titles: ["Auto", "Light", "Dark"], values: ["auto", "light", "dark"],
            selection: $config.config.theme
          )
          .fixedSize()
        }

        toggleRow(
          "Launch at login", "Open SplashControl automatically when you log in",
          isOn: $config.config.startOnLogin)
        toggleRow(
          "Start server on launch", "Run splash serve automatically when SplashControl starts",
          isOn: $config.config.autoStart)
        toggleRow(
          "Restart server automatically", "If it ends unexpectedly · at most 3 times in 10 minutes",
          isOn: $config.config.autoRecover,
          help:
            "A server stopped outside this app, for example with Ctrl-C in a terminal, also comes back. Stop in this app keeps it off."
        )
        toggleRow(
          "Stop server on quit", "Terminate splash server when SplashControl exits",
          isOn: $config.config.stopOnQuit)
        toggleRow(
          "Allow Idle Sleep", "Let the Mac sleep while requests run (--allow-idle-sleep)",
          flags: ["--allow-idle-sleep"],
          warning: config.config.allowIdleSleep
            && !process.launchArgs.contains("--allow-idle-sleep")
            ? "On but not passed — the resolved splash binary predates 1.4.0" : nil,
          isOn: $config.config.allowIdleSleep,
          help: "Off is the server default: the Mac stays awake until requests finish.")
        toggleRow(
          "Menu bar token rate", "Show decode tokens/sec beside the tray icon",
          isOn: $config.config.showTrayTps)

        Divider().opacity(0.4)

        formRow("Poll Interval", "GET /status query cadence") {
          FixedSegmented(
            width: 180, titles: ["1 s", "2 s", "5 s"], values: [1.0, 2.0, 5.0],
            selection: Binding(
              get: { config.config.pollIntervalSec },
              set: { config.config.pollIntervalSec = $0 }
            )
          )
          .fixedSize()
        }

        formRow("Chart Window", "Rolling time window for telemetry charts") {
          FixedSegmented(
            width: 180, titles: ["15 min", "30 min", "1 h"], values: [15, 30, 60],
            selection: Binding(
              get: { config.config.windowMinutes },
              set: { config.config.windowMinutes = $0 }
            )
          )
          .fixedSize()
        }
      }
    }
  }

  /// The card body, built from the fields above; `body` and the snap share it
  /// so the picture shows these rows and not a copy of them.
  func mcpCardBody() -> some View {
    card("MCP server") {
      VStack(alignment: .leading, spacing: 11) {
        toggleRow(
          "Let agents use Splash Control",
          "They can see the status and switch the model",
          isOn: Binding(
            get: { mcpOverride ?? config.config.mcpEnabled },
            set: { newValue in
              // The override is a fact about a render, not a new setting.
              guard mcpOverride == nil else { return }
              config.config.mcpEnabled = newValue
              MCPController.shared.setEnabled(newValue, config: config.config)
            }
          ),
          help:
            "A local MCP endpoint on 127.0.0.1:9001/mcp that agents on this Mac can reach. They can read the server status and the installed model ids. Nothing leaves this machine."
        )

        if mcpOn {
          // Address + Copy.
          formRow("Address", "") {
            HStack(spacing: 6) {
              Text(Self.mcpAddress)
                .font(f(.callout, nil, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .zoomField(editable: false)
                .disabled(true)
              copyChip(id: "address", value: Self.mcpAddress, label: "Copy MCP address")
            }
            .controlWidth(.xl, scale: uiScale)
          }

          // API key: the model server's key, never a second one.
          formRow("API key", "Same key as the model server") {
            HStack(spacing: 6) {
              Text(mcpHasKey ? "Set" : "None")
                .font(f(.callout))
                .foregroundStyle(mcpHasKey ? Color.primary : Color.secondary)
              if mcpHasKey {
                copyChip(
                  id: "key", value: config.config.apiKey ?? "", label: "Copy MCP API key")
                Button("Change") {
                  subTab = .network
                }
                .controlSize(.small)
                .accessibilityIdentifier("settings.mcp.changeKey")
              }
            }
          }
        }
      }
      .onChange(of: stats.latest?.instance?.model) { refreshMCPSnapshot() }
      .onChange(of: stats.latest?.ready) { refreshMCPSnapshot() }
      .onChange(of: process.state) { refreshMCPSnapshot() }
    }
  }

  private var mcpOn: Bool { mcpOverride ?? config.config.mcpEnabled }

  /// The MCP server card (docs/mockups/mcp-model-switch.html): one switch,
  /// and while it is on the address and the key. No second key: Change opens
  /// the existing key field in Settings > Network.
  private var mcpCard: some View {
    mcpCardBody()
  }

  /// The key's Set/None verdict: the snap's local value when it gave one.
  private var mcpHasKey: Bool {
    mcpHasAPIKey
      ?? !(config.config.apiKey ?? "").trimmingCharacters(in: .whitespaces).isEmpty
  }

  /// The endpoint the switch turns on; the listener binds 127.0.0.1:9001.
  static let mcpAddress = "http://127.0.0.1:9001/mcp"

  /// Keeps the listener's `status` answer current while this view is open.
  private func refreshMCPSnapshot() {
    MCPTools.statusSnapshot = MCPTools.Snapshot(
      model: stats.latest?.instance?.model,
      ready: stats.latest?.ready,
      state: {
        switch process.state {
        case .running: return "running"
        case .starting, .restarting: return "starting"
        default: return "stopped"
        }
      }()
    )
  }

  /// The small Copy chip the address and key rows share: copies `value`,
  /// ticks for a moment, identifies itself by `id`.
  private func copyChip(id: String, value: String, label: String) -> some View {
    Button {
      let pb = NSPasteboard.general
      pb.clearContents()
      pb.setString(value, forType: .string)
      copiedMCP = id
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
        if copiedMCP == id { copiedMCP = nil }
      }
    } label: {
      Image(systemName: copiedMCP == id ? "checkmark" : "doc.on.doc")
        .foregroundStyle(copiedMCP == id ? Color.green : Color.secondary)
        .frame(width: 18 * uiScale, height: 18 * uiScale)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
    .help(label)
  }

  // MARK: - Sub-Tab 7: CLI & Binary

  private var cliCard: some View {
    card("Binary & launch command") {
      VStack(alignment: .leading, spacing: 12) {
        optionalTextRow(
          "Splash Binary", "Executable path for splash serve · blank = /opt/homebrew/bin/splash",
          placeholder: "/opt/homebrew/bin/splash", field: $config.config.splashPath,
          help: "Executable path for splash serve. Override it to run a custom build."
        )

        VStack(alignment: .leading, spacing: 2 * uiScale) {
          HStack(alignment: .top, spacing: 12 * uiScale) {
            Text("Extra Serve Args")
              .font(f(size: 13, weight: .semibold))
              .frame(width: 200 * uiScale, alignment: .leading)
              .padding(.top, 4 * uiScale)
            literalEditorBox($config.config.extraArgs, focused: $extraArgsFocused)
              .frame(maxWidth: .infinity)
          }
          VStack(alignment: .leading, spacing: 2 * uiScale) {
            Text("Only flags with no control above · appended verbatim")
              .font(f(size: 11))
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
          .padding(.leading, 212 * uiScale)
        }
        .modifier(
          OptionalHelp(
            text:
              "Appended verbatim to splash serve, after every dedicated control (e.g. --host, --allowed-origin, --shutdown-timeout, --cache-history-spacing, --sampling-default, --recalibrate-ane, --draft-revision)."
          ))

        environmentEditor

        Divider().opacity(0.4)

        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Text("LAUNCH COMMAND")
              .font(f(.caption2, .bold))
              .foregroundStyle(.secondary)
            Spacer()
            Button {
              NSPasteboard.general.clearContents()
              NSPasteboard.general.setString(process.launchCommandPreview, forType: .string)
            } label: {
              HStack(spacing: 3) {
                Image(systemName: "doc.on.doc")
                Text("Copy Command")
              }
              .font(f(.caption2, .medium))
              .padding(.horizontal, 6)
              .padding(.vertical, 2)
              .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
          }

          Text(process.launchCommandPreview)
            .font(f(.caption, nil, design: .monospaced))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            .overlay(
              RoundedRectangle(cornerRadius: 8)
                .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
            )
          if SplashProcess.masksEnvironment(config.config.envVars) {
            Text("Secret values are masked in this preview and in Copy Command")
              .font(f(.caption))
              .foregroundStyle(.tertiary)
          }
        }
      }
    }
  }

  /// Free-form `KEY=VALUE` environment lines (issue #84). A GUI app inherits
  /// launchd's environment, never the login shell's, so an `HF_HOME` pointing
  /// at another volume has to be configured here rather than in a dotfile.
  private var environmentEditor: some View {
    let invalid = SplashProcess.parseEnvironment(config.config.envVars).invalidLines
    return VStack(alignment: .leading, spacing: 2 * uiScale) {
      HStack(alignment: .top, spacing: 12 * uiScale) {
        Text("Environment Variables")
          .font(f(size: 13, weight: .semibold))
          .frame(width: 200 * uiScale, alignment: .leading)
          .padding(.top, 4 * uiScale)
        // The effective variable, not HF_HOME: when both are set, HF_HUB_CACHE
        // wins, so a single-line example must be the one that always applies.
        literalEditorBox(
          $config.config.envVars,
          placeholder: "HF_HUB_CACHE=/Volumes/Models/huggingface/hub", focused: $envFocused
        )
        .frame(maxWidth: .infinity)
      }
      VStack(alignment: .leading, spacing: 2 * uiScale) {
        Text("One KEY=VALUE per line · applies on the next Start Server")
          .font(f(size: 11))
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        // While the field is being edited every half-typed line is "invalid";
        // warn on blur instead of under the caret.
        if !invalid.isEmpty, !envFocused {
          Label(
            invalid.count == 1
              ? "Line \(invalid[0]) is not KEY=VALUE · skipped"
              : "Lines \(invalid.map(String.init).joined(separator: ", ")) are not KEY=VALUE · skipped",
            systemImage: "exclamationmark.triangle.fill"
          )
          .font(f(size: 11))
          .foregroundStyle(Color.orange)
          .lineLimit(1)
        }
      }
      .padding(.leading, 212 * uiScale)
    }
    .modifier(
      OptionalHelp(
        text:
          "Passed to splash serve's environment, not its arguments. A GUI app does not inherit the login shell, so HF_HOME / HF_HUB_CACHE belong here when models live on another volume. HF_HUB_CACHE wins over HF_HOME's hub folder."
      ))
  }

  // MARK: - Sizing & Helpers

  /// Picker rows for the context window: the choices the host can afford plus
  /// whatever is configured, so a non-standard value stays selectable (the
  /// `""` Auto row is always present, so the selection is always in range).
  private var contextWindowRows: [String] {
    var rows = SplashConfig.contextChoices(physicalGiB: HostMemory.physicalGiB)
    let configured = config.config.maxContext ?? ""
    if !rows.contains(configured) { rows.append(configured) }
    return rows
  }
}

// MARK: - Tooltip Helper

private struct OptionalHelp: ViewModifier {
  let text: String?

  @ViewBuilder
  func body(content: Content) -> some View {
    if let text, !text.isEmpty {
      content.help(text)
    } else {
      content
    }
  }
}

// MARK: - Literal editor chrome

/// Ring for the literal text editors: accent while the editor owns focus, half
/// accent on hover, hairline at rest. A `ViewModifier` because the hover state
/// is per box, and `literalEditorBox` is a func on the shared Settings view.
private struct EditorChrome: ViewModifier {
  let isFocused: Bool
  @State private var hovered = false

  func body(content: Content) -> some View {
    content
      .overlay(
        RoundedRectangle(cornerRadius: 6)
          .stroke(color, lineWidth: isFocused ? 2 : (hovered ? 1 : 0.5))
      )
      .onHover { hovered = $0 }
      .animation(.easeOut(duration: 0.12), value: hovered)
  }

  private var color: Color {
    if isFocused { return .accentColor }
    if hovered { return .accentColor.opacity(0.5) }
    return Color.primary.opacity(0.06)
  }
}

// MARK: - Validation

/// Field-level checks for the values that otherwise fail late.
///
/// Every one of these is a value splash accepts at the CLI but may reject, or
/// silently reinterpret, at launch — so the point is to say it here rather than
/// in the crash log.
enum SettingsValidator {
  struct Verdict {
    let ok: Bool
    let text: String
  }

  /// `--idle-release` takes `off`, a bare number of **seconds**, or a number
  /// with one `s`/`m`/`h` suffix. The server's parser is strict — `abc`, `15x`
  /// and `1h30m` all abort startup with exit 2 — so a typo here is a dead
  /// server, not a warning. The accept/reject decision comes from
  /// `ServerArguments.sanitizedIdleRelease`, the same function the launcher uses,
  /// so this verdict cannot disagree with what actually gets passed.
  ///
  /// The trap it exists to name: a bare number is **seconds**. `15` means
  /// fifteen seconds, which fails silently by releasing the weights almost
  /// immediately — the same trap `--max-memory 32` sets for GiB.
  static func idleRelease(_ value: String?) -> Verdict? {
    guard let value else { return nil }
    let raw = value.trimmingCharacters(in: .whitespaces)
    if raw.isEmpty { return Verdict(ok: true, text: "Server default · 10m") }

    guard let sanitized = ServerArguments.sanitizedIdleRelease(value) else {
      return Verdict(ok: false, text: "Not a duration — try 90s, 30m, 2h, or off")
    }
    if sanitized == "off" {
      return Verdict(ok: true, text: "Weights stay resident between requests")
    }
    guard let n = Double(sanitized.dropLast(sanitized.last!.isNumber ? 0 : 1)) else { return nil }
    let noun =
      sanitized.last!.isNumber
      ? "seconds" : ["s": "seconds", "m": "minutes", "h": "hours"][String(sanitized.last!)]!
    let suffix = sanitized.last!.isNumber ? " — a bare number is seconds, not minutes" : ""
    return Verdict(ok: true, text: String(format: "%.0f %@%@", n, noun, suffix))
  }

  /// What the *running* server reports, as opposed to what is typed above.
  ///
  /// This exists to catch one failure that nothing else would: the capability
  /// gate (ARCHITECTURE.md § 4.6) silently omits `--idle-release` on a binary
  /// older than 1.2.1, and the server then applies its own 10-minute default. Nothing
  /// looks broken — the engine works, weights still release, just on a schedule
  /// nobody chose. Showing the resolved interval is how that becomes visible.
  ///
  /// The three outcomes are deliberately distinct, because `nil` here means two
  /// different things and conflating them would be its own lie: `weights == nil`
  /// means the server predates 1.2.1 or has not answered yet (say nothing), and
  /// a present `weights` with a null interval means idle release is **off**.
  /// Compact human form of an interval. Deliberately never rounds: 90 s must
  /// not become "2m", which is the kind of quiet 33% error nobody would ever
  /// report.
  private static func interval(_ seconds: Double) -> String {
    let whole = seconds.truncatingRemainder(dividingBy: 1) == 0
    if whole, seconds >= 3600, seconds.truncatingRemainder(dividingBy: 3600) == 0 {
      return "\(Int(seconds / 3600))h"
    }
    if whole, seconds >= 60, seconds.truncatingRemainder(dividingBy: 60) == 0 {
      return "\(Int(seconds / 60))m"
    }
    return "\(Int(seconds))s"
  }

  static func idleReleaseEffective(
    configured: String?,
    weights: StatusDTO.Weights?
  ) -> Verdict? {
    guard let weights else { return nil }
    guard let seconds = weights.idleReleaseSeconds else {
      return Verdict(ok: true, text: "Server: off · weights stay resident")
    }
    let shown = interval(seconds)

    guard let sanitized = ServerArguments.sanitizedIdleRelease(configured) else {
      return Verdict(ok: true, text: "Server: \(shown)")
    }
    if sanitized == "off" {
      return Verdict(
        ok: false, text: "Server: \(shown) — you set off, so weights are being released")
    }
    guard let wanted = ServerArguments.idleReleaseSeconds(configured) else {
      return Verdict(ok: true, text: "Server: \(shown)")
    }
    if abs(wanted - seconds) < 1 { return Verdict(ok: true, text: "Server: \(shown)") }
    return Verdict(ok: false, text: "Server: \(shown) — not the \(interval(wanted)) you set")
  }

  /// `58G`, `24G`, `4G`, `80%`, or blank for auto. A bare number is the trap:
  /// `--max-memory 32` is not 32 GiB, and it does not fail where you typed it.
  static func memory(_ value: String?, physical: Double?) -> Verdict? {
    guard let value, !value.isEmpty else { return nil }
    let lower = value.trimmingCharacters(in: .whitespaces).lowercased()
    if lower.hasSuffix("%") {
      guard let pct = Double(lower.dropLast()), (1...100).contains(pct) else {
        return Verdict(ok: false, text: "Not a percentage: write e.g. 80%")
      }
      return Verdict(ok: true, text: String(format: "%.0f%% of physical memory", pct))
    }
    guard let number = Double(lower.dropLast(lower.hasSuffix("g") ? 1 : 0)),
      lower.hasSuffix("g") || lower.hasSuffix("m") || lower.hasSuffix("k")
    else {
      return Verdict(
        ok: false,
        text: "Expected a size like 36G — a bare number is not GiB")
    }
    let gib =
      lower.hasSuffix("g")
      ? number
      : lower.hasSuffix("m")
        ? number / 1024
        : number / (1024 * 1024)
    guard gib >= 1 else {
      return Verdict(ok: false, text: String(format: "%.3f GiB is too small to hold a model", gib))
    }
    if let physical, gib >= physical {
      return Verdict(
        ok: false,
        text: String(format: "%.0f GiB is the whole machine — leave headroom for the OS", physical))
    }
    let base = String(format: "%.1f GiB", gib)
    guard let physical else { return Verdict(ok: true, text: base) }
    return Verdict(
      ok: true,
      text: base
        + String(
          format: " · headroom %.1f GiB on %.0f GiB",
          physical - gib, physical))
  }

  /// `128K`, `32K`, `262144` — splash takes a count too, which is why this
  /// accepts both and why the window is shown in tokens either way.
  static func context(_ value: String?) -> Verdict? {
    guard let value, !value.isEmpty else { return nil }
    let lower = value.trimmingCharacters(in: .whitespaces).lowercased()
    let tokens: Double
    if lower.hasSuffix("k") {
      guard let k = Double(lower.dropLast()) else {
        return Verdict(ok: false, text: "Expected a count like 128K")
      }
      tokens = k * 1024
    } else if lower.hasSuffix("m") {
      guard let m = Double(lower.dropLast()) else {
        return Verdict(ok: false, text: "Expected a count like 1M")
      }
      // splash's parser reads M as a million, not as a mebibyte.
      tokens = m * 1_000_000
    } else {
      guard let n = Double(lower) else {
        return Verdict(ok: false, text: "Expected a count like 128K or 262144")
      }
      tokens = n
    }
    guard tokens >= 4096 else {
      return Verdict(ok: false, text: "Below 4K tokens — no request would fit")
    }
    guard tokens <= 1_048_576 else {
      return Verdict(
        ok: false,
        text: "Above 1048576 — the server's context ceiling; splash refuses it at launch")
    }
    return Verdict(ok: true, text: "Window: " + String(Int(tokens)) + " tokens")
  }

  /// `--expert-memory`, `--ple-memory` and `--sparse-kv-memory`. The verdict
  /// comes from `LaunchArguments.sanitizedStoreSize`, the same function the
  /// launcher uses, so the UI cannot disagree with what gets passed.
  static func storeSize(_ value: String?, allowOff: Bool) -> Verdict? {
    guard let value, !value.isEmpty else { return nil }
    if value.trimmingCharacters(in: .whitespaces).lowercased() == "auto" {
      return Verdict(ok: true, text: "Auto — engine plans the store")
    }
    guard LaunchArguments.sanitizedStoreSize(value, allowOff: allowOff) != nil else {
      return Verdict(ok: false, text: "Expected a size like 12G, or auto")
    }
    return Verdict(ok: true, text: "RAM reserved for the store")
  }

  /// `--expert-memory` left on auto while the running server streams its
  /// experts: auto then hands the arena everything the floors leave, and a
  /// long prompt's history staging can be refused (`capacity_exhausted`).
  /// nil when the row is set, or the experts all fit, or there is no store.
  static func expertAuto(_ value: String?, store: StatusDTO.StreamedExperts?) -> Verdict? {
    let raw = value?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
    guard raw.isEmpty || raw == "auto", let slots = store?.slots, let experts = store?.experts,
      experts > 0, slots < experts
    else { return nil }
    let percent = Int((Double(slots) / Double(experts) * 100).rounded())
    let arena =
      store?.arenaBytes.map { String(format: " in %.0fG", Double($0) / 1_073_741_824) } ?? ""
    return Verdict(
      ok: false,
      text: "Auto holds \(percent)% of experts\(arena) — set a smaller size or raise Max Memory")
  }

  static func diskTier(_ value: String?, autoGiB: Double? = nil) -> Verdict? {
    let value = value ?? "auto"  // nil is what the picker shows as Auto
    guard !value.isEmpty, value != "0", value.lowercased() != "off" else {
      return Verdict(ok: true, text: "Disabled — cached KV pages stay in memory")
    }
    if value.lowercased() == "auto" {
      let now = autoGiB.map { "≈ \(Int($0.rounded())) GiB now · " } ?? ""
      return Verdict(ok: true, text: "Auto \(now)a quarter of free space, up to 32 GiB")
    }
    guard let verdict = memory(value, physical: nil) else { return nil }
    return Verdict(
      ok: verdict.ok,
      text: verdict.ok
        ? verdict.text + " of SSD for cached KV pages"
        : verdict.text + " (disk tier)")
  }

  /// Whether `--persistent-cache` would do anything. One rule, shared with the
  /// spawn path: `auto` (nil) is a live tier, only an explicit `0` is off.
  static func diskTierEnabled(_ value: String?) -> Bool {
    SplashConfig.diskTierIsOn(value)
  }

  /// Port range, and — the part that actually bites — whether anything is
  /// already listening. A port collision is not a config error the server
  /// reports clearly; it is a tray that appears to start and never becomes
  /// ready.
  static func port(_ value: Int, inUse: Bool, running: Bool = false) -> Verdict? {
    guard (1...65535).contains(value) else {
      return Verdict(ok: false, text: "Port must be 1–65535")
    }
    if running {
      return Verdict(ok: true, text: "Active on port \(value)")
    }
    if inUse {
      return Verdict(
        ok: false, text: "Port \(value) is in use by another process")
    }
    return Verdict(ok: true, text: "Port is available")
  }
}

// MARK: - Screenshot hook

/// Card frames the app reports about itself, for `CARD=` cropping in
/// Scripts/screenshot.sh (DESIGN.md § 4 forbids probing layout through AX).
/// Frames are in window coordinates — the title bar offset is already in y —
/// and the file is written only while `card_frames_debug` is set.
enum CardFrames {
  private static var frames: [String: CGRect] = [:]

  /// "Memory & concurrency" → "memory-concurrency".
  static func slug(_ title: String) -> String {
    var slug =
      title.lowercased()
      .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
    if slug.hasSuffix("-") { slug.removeLast() }
    return slug
  }

  static func record(_ slug: String, _ rect: CGRect) {
    frames[slug] = rect
    guard UserDefaults.standard.bool(forKey: "card_frames_debug") else { return }
    var json: [String: [Double]] = [:]
    for (key, r) in frames {
      json[key] = [Double(r.minX), Double(r.minY), Double(r.width), Double(r.height)]
    }
    json["_scale"] = [Double(NSScreen.main?.backingScaleFactor ?? 2)]
    if let data = try? JSONSerialization.data(withJSONObject: json) {
      try? data.write(to: URL(fileURLWithPath: "/tmp/splash-card-frames.json"))
    }
  }
}
