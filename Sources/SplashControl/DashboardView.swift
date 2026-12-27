import Charts
import SplashControlKit
import SwiftUI

// MARK: - Formatting helpers

private func fmt(_ value: Double?, _ format: String, suffix: String = "") -> String {
  guard let value else { return "—" }
  return String(format: format, value) + suffix
}

private func fmtGiB(_ bytes: UInt64?) -> String {
  guard let bytes else { return "—" }
  return String(format: "%.1f", Double(bytes) / 1_073_741_824)
}

private func fmtTok(_ tokens: UInt64?) -> String {
  guard let tokens else { return "—" }
  if tokens >= 1_000_000 {
    return String(format: "%.1fM", Double(tokens) / 1_000_000)
  } else if tokens >= 1_000 {
    return String(format: "%.1fK", Double(tokens) / 1_000)
  }
  return "\(tokens)"
}

/// Token counts read as tokens, not bytes: "3.6M", "737K".
func fmtTokenCount(_ tokens: Int) -> String {
  if tokens >= 1_000_000 {
    return String(format: "%.1fM", Double(tokens) / 1_000_000)
  }
  return String(format: "%.0fK", Double(tokens) / 1_000)
}

/// KV POOL's caption: the pool's fill against the KV capacity the plan
/// budgeted (`memory_plan.budget.kv_capacity_tokens`, splash 1.8+), then what
/// one request costs. At 85 % the pool starts evicting old prefixes, the one
/// thing worth warning about here. A server without the capacity key keeps the
/// old context-cap caption and never warns.
func kvPoolCaption(
  pool: Int?, capacity: Int?, ctxCap: Int?, ctxNative: Int?
) -> (text: String, warning: Bool) {
  func pct(of denominator: Int?) -> Double? {
    guard let pool, let denominator, denominator > 0 else { return nil }
    return Double(pool) / Double(denominator) * 100
  }
  let ctxText = ctxCap.map { String(format: "%.0fK", Double($0) / 1024) } ?? "?"
  // The enforced cap is min(native, memory budget, --max-context), so the
  // fallback says which ceiling bounds it instead of implying the model limit.
  let window =
    ctxNative.flatMap {
      $0 > (ctxCap ?? 0) ? " of \(String(format: "%.0fK", Double($0) / 1024)) window" : nil
    } ?? ""

  if let capacity, let fill = pct(of: capacity) {
    let warning = fill >= 85
    let tail = warning ? "evicting soon" : "\(ctxText) per request"
    return (
      "\(String(format: "%.0f", fill))% of \(fmtTokenCount(capacity)) · \(tail)", warning
    )
  }
  return (
    "\(pct(of: ctxCap).map { String(format: "%.0f", $0) } ?? "-")% of ctx cap · \(ctxText)\(window)",
    false
  )
}

/// One formatter for the scrub readout and the window buttons. Local time, the
/// same zone both log channels are pinned to, so a caret time can be matched
/// against a log line by eye.
enum Stamp {
  static let clock: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(identifier: "Europe/Berlin")
    f.dateFormat = "HH:mm:ss"
    return f
  }()
}

// MARK: - Hero panels

private struct HeroPanel: View {
  @Environment(\.uiScale) private var uiScale
  private var f: ScaledFont { ScaledFont(s: uiScale) }
  let title: String
  let value: String
  let unit: String
  let accent: Color
  let caption: String
  /// Optional status icon, top-right of the title row (e.g. power ⚡, pressure ⚠).
  var icon: (() -> AnyView)? = nil

  /// Base 108 pt panel height, grown with the zoom step so the 40 pt value
  /// never clips. Chrome stays system-sized; only the panel box follows text.
  private var heroHeight: CGFloat { 108 * uiScale }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 4) {
        Text(title.uppercased())
          .font(f(.caption2, .semibold))
          .foregroundStyle(.secondary)
        Spacer(minLength: 4)
        if let icon { icon() }
      }
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Text(value)
          .font(f(size: 40, weight: .bold, design: .rounded))
          .monospacedDigit()
          .lineLimit(1)
          .minimumScaleFactor(0.3)
          .foregroundStyle(accent)
        Text(unit)
          .font(f(.title3, .medium))
          .foregroundStyle(.secondary)
      }
      Text(caption)
        .font(f(.caption))
        .foregroundStyle(.tertiary)
        .lineLimit(1)
    }
    // The 40 pt hero value scales with the zoom step, so the panel height
    // scales with it — a fixed 108 would clip the value at 175–200 %.
    .frame(maxWidth: .infinity, minHeight: heroHeight, maxHeight: heroHeight, alignment: .leading)
    .padding()
    .background(.surfaceCard, in: RoundedRectangle(cornerRadius: 12))
    .overlay(
      RoundedRectangle(cornerRadius: 12)
        .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
    )
  }
}

// MARK: - Small stat tiles

private struct Tile: View {
  @Environment(\.uiScale) private var uiScale
  private var f: ScaledFont { ScaledFont(s: uiScale) }
  let title: String
  var info: String? = nil
  let value: String
  var warning: Bool = false
  var caption: String? = nil
  /// Orange caption instead of the tertiary grey: the figure under the value
  /// is the warning, the value itself stays neutral like every other tile.
  var captionWarning: Bool = false
  /// When set, a warning icon appears top-right of the title with this as tooltip.
  var alert: String? = nil
  var alertColor: Color = .orange
  /// Optional action control, top-right of the title row after any alert icon
  /// (e.g. the SSD tier's cache reset). Rigid like the alert: it must never
  /// flex or the title's Spacer math shifts.
  var action: (() -> AnyView)? = nil

  /// The caption's ink: tertiary grey, or orange when the figure below the
  /// value is the warning. A Color pair, because `.tertiary` on a ShapeStyle
  /// is the hierarchical level and the compiler cannot pick it here.
  private var captionInk: Color { captionWarning ? .orange : Color(.tertiaryLabelColor) }

  var body: some View {
    // Exactly three rows on every tile; the caption row always exists
    // (blank when unused), truncates with ellipsis, full text on hover.
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 4) {
        Text(title.uppercased())
          .font(f(.caption2, .semibold))
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .truncationMode(.tail)
          .help(info ?? "")
        if let info {
          Image(systemName: "info.circle")
            .font(f(.caption2))
            .foregroundStyle(.secondary)
            .accessibilityLabel(info)
            .help(info)
        }
        Spacer(minLength: 4)
        if let alert {
          Image(systemName: "exclamationmark.triangle.fill")
            .font(f(.caption2))
            .foregroundStyle(alertColor)
            .help(alert)
        }
        if let action { action() }
      }
      Text(value)
        .font(f(.body, .semibold))
        .monospacedDigit()
        .foregroundStyle(warning ? .orange : .primary)
        .lineLimit(1)
        .truncationMode(.tail)
      Text(caption ?? " ")
        .font(f(.caption2))
        .foregroundStyle(captionInk)
        .lineLimit(1)
        .truncationMode(.tail)
        .help(caption ?? "")
    }
    .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
    .padding(10)
    .background(
      RoundedRectangle(cornerRadius: 8)
        .fill(Color.primary.opacity(0.04))
    )
    .overlay(
      RoundedRectangle(cornerRadius: 8)
        .stroke(Color.primary.opacity(0.05), lineWidth: 0.5)
    )
  }
}

// MARK: - Dashboard Navigation

final class DashboardNavigation: ObservableObject {
  @Published var selectedTab: Int

  init(selectedTab: Int = DashboardView.initialTab) {
    self.selectedTab = selectedTab
  }
}

// MARK: - Dashboard

struct DashboardView: View {
  // NOT `@Environment(\.uiScale)`: the `.environment` injection in `body`
  // reaches child views only — this view's own environment reads always see
  // the 1.0 default at the hosting root. The step therefore comes from the
  // observed config directly; `config` is `@ObservedObject`, so a zoom pick
  // re-renders this view at the new factor. Children keep the environment.
  private var uiScale: CGFloat { CGFloat(config.config.dashboardScaleFactor) }
  private var f: ScaledFont { ScaledFont(s: uiScale) }
  /// Read here on the root view, not inside the toolbar: a ToolbarItem's own
  /// environment does not reliably reach its content (the `uiScale` trap
  /// above), so the `.sharedBackgroundVisibility` branch in `.toolbar` below
  /// captures this value instead of reading the environment there.
  @Environment(\.colorScheme) private var colorScheme
  /// Tag the dashboard opens on. Named because `AppDelegate.showDashboard`
  /// sizes the window from it: the window has to be at the right height before
  /// the view's `onAppear` could report anything, and by then the view has
  /// already appeared once (inside `NSWindow(contentViewController:)`).
  /// Debug/screenshot hook: Scripts/screenshot.sh sets `dashboard_tab` in
  /// UserDefaults before reloading the UI.
  static var initialTab: Int {
    UserDefaults.standard.object(forKey: "dashboard_tab") as? Int ?? 0
  }

  @ObservedObject var stats: StatsModel
  @ObservedObject var process: SplashProcess
  @ObservedObject var config: ConfigStore
  @ObservedObject var modelStats: ModelStats
  @ObservedObject var bench: BenchmarkEngine
  @ObservedObject var coding: CodingBenchEngine
  @ObservedObject var navigation: DashboardNavigation
  @ObservedObject var callers: CallerMonitor
  /// The Ask panel's state, owned by the app: one object for the life of the
  /// window, so a tab switch never clears the question, answer or explanation.
  @ObservedObject var ask: AskPanelModel
  /// The single door that opens and closes the panel and moves the window with
  /// it (`AppDelegate.toggleAskPanel`).
  let toggleAsk: () -> Void
  /// The scrub instant shared by every chart in the Live tab.
  @State private var hoverDate: Date?
  /// The Live tab's model-switch banner state (MCPBanner.swift): the shared
  /// instance the app's switch runner drives, so an agent's `load_model`
  /// reaches this window; the buttons below act on the same runner.
  @StateObject private var mcpBanner = MCPBannerModel.shared
  /// True for a beat after a clipboard write, so the buttons confirm.
  @State private var copiedWhat: String?
  @State private var confirmRestart = false
  @State private var confirmSSDCacheReset = false
  @State private var isPurging = false
  private let client = SplashClient()

  init(
    stats: StatsModel, process: SplashProcess, config: ConfigStore,
    modelStats: ModelStats, bench: BenchmarkEngine, coding: CodingBenchEngine,
    navigation: DashboardNavigation = DashboardNavigation(), callers: CallerMonitor,
    ask: AskPanelModel, toggleAsk: @escaping () -> Void
  ) {
    self.stats = stats
    self.process = process
    self.config = config
    self.modelStats = modelStats
    self.bench = bench
    self.coding = coding
    self.navigation = navigation
    self.callers = callers
    self.ask = ask
    self.toggleAsk = toggleAsk
  }

  /// Coding bench "Fresh server": wipe the SSD prefix cache, restart the
  /// server, and wait for it to answer again before Harbor starts. True when
  /// the server is running; false on the 600 s timeout or a refusal.
  /// `adapter` replaces the everyday LoRA for this run only (nil = none);
  /// the override lives on the process, and AppDelegate clears it and
  /// restarts the server once the run ends.
  @MainActor
  private func prepareFreshServer(_ adapter: String?) async -> Bool {
    let serving = stats.latest?.instance?.model
    // resetDiskCache refuses (and restarts nothing) on a model mismatch; a run
    // must not then proceed against the warm server as if it were fresh.
    if let serving, serving != config.config.model { return false }
    process.benchLoRAOverrideActive = true
    process.benchLoRAOverride = adapter
    await process.resetDiskCache(serving: serving)
    for _ in 0..<600 {
      // `.running` follows /health; the model may still be loading until ready.
      if process.state == .running, stats.latest?.ready == true { return true }
      try? await Task.sleep(for: .seconds(1))
    }
    // The run never started: hand the server back its normal config now.
    process.benchLoRAOverrideActive = false
    process.benchLoRAOverride = nil
    return false
  }

  /// Width the display actually gives the window. Read here, not from the
  /// window: a SwiftUI view has no handle on the frame it is hosted in.
  private var visibleWidth: CGFloat {
    NSScreen.main?.visibleFrame.width ?? 1512
  }

  /// The narrowest the tab may get while the panel sits beside it.
  private var tabMinWidth: CGFloat {
    CGFloat(
      AskPanelLayout.tabMinWidth(
        open: ask.isOpen, scale: Double(uiScale), visibleWidth: Double(visibleWidth)))
  }

  var body: some View {
    HStack(spacing: 0) {
      VStack(spacing: 0) {
        // Each branch builds its view only when selected, so the Logs tab's
        // 2 s refresh stops the moment you switch away.
        switch navigation.selectedTab {
        case 0: live
        case 1: metrics
        case 2:
          StatsView(
            stats: modelStats, bench: bench, config: config, coding: coding,
            prepareFreshServer: prepareFreshServer)
        case 3: LogsView()
        case 4: SettingsView(config: config, process: process, stats: stats, onClose: nil)
        case 5: InfoView(config: config, process: process, stats: stats)
        case 6: ClientsView(monitor: callers, config: config)
        default: InfoView(config: config, process: process, stats: stats)
        }
      }
      // The floor for *every* tab, pinned on the tab column rather than on each
      // branch: LogsView has no intrinsic height (its content is a scroll view
      // over a list that is briefly empty while the next channel is read), so on
      // the switch the hosting controller recomputed the fitting size from the
      // header + footer alone and shrank the window to ~150 pt, leaving three log
      // rows. One pin here covers all seven tabs.
      //
      // 380, not 560: the window no longer stays at full screen height, so the
      // floor only has to clear the shortest tab (`AppDelegate.tabHeights`).
      // Below this the hosting controller would refuse to shrink further.
      // `maxWidth: .infinity` is what gives the tab the space the window has
      // left after the panel; `minWidth` is the point where the panel starts
      // eating the tab instead of the window.
      .frame(minWidth: tabMinWidth, maxWidth: .infinity, minHeight: 380)
      if ask.isOpen {
        // The rule between tab and panel is an overlay, not a member of the
        // HStack: a column of its own would take layout space the panel's
        // 320 pt frame does not account for. The inner HStack makes it vertical.
        AskPanelHost(model: ask, process: process, stats: stats, onClose: toggleAsk)
          .overlay(alignment: .leading) { HStack(spacing: 0) { Divider() } }
      }
    }
    // Weg B: the tray Zoom step scales typography and icons only. Injected
    // here (not per tab) so every child `ScaledFont` reads the same step,
    // and the window geometry, grids and native chrome stay exactly as at
    // 100 %. `config` is an @ObservedObject, so a zoom pick re-renders the
    // whole tree at the new size — re-rasterised text, sharp at every step.
    .environment(\.uiScale, CGFloat(config.config.dashboardScaleFactor))
    .frame(minWidth: 760, minHeight: 380)
    // Per-tab height. Logs keeps its fixed table height; every other tab
    // applies its measured content height (ContentHeightKey), which
    // refires on sub-tab switches and model-count changes, so the window
    // follows the content. A report is applied only to the tab that
    // measured it: one landing after a fast tab switch shrank the new
    // tab to the old tab's height and cut its header.
    // There is deliberately no `onAppear` here: the view has already
    // appeared by the time AppDelegate can name this window, so the
    // opening height is set from `showDashboard` instead.
    .onChange(of: navigation.selectedTab) { _, new in
      if new == 3 { resizeDashboard(new) }
    }
    .onPreferenceChange(ContentHeightKey.self) { report in
      // "-cards" is SettingsView's inner report; it republishes cards + bars.
      guard let report, !report.source.hasSuffix("-cards") else { return }
      let source = report.source
      let owner: Int? = {
        if source.hasPrefix("live") { return 0 }
        if source.hasPrefix("metrics") { return 1 }
        if source.hasPrefix("stats") { return 2 }
        if source.hasPrefix("settings") { return 4 }
        if source.hasPrefix("info") { return 5 }
        if source.hasPrefix("clients") { return 6 }
        return nil
      }()
      guard owner == navigation.selectedTab else {
        SplashLog.shared.log(
          "content-report dropped stale source=\(report.source) tab=\(navigation.selectedTab)")
        return
      }
      resizeToContent(report.height)
    }
    // (was: .toolbar(.visible, for: .windowToolbar) — AppKit then forces the
    // titlebar-title "Splash" into the bar and lays the principal item out
    // right of it: the pill sat ~90 pt right of center at 100 % width.)
    .toolbar {
      ToolbarItem(placement: .principal) {
        // 600, not 530: seven segments need room for "Statistics" and
        // "Settings" without truncation. Clients uses index 6 but is shown
        // after Logs, so every existing tab index keeps its old value.
        FixedSegmented(
          width: 600,
          titles: ["Live", "Metrics", "Statistics", "Logs", "Clients", "Settings", "Info"],
          values: [0, 1, 2, 3, 6, 4, 5], selection: $navigation.selectedTab,
          scale: uiScale, bold: true, selectedBezel: true,
          identifiers: [
            "main.tab.live", "main.tab.metrics", "main.tab.statistics", "main.tab.logs",
            "main.tab.clients", "main.tab.settings", "main.tab.info",
          ]
        )
        // Dark mode drops the system glass (see `.sharedBackgroundVisibility`
        // below) and draws the pill itself: `surface-card` navy fill with a
        // hairline stroke. Both colours are `.clear` in light, so light keeps
        // exactly the system look it has today.
        .background(Capsule().fill(Color(nsColor: Surfaces.pillBackground)))
        .overlay(Capsule().strokeBorder(Color(nsColor: Surfaces.pillHairline), lineWidth: 1))
        // The pill rides the zoom step like every other control. `scale:` is
        // passed explicitly rather than left to `.environment(\\.uiScale)`:
        // a ToolbarItem's environment does not reliably reach the
        // representable's own environment reads - that partial leak once let
        // the font grow without the width and truncated "Statistics". With
        // the step explicit, font and pinned width always scale together,
        // and the window grows with the pill (600·step fits inside 880·step).
        // `.id`: the toolbar caches the principal item's fitting size. An
        // in-place width change re-measures the NSView but not the toolbar
        // slot - stepping down left the pill holding the previous step's
        // width until a click dirtied the bar. Re-creating on a step change
        // runs makeNSView at the new font and forces a toolbar re-measure,
        // same as the level filter. Selection lives in `navigation`.
        .fixedSize()
        .id(uiScale)
      }
      // macOS 26 (API: `ToolbarContent.sharedBackgroundVisibility`, macOS
      // 26.0+): dark hides the shared glass background the toolbar gives the
      // item and puts it in its own grouping, so the navy Capsule inside is
      // the pill and nothing else paints behind it. Light keeps `.automatic`
      // - the system glass pill around all seven tabs, exactly as before the
      // navy toolbar branch; `.hidden` there stripped the bar of its container
      // and left only the selected segment.
      .sharedBackgroundVisibility(colorScheme == .dark ? .hidden : .automatic)
      // The Ask panel's door at the right end of the bar. `scale:` is explicit
      // for the same reason the pill passes it: a ToolbarItem's environment
      // does not reliably reach the representable's own environment reads.
      ToolbarItem(placement: .primaryAction) {
        AskToolbarButton(isOpen: ask.isOpen, scale: uiScale, action: toggleAsk)
      }
      .sharedBackgroundVisibility(colorScheme == .dark ? .hidden : .automatic)
    }
  }

  /// Ask `AppDelegate` to fit the window to the active tab's height.
  ///
  /// Two things in here are load-bearing, both from the window collapsing to
  /// 432 pt (= the 380 floor below plus the 52 pt toolbar) when switching from
  /// a tab that is already full height:
  ///
  /// - `MainActor.assumeIsolated`, because SwiftUI's `onChange` action is not
  ///   actor-isolated while `AppDelegate` is `@MainActor`, and both already run
  ///   on the main thread — the hop would be a lie about where we are.
  /// - The `async` hop. Read the frame in the same turn as the tab change and
  ///   it is still the *old* tab's correct height, so `resizeDashboard`
  ///   computed a delta of ~0 and returned without doing anything; `LogsView`
  ///   then laid out over a briefly empty list, `contentMinSize` dropped, and
  ///   AppKit clamped the window down to the floor with nothing left to
  ///   correct it. Coming back from a shorter tab masked it, because there the
  ///   delta is real and the explicit `setFrame` lands after the clamp.
  private func resizeDashboard(_ tab: Int) {
    DispatchQueue.main.async {
      MainActor.assumeIsolated {
        (NSApp.delegate as? AppDelegate)?.resizeDashboard(forTab: tab)
      }
    }
  }

  /// Fit the window to measured tab content (see ContentHeightKey). Same
  /// main-thread hop as above, for the same reason.
  private func resizeToContent(_ height: CGFloat) {
    let tab = navigation.selectedTab
    DispatchQueue.main.async {
      MainActor.assumeIsolated {
        (NSApp.delegate as? AppDelegate)?.resizeDashboardToContent(height, tab: tab)
      }
    }
  }

  /// Controls that used to require leaving this window for the menu bar.
  /// Restarting from here is a real action on a real process, so it keeps the
  /// same confirm-if-a-model-swap guard the menu has — one guard, two doors,
  /// rather than a second, lazier one.
  private var actionBar: some View {
    HStack(spacing: 8) {
      Button {
        guard !process.isBusy else { return }
        if case .running = process.state { process.stop() } else { process.start() }
      } label: {
        Label(isRunning ? "Stop" : "Start", systemImage: isRunning ? "stop.fill" : "play.fill")
          .font(f(size: 11))
      }
      .zoomButton()
      .accessibilityIdentifier("live.start-stop")
      .disabled(process.isBusy)
      Button {
        confirmRestart = true
      } label: {
        Label("Restart", systemImage: "arrow.clockwise")
          .font(f(size: 11))
      }
      .zoomButton()
      .disabled(process.isBusy)
      Divider().frame(height: 18 * uiScale)
      Button {
        copy("endpoint", process.endpointURL)
      } label: {
        Label(
          copiedWhat == "endpoint" ? "Copied" : process.endpointURL,
          systemImage: copiedWhat == "endpoint" ? "checkmark" : "link"
        )
        .font(f(size: 11))
        .lineLimit(1)
      }
      .zoomButton()
      .help("Copy the OpenAI-compatible base URL")
      Button {
        copy("curl", process.curlSnippet(serving: stats.latest?.instance?.model))
      } label: {
        Label(
          copiedWhat == "curl" ? "Copied" : "curl",
          systemImage: copiedWhat == "curl" ? "checkmark" : "terminal"
        )
        .font(f(size: 11))
      }
      .zoomButton()
      .help("Copy a runnable chat-completion request")
      Button {
        if let url = URL(string: "http://127.0.0.1:\(config.config.port)/") {
          NSWorkspace.shared.open(url)
        }
      } label: {
        Label("WebUI", systemImage: "safari")
          .font(f(size: 11))
      }
      .zoomButton()
      .disabled(!stats.webUIAvailable)
      .help("Open the server's own web interface")
      Spacer()
    }
    // Vector chrome on the action buttons (set per button, not on the
    // stack — the confirmationDialog below must keep its native style):
    // the bordered bezel AppKit draws is fixed at three system sizes, so it
    // stays stubby next to step-scaled labels. ZoomButtonStyle draws the
    // same shapes in SwiftUI, so they follow the step and stay vector-sharp.
    .confirmationDialog("Hard restart the server?", isPresented: $confirmRestart) {
      Button("Restart") {
        Task { await process.hardRestart(serving: stats.latest?.instance?.model) }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      // Says which model goes away and which arrives, because that is the
      // part with consequences: cached prefixes are dropped and the
      // configured model replaces whatever is serving.
      if let other = StatsModel.modelMismatch(
        configured: config.config.model,
        serving: stats.latest?.instance?.model)
      {
        Text(
          "Restarting stops \(ModelCatalog.displayName(for: other)) and starts "
            + "\(ModelCatalog.displayName(for: config.config.model)). "
            + "Cached prefixes are discarded, so the next request pays a cold prefill.")
      } else {
        Text("Cached prefixes are discarded, so the next request pays a cold prefill.")
      }
      if stats.hasActiveRequests {
        Text("Requests are in flight; restarting will interrupt them.")
          .foregroundStyle(.orange)
      }
    }
  }

  private var isRunning: Bool {
    if case .running = process.state { return true }
    return false
  }

  private func copy(_ what: String, _ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    SplashLog.shared.log("dashboard_copy what=\(what) bytes=\(text.count)")
    copiedWhat = what
    Task {
      try? await Task.sleep(for: .seconds(1.5))
      if copiedWhat == what { copiedWhat = nil }
    }
  }

  private func purgeMemory() {
    guard !isPurging, isRunning else { return }
    isPurging = true
    let port = config.config.port
    Task {
      do {
        _ = try await client.releaseMemory(port: port)
        await MainActor.run {
          isPurging = false
          AskFeed.shared.cacheCleared(lowMemory: false, at: Date())
        }
      } catch {
        await MainActor.run { isPurging = false }
      }
    }
  }

  private var live: some View {
    ScrollView {
      VStack(spacing: 16) {
        if let bannerState = mcpBanner.state {
          MCPBannerView(
            state: bannerState,
            onStop: { AgentSwitchRunner.shared.stop() },
            onUndo: { AgentSwitchRunner.shared.undo() },
            onOpenLog: { navigation.selectedTab = 3 }
          )
        }
        VStack(alignment: .leading, spacing: 10) {
          header
          actionBar
        }

        Divider()

        hero
        grid
        Text(
          "Polling 127.0.0.1:\(String(config.config.port))/status every \(Int(config.config.pollIntervalSec)) s \u{b7} tok/s = sustained \u{b7} batch peak swings with draft acceptance \u{b7} percentiles = engine rolling window"
        )
        .font(f(.caption2))
        .foregroundStyle(.tertiary)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(16)
      .reportContentHeight("live")
    }
    .frame(minWidth: 760)
  }

  private var metrics: some View {
    ScrollView {
      VStack(spacing: 14) {
        metricsHeader

        Divider()

        HeatTilesView(sample: stats.samples.last)

        charts

        HStack(spacing: 6) {
          Image(systemName: "info.circle")
            .foregroundStyle(.tertiary)
          Text(
            "Drag horizontally on any chart to inspect synchronized values across all charts"
          )
          .font(f(.caption2))
          .foregroundStyle(.tertiary)

          if let d = hoverDate {
            Spacer()
            Text("Scrubbing \(Stamp.clock.string(from: d))")
              .font(f(.caption2, nil).monospaced())
              .foregroundStyle(.secondary)
            Button("Clear") { hoverDate = nil }
              .buttonStyle(.link)
              .font(f(.caption2))
          }
        }
        .padding(.top, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(16)
      .reportContentHeight("metrics")
    }
    .frame(minWidth: 760)
  }

  private var metricsHeader: some View {
    let model = stats.latest?.instance?.model ?? config.config.model
    return VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 8) {
        Text("Metrics")
          .font(f(.title3, .semibold))
        statusChip
        Spacer()
        HStack(spacing: 8) {
          Text("Window:")
            .font(f(.subheadline, .medium))
            .foregroundStyle(.secondary)
          FixedSegmented(
            width: 210, titles: ["15 min", "30 min", "1 h"], values: [15, 30, 60],
            selection: $config.config.windowMinutes
          )
          .fixedSize()
        }
      }
      Text("Rolling engine time series \u{b7} \(ModelCatalog.displayName(for: model))")
        .font(f(.caption))
        .foregroundStyle(.secondary)
      metricsOptionChips
    }
  }

  @ViewBuilder
  private var metricsOptionChips: some View {
    let options = RunningOptions(args: process.launchedArgs ?? process.adoptedArgs)
    if process.state == .running, let options {
      MetricsOptionChips(
        chips: options.chips(
          powerName: stats.powerMode.map(PowerMode.name),
          gpuPercent: stats.latest?.gpuShare?.percent),
        gpuHelp: gpuShareHelp(share: Int(options.gpu) ?? config.config.gpuShare),
        adapterHelp: runningAdapterPath)
    }
  }

  /// The five charts, bound to one scrub instant (DESIGN.md § 2.7 order).
  private var charts: some View {
    MetricsCharts(
      samples: stats.samples, markers: stats.markers,
      window: TimeInterval(config.config.windowMinutes * 60),
      contextCap: stats.contextCap,
      hoverDate: $hoverDate
    )
  }

  /// Compact age for a held reading: seconds while that is meaningful, then
  /// minutes. A held hero value that never admits it is minutes old is the
  /// same defect as a stale average.
  private static func ageLabel(_ t: TimeInterval) -> String {
    t < 90 ? "\(max(0, Int(t.rounded())))s ago" : "\(max(1, Int((t / 60).rounded())))m ago"
  }

  private var availableModels: [String] {
    var ids = ModelCatalog.sortedByDisplayName(ModelCatalog.selectable())
    let current = config.config.model
    if !ids.contains(current) {
      ids.insert(current, at: 0)
    }
    return ids
  }

  private func selectModel(_ id: String) {
    if id == config.config.model { return }
    let serving = stats.latest?.instance?.model
    guard confirmModelSwitch(to: id, config: config, stats: stats, serving: serving) else { return }
    config.setModel(id)
  }

  private var modelSelector: some View {
    let currentId = stats.latest?.instance?.model ?? config.config.model
    let shortName = (currentId as NSString).lastPathComponent
    let labelText = modelStatusText(modelName: shortName)

    return Menu {
      Section("Installed Models") {
        ForEach(availableModels, id: \.self) { id in
          Button {
            selectModel(id)
          } label: {
            if id == currentId {
              Label(ModelCatalog.displayName(for: id), systemImage: "checkmark")
            } else {
              Text(ModelCatalog.displayName(for: id))
            }
          }
        }
      }
      Divider()
      Button {
        UserDefaults.standard.set(
          SettingsView.SettingsSubTab.model.rawValue, forKey: SettingsView.subTabDefaultsKey)
        navigation.selectedTab = 4
      } label: {
        Label("Use Model ID…", systemImage: "character.cursor.ibeam")
      }
      Button {
        NSWorkspace.shared.open(ModelCatalog.modelsRoot)
      } label: {
        Label("Reveal Models in Finder", systemImage: "folder")
      }
      Button {
        navigation.selectedTab = 4
      } label: {
        Label("Configure in Settings…", systemImage: "gearshape")
      }
    } label: {
      Text(labelText)
        .font(f(.title3, .semibold))
        .foregroundStyle(.primary)
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.visible)
    .fixedSize()
  }

  private var modelCopyButton: some View {
    let currentId = stats.latest?.instance?.model ?? config.config.model
    let isCopied = copiedWhat == "model"
    return Button {
      copy("model", currentId)
    } label: {
      Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
        .font(f(.caption))
        .foregroundStyle(isCopied ? .green : .secondary)
        .frame(width: 18, height: 18)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(isCopied ? "Copied!" : "Copy model ID: \(currentId)")
  }

  private var header: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        modelSelector
        modelCopyButton
        statusChip
        if process.isBusy {
          ProgressView()
            .controlSize(.small)
            .tint(.orange)
        }
        Spacer()
      }

      // Line 2: every fact except engine status, as neutral labelled chips
      // (DESIGN.md § 2.4 "Live header").
      HeaderChips(
        chips: headerChips,
        gpuHelp: gpuShareHelp,
        heatHelp: thermalHelp,
        adapterHelp: adapterHelp
      )

      // The title above is the *serving* model; the tray starts the
      // *configured* one. When they differ, the next tray-started server
      // will be a different model, so it is rendered on its own line under the model name.
      if let other = StatsModel.modelMismatch(
        configured: config.config.model,
        serving: stats.latest?.instance?.model)
      {
        HStack(spacing: 6) {
          Image(systemName: "exclamationmark.triangle.fill")
            .font(f(.caption2))
          Text(
            "Tray will start \((config.config.model as NSString).lastPathComponent), not \((other as NSString).lastPathComponent)"
          )
          .font(f(.caption))
        }
        .foregroundStyle(.orange)
        .padding(.horizontal, 8 * uiScale)
        .padding(.vertical, 3 * uiScale)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
        .help(
          "The configured model and the serving model differ. A tray-started server will replace the running one."
        )
      }
    }
  }

  /// The `--lora` path of the running server. When neither the launched nor
  /// the adopted command line survived, the saved adapter stands in for it,
  /// so an adopted server never shows a false "after restart" warning.
  private var runningAdapterPath: String? {
    guard let args = process.launchedArgs ?? process.adoptedArgs else {
      return ServerArguments.flagValue("--lora", in: process.launchArgs)
    }
    return ServerArguments.flagValue("--lora", in: args)
  }

  private var savedAdapterPath: String? {
    ServerArguments.flagValue("--lora", in: process.launchArgs)
  }

  private var headerChips: [HeaderChip] {
    HeaderChip.chips(
      isRunning: process.state == .running,
      runningAdapter: runningAdapterPath,
      savedAdapter: savedAdapterPath,
      gpuShare: config.config.gpuShare,
      powerName: stats.powerMode.map(PowerMode.name),
      thermal: stats.latest?.thermalState,
      deviceName: stats.latest?.memoryPlan?.device?.deviceName,
      completed: stats.latest?.requests?.completed,
      timedOut: stats.latest?.requests?.timedOut)
  }

  /// The GPU chip keeps the old pill's help: share, this run's pauses, and
  /// the flag that sets it.
  private var gpuShareHelp: String { gpuShareHelp(share: config.config.gpuShare) }

  /// The Live chip shows the configured share, the Metrics chip the one the
  /// running server was started with, so each help names its own.
  private func gpuShareHelp(share: Int) -> String {
    "GPU share \(share) %"
      + (stats.latest?.gpuShare?.pausedMs.map {
        " · \(String(format: "%.1f", $0 / 1000)) s paused this run"
      } ?? "")
      + " · --gpu-share \(share) (splash 1.8.1+)"
  }

  /// The heat chip keeps the old pill's help.
  private var thermalHelp: String? {
    guard let thermal = stats.latest?.thermalState, !thermal.isEmpty else { return nil }
    return "Thermal state: \(thermal.capitalized). GPU/CPU throttling may occur."
  }

  /// The adapter chip shows the name; its help carries the full path.
  private var adapterHelp: String? {
    process.state == .running ? (runningAdapterPath ?? savedAdapterPath) : savedAdapterPath
  }

  /// Engine status, from `StatsModel.agentStatus`. Falls back to our own
  /// lifecycle while the server is down (there is no `/status` to read).
  private var statusChip: some View {
    let resolved: AgentStatus
    switch process.state {
    case .stopped: resolved = .stopped
    case .starting, .restarting: resolved = .starting
    case .running: resolved = stats.agentStatus ?? .starting
    case .failed: resolved = .error
    }
    let base = chip(resolved.displayName, color(for: resolved.severity))
    if let detail = stats.agentStatusDetail {
      return AnyView(base.help(detail))
    }
    return AnyView(base)
  }

  private func color(for severity: AgentStatus.Severity) -> Color {
    switch severity {
    case .ok: return .green
    case .busy: return .blue
    case .warn: return .orange
    case .bad: return .red
    }
  }

  /// "Qwen 3.6 35B A3B (12m)" — model and uptime only. The status word lives
  /// in `statusChip`, so it is not repeated here.
  private func modelStatusText(modelName: String) -> String {
    guard let duration = process.startupDuration else { return modelName }
    let durationStr =
      duration >= 60
      ? String(format: "%.1fm", duration / 60)
      : String(format: "%.0fs", duration)
    return "\(modelName) (\(durationStr))"
  }

  private func chip(_ text: String, _ color: Color) -> some View {
    Text(text)
      .font(f(.caption, .medium))
      // Padding rides the step: a fixed 8×3 pill around a 2× caption reads
      // as a shrunken badge next to it. The Capsule itself is a SwiftUI
      // shape, so it draws sharp at every step.
      .padding(.horizontal, 8 * uiScale)
      .padding(.vertical, 3 * uiScale)
      .background(color.opacity(0.15), in: Capsule())
      .foregroundStyle(color)
  }

  private var powerColor: Color {
    switch stats.powerMode {
    case 1: return .green  // Efficiency (Low Power)
    case 2: return .orange  // Performance (Amber)
    default: return .blue  // Auto / Standard (Blue)
    }
  }

  /// Accent color for decode throughput and power mode (Auto -> Blue, Performance -> Amber).
  private var decodeColor: Color {
    powerColor
  }

  private var hero: some View {
    HStack(spacing: 14) {
      HeroPanel(
        title: "Decode",
        value: fmt(stats.displayTps, "%.1f"),
        unit: "tok/s",
        accent: decodeColor,
        caption: stats.decodeCaption
      )
      let prefillProg = stats.activePrefillProgress
      HeroPanel(
        title: "Prefill",
        value: fmt(stats.latestPrefillTps, "%.0f"),
        unit: "tok/s",
        accent: .purple,
        // The value is a windowed rate (Δ tokens ÷ Δ wall between polls),
        // held from the last prefill that actually ran. When an active
        // request is prefilling, show live token progress.
        caption: prefillProg.map {
          "prefilling \(fmtTok($0.processed)) / \(fmtTok($0.total)) (\($0.percentText))"
        }
          ?? (stats.latestPrefillTpsAge.map { "last prefill \(Self.ageLabel($0))" }
            ?? "no prefill measured yet"),
        icon: prefillProg != nil
          ? {
            AnyView(
              ProgressView(value: prefillProg!.fraction)
                .progressViewStyle(.linear)
                .frame(width: 44)
                .tint(.purple)
            )
          } : nil
      )
      memoryHero
      let cache = stats.latest?.cache
      let hitRate = cache?.hitRate.map { $0 * 100 }
      HeroPanel(
        title: "Cache hit rate",
        value: fmt(hitRate, "%.1f"),
        unit: "%",
        accent: (hitRate ?? 0) >= 80 ? .mint : .teal,
        caption: cache.map { "\($0.hits ?? 0) hits · \(fmtTok($0.reusedTokens)) reused" }
          ?? "prefix & state reuse"
      )
    }
  }

  private var memoryHero: some View {
    let released = stats.weightsReleased
    let g = stats.latest?.memoryActual?.currentBytes.map { Double($0) / 1_073_741_824 }
    let budget = stats.latest?.memoryGovernor?.limitBytes.map { Double($0) / 1_073_741_824 }
    // A released engine is not a small engine. Reporting the percentage
    // anyway is how "1.2 GiB · 2% of 51 GiB budget" happened: true of the
    // bytes resident, false as a statement about the model.
    let pct = released ? nil : g.flatMap { x in budget.flatMap { b in b > 0 ? x / b * 100 : nil } }
    let pm = stats.latest?.memoryPressure
    // The hero is pressure's prominent home: the Decode & request tile became
    // the Neural Engine tile (issue #3), so the state reads here now. nil =
    // pre-1.3.0 or unanswered: keep the old text, never a fake "ok".
    let pressureText = pm.map { "· pressure \($0)" } ?? "budget · Metal"
    let accent: Color
    if pm == "critical" {
      accent = .red
    } else if let p = pct, p >= 95 {
      accent = .red
    } else if let p = pct, p >= 85 {
      accent = .orange
    } else {
      accent = .teal
    }
    var icon: (() -> AnyView)? = nil
    if pm == "critical" || pm == "warning" {
      icon = {
        AnyView(
          Image(systemName: "exclamationmark.triangle.fill")
            .font(f(.caption))
            .foregroundStyle(pm == "critical" ? Color.red : Color.orange)
            .help(
              pm == "critical"
                ? "Engine is at its --max-memory budget — expect evictions; sustained critical risks an OOM kill. Close other apps or raise --max-memory."
                : "Engine is approaching its --max-memory budget — file cache and KV pages may be evicted or lazily unmapped."
            )
        )
      }
    }
    return HeroPanel(
      title: "Memory",
      value: g.map { String(format: "%.1f", $0) } ?? "-",
      unit: "GiB",
      accent: accent,
      caption: released
        ? "weights released · on demand"
        : "\(pct.map { String(format: "%.0f", $0) } ?? "-")% of \(budget.map { String(format: "%.0f", $0) } ?? "-") GiB \(pressureText)",
      icon: icon
    )
  }

  private var grid: some View {
    let s = stats.latest
    // Four columns: the four groups (Cache, Engine, Host, Decode) form four
    // equal cards side-by-side in a balanced row, leaving no orphaned cards.
    let cols = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)
    let kv = kvPoolCaption(
      pool: stats.kvPoolTokens, capacity: stats.kvCapacityTokens,
      ctxCap: stats.contextCap, ctxNative: stats.contextNative)
    return LazyVGrid(columns: cols, spacing: 14) {
      tileGroup("Cache & KV pool") {
        Tile(
          title: "KV pool",
          info:
            "Conversation tokens held in memory, ready to use at once. The limit is what fits in the memory budget; one request can use at most its context window.",
          value: stats.kvPoolTokens.map { String(format: "%.1fK", Double($0) / 1000) } ?? "—",
          caption: kv.text,
          captionWarning: kv.warning)
        // KV CACHE was removed here. It was not a second fact but a
        // decomposition of MEMORY IN USE: fixed runtime 18.00 + KV 3.81
        // + state 10.19 = 32.00 GiB, exactly the card it duplicated.
        // KV is bounded by the context cap, and that bound is already on
        // screen as a percentage in KV POOL, so the byte figure carried
        // no threshold to act on. State is bounded by nothing, so FILE
        // CACHE below stays: it is the only view of an unbounded number.
        // The DTO mapping is kept and still tested - this is a display
        // decision, not a schema one.
        Tile(
          title: "State cache",
          info:
            "Saved points in conversations that the model can continue from, held in memory. Evicted: points removed from memory to make room.",
          value: fmt(s?.state?.residentBytes.map { Double($0) / 1_073_741_824 }, "%.1f") + " GiB",
          caption: "\(s?.state?.evictions.map(String.init) ?? "0") evicted")
        Tile(
          title: "Tokens reused",
          info:
            "Prompt tokens taken from the cache instead of computed again since the server started. Higher is better. SSD: how many of them came from the SSD cache.",
          value: s?.cache?.reusedTokens.map { fmtTok($0) + " tok" } ?? "—",
          caption: s?.cache.map { c in
            var parts = [
              c.tokenHitRate.map { String(format: "%.1f%% prompt", $0 * 100) }
                ?? "\(c.hits ?? 0) prefix hits"
            ]
            if let disk = c.reusedDiskTokens, disk > 0 {
              parts.append("\(fmtTok(disk)) SSD")
            }
            return parts.joined(separator: " · ")
          } ?? "prompt tokens saved")
        // The SSD tier. `used_bytes` is the tier's whole quota use — the
        // quota is shared by states and KV, so it already includes the KV
        // that `kv_bytes` reports; summing the two is how this tile read
        // 132.7% of a 16 GiB quota the server never exceeded. Saturation
        // needs the quota as the denominator, and the refusals are what
        // say whether it is idle or full.
        //
        // The reset action is only offered while the tier is actually
        // enabled: a disabled tier has no files to wipe.
        let ssdReset: (() -> AnyView)? =
          (s?.disk?.capacityBytes ?? 0) > 0
          ? {
            AnyView(
              GhostIconButton(
                symbol: "arrow.counterclockwise", font: f,
                help: "Reset the SSD cache: delete the on-disk tier and restart the server",
                disabled: process.isBusy
              ) {
                confirmSSDCacheReset = true
              }
              .confirmationDialog("Reset the SSD cache?", isPresented: $confirmSSDCacheReset) {
                Button("Reset", role: .destructive) {
                  Task { await process.resetDiskCache(serving: stats.latest?.instance?.model) }
                }
                Button("Cancel", role: .cancel) {}
              } message: {
                Text(
                  "Deletes the on-disk SSD cache and restarts the server. "
                    + "Warm conversation prefixes are dropped, so the next "
                    + "long-context request prefills from scratch.")
              }
            )
          }
          : nil
        Tile(
          title: "SSD cache",
          info:
            "Processed conversation text kept on the SSD, so it can be loaded instead of computed again. Full is normal: the least useful data is deleted to make room. Refused: data that was not saved because nothing could be deleted. It may need computing again later.",
          value: s?.disk.map { d in
            fmtGiB(d.usedBytes ?? 0) + " / " + fmtGiB(d.capacityBytes) + " GiB"
          } ?? "—",
          warning: s?.disk?.isWarning ?? false,
          caption: s?.disk.map { d in
            if let off = d.offReason, !off.isEmpty { return "off: \(off)" }
            let sat =
              d.saturation.map {
                $0 >= 0.99
                  ? "Full, replacing old data" : String(format: "%.1f%% used", $0 * 100)
              } ?? "—"
            let refused =
              (d.kvDemotionsRefused ?? 0) > 0
              ? " · \(d.kvDemotionsRefused!) refused" : ""
            return sat + refused
          } ?? "no disk tier reported",
          action: ssdReset)
      }
      tileGroup("Engine memory") {
        // Memory release is a maintenance action on the weights tile, not a
        // restart: the server stays up and the prefix cache is preserved.
        // Same ghost icon as the SSD tier reset, without its confirmation —
        // this action is reversible by the next request (weights restore).
        let weightRelease: (() -> AnyView)? =
          isRunning
          ? {
            AnyView(
              GhostIconButton(
                symbol: "arrow.counterclockwise", font: f,
                help:
                  "Free model memory: unwire weights from RAM without restarting. "
                  + "Prefix cache is kept; the next prompt restores weights.",
                disabled: stats.weightsReleased || isPurging || process.isBusy
              ) {
                purgeMemory()
              }
            )
          }
          : nil
        Tile(
          title: "Model weights",
          value: fmtGiB(s?.memoryPlan?.model?.memory?.totalWeightsBytes) + " GiB",
          caption: stats.weightsReleased
            ? "weights released · prefix cache kept"
            : "target+draft+vision, fixed",
          action: weightRelease)
        Tile(
          title: "KV cache",
          value: fmtGiB(s?.kv?.residentBackingBytes) + " GiB",
          caption: s?.kv?.pagesResident.map { "\($0) allocated pages" } ?? "GPU allocation")
        let budget = s?.memoryGovernor?.limitBytes
        Tile(
          title: "Engine budget",
          value: fmtGiB(budget) + " GiB",
          warning: (s?.memoryGovernor?.growthAllowed ?? true) == false,
          caption: s.flatMap { st -> String? in
            guard let b = st.memoryActual?.currentBytes,
              let l = st.memoryGovernor?.limitBytes, l > 0
            else { return nil }
            // Same rule as the hero: never express a released
            // engine's byte count as a share of the budget.
            if stats.weightsReleased { return "weights released · on demand" }
            return String(
              format: "%.0f%% used · headroom %@ GiB",
              Double(b) / Double(l) * 100,
              fmtGiB(st.memoryGovernor?.headroomBytes))
          } ?? "--max-memory")
        if let win = s?.kv?.window {
          if let slimBytes = win.slimBytes {
            Tile(
              title: "KV window",
              value: fmtGiB(slimBytes) + " GiB slim",
              warning: (win.refusedStates ?? 0) > 0,
              caption: {
                let slim = win.slimPages ?? 0
                let full = win.fullPages ?? 0
                let trimmed = win.trimmedPages ?? 0
                return "\(trimmed) trimmed · \(slim) slim / \(full) full pages"
              }())
          } else {
            Tile(
              title: "KV window",
              value: win.windowUnits.map { "\($0) units" }
                ?? win.windowPages.map { "\($0) pages" } ?? "—",
              warning: (win.refusedStates ?? 0) > 0,
              caption: {
                var parts = [
                  "\(win.windowPages ?? 0) window",
                  "\(win.pinnedBlocks ?? 0) pinned",
                ]
                if let r = win.refusedStates, r > 0 {
                  parts.append("\(r) refused")
                } else if let u = win.upgrades, u > 0 {
                  parts.append("\(u) upgrades")
                }
                return parts.joined(separator: " · ")
              }())
          }
        } else {
          Tile(
            title: "KV reclaimable",
            value: s?.kv?.reclaimableBytes.map { fmtGiB($0) + " GiB" } ?? "—",
            caption: "KV memory the engine could hand back")
        }
      }
      tileGroup("Host system memory") {
        Tile(
          title: "Physical RAM",
          value: fmtGiB(s?.memoryPlan?.device?.physicalMemoryBytes) + " GiB",
          caption: s?.memoryPlan?.device?.deviceName ?? "—")
        Tile(
          title: "System in use",
          value: fmtGiB(
            s.flatMap { st in
              st.memoryPlan?.device?.physicalMemoryBytes
                .flatMap { p in st.memoryGovernor?.hostAvailableBytes.map { p - $0 } }
            }) + " GiB",
          caption: "physical − host available")
        Tile(
          title: "Host available", value: fmtGiB(s?.memoryGovernor?.hostAvailableBytes) + " GiB",
          caption: "OS free+cache, outside engine")
        Tile(
          title: "Other apps",
          value: fmtGiB(
            s.flatMap { st -> UInt64? in
              guard st.memoryGovernor?.hostMeasurementValid == true,
                let p = st.memoryPlan?.device?.physicalMemoryBytes,
                let o = st.memoryGovernor?.observedResidentBytes,
                let a = st.memoryGovernor?.hostAvailableBytes,
                a <= p, o <= p - a
              else { return nil }
              return p - o - a
            }) + " GiB",
          // A residual, and stated as one: it absorbs whatever splash
          // is not currently holding, so right after a cold start it
          // reads high. That is why it is a tile and not a chart line.
          caption: "residual · overstates when cold")
      }
      tileGroup("Decode & request") {
        Tile(
          title: "Prefill (TTFT)",
          value: fmt(s?.metrics?.ttftMs?.p50.map { $0 / 1000 }, "%.1f") + " s",
          caption:
            "p95 \(fmt(s?.metrics?.ttftMs?.p95.map { $0 / 1000 }, "%.1f")) s · n=\(s?.metrics?.ttftMs?.samples.map(String.init) ?? "-")"
        )
        Tile(
          title: "Stream latency", value: fmt(s?.metrics?.itlMs?.p50, "%.0f") + " ms",
          caption: "p95 \(fmt(s?.metrics?.itlMs?.p95, "%.0f")) ms inter-token")
        Tile(
          title: "Draft acceptance",
          value: fmt(s?.metrics?.draftAcceptanceRate.map { $0 * 100 }, "%.0f", suffix: "%"),
          caption: "spec-decode accepts")
        // Neural Engine FFN split (splash 1.3.0+): state as the value,
        // share + reruns as the caption. Takes the Memory pressure slot —
        // that signal already lives, more prominently, in the Memory hero's
        // accent + caption. `reason` is free text and is never rendered.
        let aneState = s?.aneFfn?.state
        Tile(
          title: "Neural Engine",
          value: aneState ?? "—",
          warning: aneState == "stopped",
          caption: {
            guard let aneState else { return "not reported by this server" }
            if aneState == "off" { return "GPU-only prefill" }
            if aneState == "stopped" { return "split halted · see Logs" }
            let share =
              s?.aneFfn?.share.map { String(format: "share %.0f%%", $0 * 100) } ?? "share —"
            let reruns = s?.aneFfn?.reruns.map { "\($0) reruns" } ?? "— reruns"
            return "\(share) · \(reruns)"
          }(),
          alert: aneState == "stopped"
            ? "The split stopped for the life of the process; it re-engages on the next engine restart. The engine's warning is in Logs."
            : nil)
      }
    }
  }

  /// A labeled card holding its own tiles. Was a caption above a bare grid, so
  /// the groups had no shared boundary and the orphan tile looked like a bug in
  /// the layout rather than in the data.
  private func tileGroup(_ title: String, @ViewBuilder _ tiles: () -> some View) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title.uppercased())
        .font(f(.caption2, .bold))
        .foregroundStyle(.secondary)
      VStack(spacing: 8) { tiles() }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(12)
    .background(.surfaceCard, in: RoundedRectangle(cornerRadius: 12))
    .overlay(
      RoundedRectangle(cornerRadius: 12)
        .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
    )
  }
}
