import AppKit
import Combine
import QuartzCore
import ServiceManagement
import SplashControlKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private let config = ConfigStore()
  private var process: SplashProcess!
  private let client = SplashClient()
  private let stats = StatsModel()
  private let callers = CallerMonitor()
  /// Long-term per-model history, separate from the rolling live window.
  private let modelStats = ModelStats()
  /// Long-running model benchmark; owns the model switch so the tray survives.
  /// Built in launch (not here) because it needs `process`.
  private var bench: BenchmarkEngine!
  /// Coding benchmark (Harbor): independent state machine + persisted history.
  private let codingBench = CodingBenchEngine()
  private var tray: TrayController!
  private var iconObservation: NSKeyValueObservation?

  private let navigation = DashboardNavigation()
  private var dashboardWindow: NSWindow?
  /// The Ask panel's state for the life of the app: a tab switch never touches
  /// it, so the question, its answer and the explanation under it survive the
  /// tab you left.
  private var askModel: AskPanelModel!
  /// Points the window grew when the panel opened, so closing gives back what
  /// opening actually took — on a small screen less than the panel width.
  private var askAddedWidth: CGFloat = 0
  /// Last zoom step applied to the open window's size, so the config sink
  /// re-fits only when the step actually changed (and can scale the current
  /// height by the step ratio).
  private var lastAppliedScale = 1.0
  /// Last Fill Screen state applied to the open window, so a mode toggle —
  /// which leaves `dashboardScale` untouched — still re-applies the frame
  /// through `applyDashboardZoom`'s force path (issue #55).
  private var lastAppliedFullScreen = false
  /// Local key monitor for Cmd +/− (see `installZoomKeyShortcuts`).
  private var zoomKeyMonitor: Any?
  private var pollTask: Task<Void, Never>?
  private let heat = SensorTelemetry.poller()
  private var lastHealthy: Bool?
  private var lastReady: Bool?
  private var lastAutoPurge: Date?
  private var pressureWarningSince: Date?

  /// Navy is the bundle's icon as macOS draws it, in the same size and with the
  /// same edge as every other app. It is set, not left to the Dock, which can
  /// keep an old version's icon in memory after an update. The bright image
  /// brings its own edge and shadow.
  private static func applyAppIcon() {
    let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    let icon =
      dark
      ? NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
      : Bundle.main.path(forResource: "AppIcon-light", ofType: "png").flatMap(
        NSImage.init(contentsOfFile:))
    // macOS hands out a 32 pt icon, which the Dock would scale up.
    icon?.size = NSSize(width: 512, height: 512)
    NSApp.applicationIconImage = icon
  }

  /// Median decode speed of the model actually serving. Keyed on the live
  /// model *and* the spawn settings, the same key StatsModel records under:
  /// one model name can have several rows.
  private func usualSpeed() -> Double? {
    let model = stats.latest?.instance?.model ?? config.config.model
    let row = modelStats.rows.first { $0.key == stats.conditions.withModel(model) }
    return AskFeed.shared.usual(row: row)
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    // Creates the log file; logs launch for diagnosis.
    SplashLog.shared.log(
      "app_launch version=\(SplashLog.version) pid=\(ProcessInfo.processInfo.processIdentifier)")

    // Bright icon in light mode, navy in dark mode. A theme picked in Settings
    // wins, because it sets the app's appearance. Closed, the app shows navy.
    iconObservation = NSApp.observe(\.effectiveAppearance, options: .initial) { _, _ in
      Task { @MainActor in Self.applyAppIcon() }
    }

    // Enforce single instance: multiple copies create duplicate tray icons,
    // double pollers, and clobbered logs. Activate the existing one, quit.
    if let bundleID = Bundle.main.bundleIdentifier {
      let others = NSWorkspace.shared.runningApplications
        .filter {
          $0.bundleIdentifier == bundleID
            && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
        }
      if let existing = others.first {
        SplashLog.shared.log("app_launch duplicate pid=\(existing.processIdentifier) -> quitting")
        existing.activate(options: [])
        NSApp.terminate(nil)
        return
      }
    }
    // Only the primary instance may read or write stats.json: a duplicate
    // that loaded a snapshot and then quit would flush that stale snapshot
    // over whatever the live owner has accumulated since.
    ownsHistory = true
    installEditMenu()
    modelStats.load()  // long-term per-model history survives restarts

    process = SplashProcess(config: config.config)
    // A probe that gets no answer ends the operation inside SplashProcess;
    // tell the user what happened, once.
    process.onBlocked = { [weak self] message in
      self?.showBlocked(message)
    }
    process.onServerEnded = { requested in
      AskFeed.shared.serverEnded(requested: requested, at: Date())
    }
    bench = BenchmarkEngine(config: config, process: process, stats: stats, history: modelStats)

    // The real switch behind an agent's `load_model`: the listener's thread
    // hops here, saving the model restarts the server through the config
    // sink's existing path, and the banner shows the phases.
    AgentSwitchRunner.shared.setModel = { [weak self] model in self?.config.setModel(model) }
    AgentSwitchRunner.shared.serving = { [weak self] in
      MCPTools.statusSnapshot?.model ?? self?.config.config.model
    }
    // The user's own pick always wins: the runner ends without a restore the
    // moment the configured model stops being the requested one.
    AgentSwitchRunner.shared.configured = { [weak self] in self?.config.config.model }
    // The memory check answers for the model the call names, from the latest
    // poll's status and the configured budget — never the serving model's plan.
    // The listener's thread runs it and waits for the answer, so the read of
    // the main-actor state hops there, the way `switchAction` does below; a
    // poll that never answers leaves no claim instead of hanging the listener.
    MCPTools.memoryCheck = { [weak self] model in
      let done = DispatchSemaphore(value: 0)
      nonisolated(unsafe) var fits: Bool?
      Task { @MainActor [weak self] in
        guard let self else {
          done.signal()
          return
        }
        fits = MCPTools.memoryFits(
          requested: model, status: self.stats.latest, maxMemory: self.config.config.maxMemory)
        done.signal()
      }
      return done.wait(timeout: .now() + 5) == .success ? fits : nil
    }
    MCPTools.switchAction = { model in
      Task { @MainActor in AgentSwitchRunner.shared.start(model: model) }
    }

    askModel = AskPanelModel(
      answerQuestion: { question in
        AskFeed.shared.answer(
          question, usual: self.usualSpeed(), now: Date(), timeZone: .current)
      },
      startExplain: { [weak self] question, answer, report in
        guard let self else { return {} }
        // None of the four questions is about the network or a key, and the app
        // does not always know either, so both stay unknown in the prompt.
        let facts = AskFeed.shared.facts(
          usual: self.usualSpeed(), openToNetwork: nil, hasPassword: nil,
          now: Date(), timeZone: .current)
        let system: String
        do {
          system = try AskPrompt.system(question: question, answer: answer, facts: facts)
        } catch {
          report(.failed(.noAnswer))
          return {}
        }
        let client = self.client
        let port = self.config.config.port
        let apiKey = self.config.config.apiKey
        return AskExplainer.start(
          system: system,
          user: AskPrompt.user(question: question),
          complete: { body in
            try await client.complete(
              port: port, body: body, timeout: AskRequest.timeout, apiKey: apiKey)
          },
          tick: { [weak self] seconds in self?.askModel?.tick(seconds: seconds) },
          report: report
        )
      }
    )

    // The bench Adapter pick is a temporary server override (run-only). Once
    // a run leaves .running — finished, failed or cancelled — drop it and
    // restart the server back to its everyday config.
    codingBench.$phase
      .receive(on: RunLoop.main)
      .sink { [weak self] phase in
        guard let self, let process = self.process else { return }
        if case .running = phase { return }
        // A quitting app (stopForQuit sets .idle) must not start a restart it
        // cannot finish: the server keeps the override until the next restart.
        guard process.benchLoRAOverrideActive, !self.terminating else { return }
        process.benchLoRAOverrideActive = false
        process.benchLoRAOverride = nil
        SplashLog.shared.log("bench_lora_restore")
        let serving = self.stats.latest?.instance?.model
        Task { await process.hardRestart(serving: serving, force: true) }
      }
      .store(in: &cancellables)

    tray = TrayController(
      process: process,
      stats: stats,
      config: config,
      openDashboard: { [weak self] in self?.showDashboard() },
      openSettings: { [weak self] in self?.showSettings() },
      openInfo: { [weak self] in self?.showInfo() },
      requestRestart: { [weak self] in self?.restartUI() },
      requestQuit: { [weak self] in self?.quit() }
    )

    installZoomKeyShortcuts()

    lastModel = config.config.model
    lastRestartedCache = CacheSpawnFlags(config.config)
    config.$config
      .receive(on: RunLoop.main)
      .sink { [weak self] cfg in
        guard let self else { return }
        // Persist here, not in SettingsView: this sink is the single
        // funnel every config change passes through, including the ones
        // Settings never sees. Picking a model from the **tray menu**
        // used to change memory and restart the server while the file on
        // disk kept the old model — the change survived only until the
        // next launch, then silently reverted. Verified 2026-09-30: a
        // tray-menu switch to Bonsai left monitor-config.json untouched
        // from the previous day.
        self.config.save()
        self.process.updateConfig(cfg)
        // The listener follows the saved flag here, at the one funnel every
        // config change passes through: on at launch when the flag is on,
        // stopped when it goes off, without Settings ever being opened.
        MCPController.shared.syncEnabled(config: cfg)
        // The pickers scan the app's own environment, which a GUI launch
        // inherits from launchd — not the `HF_*` lines configured here.
        self.applyHubCacheRoot(cfg)
        let modelChanged = cfg.model != self.lastModel
        if modelChanged {
          let spawnFlags = CacheSpawnFlags(cfg)
          if self.config.deferRestart {
            // A Model pick in Settings is a *pending* change (docs/mockups/
            // restart-bar.html Rules): the restart bar is the only way to apply
            // it. Record the new model so the next pick compares against what is
            // running, and skip the restart. Cache flags are deliberately NOT
            // recorded: a pending cache change stays in the bar until a restart
            // actually spawns it.
            self.config.deferRestart = false
            self.lastModel = cfg.model
          } else {
            self.lastModel = cfg.model
            // A different model needs a fresh engine. A cache spawn-flag change
            // on its own no longer restarts: it is a pending change in the
            // restart bar, applied by the next restart or start.
            switch self.process.state {
            case .running, .starting, .restarting:
              if spawnFlags != self.lastRestartedCache {
                SplashLog.shared.log(
                  "cache_flags_change restart persistent=\(cfg.persistentCache) "
                    + "disk=\(cfg.maxCacheDisk ?? "auto") dir=\(cfg.cacheDir ?? "default")")
              }
              // This spawn is the one that honours the flags: record them as
              // running now.
              self.lastRestartedCache = spawnFlags
              // `serving` so an intentional switch is logged as such;
              // `force: true` because this is the user's explicit choice.
              // A restart is async now (graceful SIGTERM first), so it
              // cannot run inside this synchronous Combine sink.
              let serving = self.stats.latest?.instance?.model
              Task { [weak self] in
                await self?.process.hardRestart(serving: serving, force: true)
              }
            default:
              // Nothing is running to restart; the next spawn reads these flags.
              self.lastRestartedCache = spawnFlags
            }
          }
        }
        self.applyLoginItem(cfg.startOnLogin)
        self.applyTheme(cfg)
        // Fill Screen is a mode, not a step: toggling it does not change
        // `dashboardScaleFactor`, so the change guard in applyDashboardZoom
        // would swallow the frame update. Tell it the mode moved.
        let fillToggled = cfg.dashboardFullScreen != self.lastAppliedFullScreen
        self.lastAppliedFullScreen = cfg.dashboardFullScreen
        self.applyDashboardZoom(cfg.dashboardScaleFactor, force: fillToggled)
        self.restartPolling()
      }
      .store(in: &cancellables)

    applyLoginItem(config.config.startOnLogin)
    applyTheme(config.config)

    // Watch the model directory instead of rescanning it whenever the tray
    // menu opens. Skipped harmlessly when the directory does not exist yet —
    // the catalog keeps a short TTL fallback.
    // Before the first scan: the config sink delivers on the next runloop
    // turn, so the warm scan below would otherwise read the default cache
    // while the server is about to read another volume.
    applyHubCacheRoot(config.config)
    ModelCatalog.startWatching()
    // Models an MLX tool downloaded sit in the Hugging Face cache rather than
    // the models directory; the scan takes about a second, so it runs in the
    // background here instead of on the first menu open.
    ModelCatalog.refreshLocal()

    // Adopt a live listener (or spawn when autoStart) before the first poll, so
    // the config can be synced from that server and no tick sees a stranger.
    let shouldAutoStart = config.config.autoStart
    Task { [weak self] in
      guard let self else { return }
      await self.process.runStartupSequence(autoStart: shouldAutoStart)
      self.syncConfigFromAdoptedServer()
      self.pollTask = Task { [weak self] in
        while !Task.isCancelled {
          let interval = self.map { max(0.5, $0.config.config.pollIntervalSec) } ?? 2
          // Conditions are re-read every tick rather than observed, so a
          // stats row can never be filed under stale settings.
          self?.syncHistoryConditions()
          await self?.pollOnce()

          try? await Task.sleep(for: .seconds(interval))
        }
      }
    }

    // Unobtrusive update check 3 seconds after launch so startup remains
    // instant, then every 6 h: a tray app that only checks at launch never
    // learns about a release until the user restarts it. 6 h is four calls a
    // day, well under the unauthenticated 60/h GitHub API limit.
    Task {
      try? await Task.sleep(for: .seconds(3))
      await UpdateManager.shared.checkForUpdates(silent: true)
      while true {
        try? await Task.sleep(for: .seconds(6 * 3600))
        await UpdateManager.shared.checkForUpdates(silent: true)
      }
    }
  }

  /// Points the sample recorder at the long-term store, using the current
  /// server settings as the comparability key.
  /// A tray app that never sets `mainMenu` has no Edit menu, so ⌘C/⌘V/⌘A have
  /// no key equivalent to match and never reach the focused text view — the
  /// Settings text fields could only be edited through the context menu. The
  /// standard selectors route to whichever responder is first.
  private func installEditMenu() {
    let mainMenu = NSMenu()
    let appItem = NSMenuItem()
    appItem.submenu = NSMenu(title: "Splash Control")
    mainMenu.addItem(appItem)
    let editItem = NSMenuItem()
    let edit = NSMenu(title: "Edit")
    editItem.submenu = edit
    mainMenu.addItem(editItem)
    edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
    redo.keyEquivalentModifierMask = [.command, .shift]
    edit.addItem(.separator())
    edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(
      withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    NSApp.mainMenu = mainMenu
  }

  private func syncHistoryConditions() {
    let c = config.config
    stats.history = modelStats
    stats.conditions = ModelStats.Key.conditions(
      kvFormat: c.kvFormat ?? "", maxContext: c.maxContext ?? "",
      maxMemory: c.maxMemory ?? "", maxCacheDisk: c.maxCacheDisk ?? "")
    stats.fallbackModel = c.model
  }

  private var cancellables = Set<AnyCancellable>()
  private var lastModel: String = ""
  /// Spawn-read cache flags as last *spawned*. Seeded before the sink
  /// subscribes and re-seeded by syncConfigFromAdoptedServer before it
  /// publishes, so launch and adoption never read as a cache change; updated
  /// only when a restart or a start actually runs, so a cache edit stays
  /// pending in the restart bar until something applies it.
  private var lastRestartedCache = CacheSpawnFlags(SplashConfig())
  /// True only for the instance that passed the single-instance check; gates
  /// every stats.json read and write.
  private var ownsHistory = false
  /// User chose "Keep Running" in the quit confirm; set only per quit.
  private var keepServerOnQuit = false
  /// Set once applicationShouldTerminate runs; gates the bench LoRA restore.
  private var terminating = false

  func applicationWillTerminate(_ notification: Notification) {
    pollTask?.cancel()
    askModel?.shutdown()
    // Server stopping happens earlier, in applicationShouldTerminate; only
    // the history flush remains.
    if ownsHistory {
      modelStats.flush()
    }
  }

  /// Every quit reaches here (menu, Cmd-Q, Apple-Event `quit`, logout).
  /// If "stop on quit" is on and not skipped, confirm; if the server is
  /// live and not Keep Running, stop it and WAIT before terminating.
  /// Scripted quit is not blocked: skip the dialog with env
  /// `SPLASH_SKIP_QUIT_CONFIRM=1` or `defaults write` key
  /// `SPLASH_SKIP_QUIT_CONFIRM -bool true`. Server stopping is independent.
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    pollTask?.cancel()
    terminating = true
    askModel?.shutdown()
    // An update relaunch is a UI restart: keep the server and never ask. The
    // swap helper gives up after 30 s, so a pending dialog aborted the update.
    if case .readyToRestart = UpdateManager.shared.state { keepServerOnQuit = true }
    let stoppingBench = codingBench.hasActiveRun
    if let process {
      if config.config.stopOnQuit, !keepServerOnQuit, !Self.skipQuitConfirmation, serverLive {
        askStopServerOnQuit()
      }
      let stoppingServer = config.config.stopOnQuit && !keepServerOnQuit
      guard stoppingBench || stoppingServer else { return .terminateNow }
      Task { @MainActor in
        // A restarted or quit app must not leave an orphaned harbor job: the
        // next instance would spawn a second run alongside it.
        if stoppingBench { await codingBench.stopForQuit() }
        if stoppingServer {
          // No answer from the port check: never terminate over a possibly
          // live server. Try again, or let the user quit anyway.
          while !(await process.stopForQuit()) {
            if Self.skipQuitConfirmation {
              SplashLog.shared.log("quit_no_answer port=\(config.config.port) (scripted)")
              break
            }
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "The server may still be running."
            alert.informativeText =
              "macOS did not answer which program uses port \(config.config.port)."
            alert.addButton(withTitle: "Try Again")
            alert.addButton(withTitle: "Quit Anyway")
            if alert.runModal() == .alertSecondButtonReturn { break }
          }
        }
        NSApp.reply(toApplicationShouldTerminate: true)
      }
      return .terminateLater
    }
    guard stoppingBench else { return .terminateNow }
    Task { @MainActor in
      await codingBench.stopForQuit()
      NSApp.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }

  /// Whether `stopOnQuit` should skip the confirmation dialog. Read live so
  /// `defaults write` before quit is honoured. Off by default.
  private static var skipQuitConfirmation: Bool {
    if ProcessInfo.processInfo.environment["SPLASH_SKIP_QUIT_CONFIRM"] != nil { return true }
    UserDefaults.standard.synchronize()
    return UserDefaults.standard.bool(forKey: "SPLASH_SKIP_QUIT_CONFIRM")
  }

  private var serverLive: Bool {
    switch process.state {
    case .running, .starting, .restarting: return true
    default: return false
    }
  }

  /// Confirm Stop Server & Quit vs Keep Running. Called only when a live
  /// server + stopOnQuit + not skipped. Sets `keepServerOnQuit`.
  private func askStopServerOnQuit() {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = "Stop server on quit?"
    alert.informativeText =
      "The splash server is running. Stopping it will interrupt any in-flight requests. Choose Keep Running to leave it up after Splash Control exits."
    alert.addButton(withTitle: "Stop Server & Quit")
    alert.addButton(withTitle: "Keep Running")
    keepServerOnQuit = alert.runModal() == .alertSecondButtonReturn
  }

  /// One alert for a no-answer block: title = first sentence, text = rest,
  /// OK. Skipped while another modal is up, so two blocks never stack.
  private func showBlocked(_ message: String) {
    guard NSApp.modalWindow == nil else { return }
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    if let dot = message.firstIndex(of: ".") {
      alert.messageText = String(message[...dot])
      alert.informativeText =
        String(message[message.index(after: dot)...]).trimmingCharacters(in: .whitespaces)
    } else {
      alert.messageText = message
    }
    alert.addButton(withTitle: "OK")
    alert.runModal()
  }

  /// Menu-driven quit; all sources funnel through `applicationShouldTerminate`.
  private func quit() { NSApp.terminate(nil) }

  /// The listener's own command line is the truth for what is running, so a
  /// restart must reproduce it: a server started before the app (or one kept
  /// across a UI restart) rewrites the config it was started from.
  /// `lastModel` and `lastRestartedCache` are set BEFORE publishing, or the
  /// config sink below sees a model / cache-flag change and hard-restarts the
  /// server this just adopted.
  private func syncConfigFromAdoptedServer() {
    guard let args = process.adoptedArgs, !args.isEmpty else { return }
    let synced = ServerArguments.configDescribingServer(
      args, base: config.config, lan: SplashProcess.lanIPv4Address())
    guard synced != config.config else { return }
    lastModel = synced.model
    lastRestartedCache = CacheSpawnFlags(synced)
    config.config = synced
    let unknown = ServerArguments.unmappedFlagNames(args).joined(separator: ",")
    SplashLog.shared.log(
      "config_synced_from_server model=\(synced.model) unknown_flags=\(unknown)")
  }

  /// Restart the tray and dashboard but leave the splash server up: keep it
  /// through quit, then open a fresh copy once this pid is gone — the
  /// single-instance guard refuses an overlapping new process.
  private func restartUI() {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/bin/sh")
    task.arguments = [
      "-c",
      "count=0; while kill -0 \"$1\" 2>/dev/null && [ $count -lt 150 ]; do sleep 0.1; count=$((count+1)); done; /usr/bin/open -n \"$2\"",
      "sh",
      String(ProcessInfo.processInfo.processIdentifier),
      Bundle.main.bundleURL.path,
    ]
    do {
      try task.run()
    } catch {
      SplashLog.shared.log("restart_ui_failed error=\(error.localizedDescription)")
      return  // No tray at all is worse than a tray from before the restart.
    }
    keepServerOnQuit = true
    SplashLog.shared.log("restart_ui pid=\(task.processIdentifier)")
    NSApp.terminate(nil)
  }

  // MARK: - Polling

  private func pollOnce() async {
    let port = config.config.port
    // Runs beside the requests below and is ready long before they are.
    let poll = Date()
    heat.start(poll: poll)
    // Port probe lives in published state, refreshed here — never from a
    // view getter, where the fork re-entered SwiftUI evaluation (BUG-17).
    await process.refreshPortListening(port: port)
    // ONE request per tick. This used to be three sequential round trips
    // (`/health`, then `/ready`, then `/status`), which tripled the socket
    // churn, the JSON work and the actor hops for no extra information:
    // a 200 from `/status` is itself proof the server is healthy, and
    // `ready` is a field in the payload. `/health` is kept purely as the
    // fallback for a server that is listening but not yet serving `/status`
    // (503 mid-boot), where the poll still needs to know something is up.
    var status: StatusDTO?
    var healthy: Bool
    do {
      status = try await client.status(port: port)
      healthy = true
    } catch {
      healthy = await client.health(port: port)
    }
    let ready = status?.ready == true
    // Log the first probe and every status change — no per-tick spam.
    if lastHealthy == nil || lastReady == nil || healthy != lastHealthy || ready != lastReady {
      SplashLog.shared.log(
        "endpoints port=\(port) status=\(healthy ? "up" : "down") ready=\(ready ? "up" : "down")")
    }
    lastHealthy = healthy
    lastReady = ready
    process.reconcile(healthy: healthy)
    // The snapshot follows THIS poll: built from this request's status, nil
    // when the server is unhealthy and no status came — never from a value
    // the models kept from an earlier poll or before a stop.
    MCPTools.statusSnapshot =
      healthy
      ? MCPTools.statusSnapshot(status: status, state: process.state)
      : nil
    // The facts for `load_model` follow THIS poll, the same trap the snapshot
    // fixes: never a stored value from an earlier poll. The runner watches the
    // same status for the new model coming up ready (or the 180 s timeout).
    MCPTools.loadModelFacts = MCPTools.LoadModelFacts(
      installed: MCPTools.modelListProvider(),
      serves: status?.instance?.model,
      activeRequests: status?.activeRequests?.count ?? 0,
      switching: AgentSwitchRunner.shared.running,
      fits: MCPTools.memoryFits(
        requested: config.config.model, status: status, maxMemory: config.config.maxMemory))
    AgentSwitchRunner.shared.observe(status: status)
    if dashboardWindow?.isVisible == true, navigation.selectedTab == 6 {
      await callers.refresh(port: port, splashVerified: status != nil)
    }
    let options = RunningOptions(args: process.launchedArgs ?? process.adoptedArgs)
    if status == nil {
      AskFeed.shared.poll(
        status: nil, healthy: healthy, heat: heat.values(poll: poll), options: nil,
        hasRequests: nil, at: poll)
    }
    guard healthy else {
      stats.setWebUIAvailable(false)
      return
    }
    if let status {
      let power = await PowerMode.current()
      stats.ingest(
        status, powerMode: power,
        options: options,
        heat: heat.values(poll: poll) ?? HeatValues())
      AskFeed.shared.poll(
        status: status, healthy: healthy, heat: heat.values(poll: poll), options: options,
        hasRequests: stats.hasActiveRequests, at: poll)
      // Auto-purge is opt-in: freeing the weights costs a reload on the next
      // request, so it only fires when macOS is actually short of RAM and the
      // engine is idle. Critical pressure acts at once; warning only after
      // it has lasted >= 60 s uninterrupted. The 60 s floor stops a repeat
      // on every poll tick.
      let now = Date()
      if AutoPurge.isWarning(status.memoryPressure) {
        pressureWarningSince = pressureWarningSince ?? now
      } else {
        pressureWarningSince = nil
      }
      let sustained = pressureWarningSince.map { Int(now.timeIntervalSince($0)) } ?? 0
      if AutoPurge.shouldPurge(
        enabled: config.config.autoPurgeOnPressure,
        pressure: status.memoryPressure,
        warningSince: pressureWarningSince,
        now: now,
        active: stats.hasActiveRequests,
        released: stats.weightsReleased
      ), lastAutoPurge == nil || now.timeIntervalSince(lastAutoPurge ?? now) >= 60 {
        lastAutoPurge = now
        SplashLog.shared.log(
          "auto_purge pressure=\(status.memoryPressure ?? "unknown") sustained=\(sustained)s")
        Task {
          guard (try? await client.releaseMemory(port: port)) != nil else { return }
          AskFeed.shared.cacheCleared(lowMemory: true, at: Date())
        }
      }
    }
    // WebUI availability derives from our own --no-webui setting; the app
    // only ever talks to /health and /status, never the root route.
    stats.setWebUIAvailable(!config.config.noWebUI)
  }

  private func restartPolling() {
    // The poll loop re-reads config each tick, so port/model changes apply
    // within 2 s without restarting the task.
  }

  /// Mirror the configured Hugging Face cache into the app's own model scan.
  /// A GUI process inherits launchd's environment, so a `HF_HUB_CACHE` /
  /// `HF_HOME` set in Settings reaches `splash serve` but not this process;
  /// without the mirror the pickers list the default cache while the server
  /// serves models from another volume (issue #84).
  private func applyHubCacheRoot(_ cfg: SplashConfig) {
    if let hub = SplashProcess.hubCacheDirectory(cfg.envVars) {
      ModelCatalog.hubRootOverride = URL(fileURLWithPath: hub, isDirectory: true)
    } else {
      ModelCatalog.hubRootOverride = nil
    }
  }

  private func applyLoginItem(_ enabled: Bool) {
    let service = SMAppService.mainApp
    do {
      if enabled {
        if service.status != .enabled { try service.register() }
      } else {
        if service.status == .enabled { try service.unregister() }
      }
    } catch {
      NSLog("SplashControl: login item: \(error)")
    }
  }

  /// Settings → App → Theme: pin the app appearance, nil = follow macOS.
  /// The capture-only `debug_theme_override` key wins while set; the app
  /// reads it, never writes it (tooling writes it for screenshots).
  private func applyTheme(_ cfg: SplashConfig) {
    let override = UserDefaults.standard.string(forKey: "debug_theme_override")
    if let name = ThemeChoice.appearanceName(config: cfg.theme, override: override) {
      NSApp.appearance = NSAppearance(named: name)
    } else {
      NSApp.appearance = nil
    }
  }

  // MARK: - Windows

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    showDashboard()
    return true
  }

  /// Window height per tab, in points, keyed by the same tag the `Picker` uses
  /// (`DashboardView`): 0 Live, 1 Metrics, 2 Statistics, 3 Logs, 4 Settings,
  /// 5 Info, 6 Clients. `resizeDashboard` applies the entry on every switch.
  ///
  /// Typed numbers rather than a measured fit, because nothing here has an
  /// intrinsic height to measure against: every tab body is a `ScrollView` (and
  /// `LogsView` is a scroll view over a list that starts empty), so
  /// `NSHostingController` has nothing to size to. Declaring them in one place
  /// keeps the table honest when a tab's content grows.
  ///
  /// Each value was read off a `Scripts/screenshot.sh` capture on 2026-10-03:
  /// Live is 760 because that is the smallest height showing its last tile row
  /// plus the footer. Logs is capped at the Live height (740) instead: long
  /// logs scroll inside the console, so height buys nothing there. Settings
  /// and Statistics ask for more than any screen here allows and get
  /// clamped, because their content grows with the field count and the
  /// model count — height buys content there. Metrics deliberately stays at 780: its four charts are fixed
  /// height, so every extra point would be void instead (780 leaves ~135 pt
  /// below the last chart, and 590 clipped them once data arrived). Asking for
  /// less than a tab's content is not honoured anyway: AppKit clamps to
  /// `contentMinSize`, so an under-request lands on the content height instead
  /// (Info asked for 470 and opened at 544; 545 is snug).
  /// Last frame height each tab was fitted to. The table below is only the
  /// first-open guess: a re-shown window must come back at the height its
  /// content measured, because an unchanged measurement produces no new
  /// content report and nothing would refit it.
  private var fittedHeights: [Int: CGFloat] = [:]

  private static let tabHeights: [Int: CGFloat] = [
    0: 760,  // Live
    1: 780,  // Metrics
    2: 880,  // Statistics — a list that grows with the model count
    3: 740,  // Logs — capped at the Live height; long logs scroll inside
    4: 540,  // Settings — compact 7-tab layout; content height refits after
    5: 545,  // Info — the snug About panel
    6: 520,  // Clients — opening fallback; content height refits after
  ]

  /// Resize the dashboard to the active tab's height, pinned by the top edge so
  /// only the bottom edge moves and the segmented control never jumps.
  ///
  /// Called once from `showDashboard` (unanimated, so the window opens at the
  /// right tab's height rather than visibly growing into it) and then from
  /// `DashboardView` on every tab switch.
  ///
  /// Only Logs still resolves through this table. Every other tab reports
  /// its measured content height (see ContentHeightKey) and lands in
  /// `resizeDashboardToContent`; the entries below are its opening
  /// fallback until the first report arrives, a frame later.
  ///
  func resizeDashboard(forTab tab: Int, animate: Bool = true) {
    guard let window = dashboardWindow,
      let visible = (window.screen ?? NSScreen.main)?.visibleFrame
    else { return }
    // The last measured height wins; the table is the first-open guess, and
    // the zoom step multiplies it: the same ratio measured in pt grows with
    // the typography.
    let s = CGFloat(config.config.dashboardScaleFactor)
    let height = min(
      max(fittedHeights[tab] ?? 0, (Self.tabHeights[tab] ?? 740) * s), visible.height - 16)
    applyDashboardHeight(height, animate: animate)
  }

  /// Fit the window to measured tab content (min/max below). The chrome
  /// (toolbar + titlebar) is read off the live window, not a constant, so it
  /// survives toolbar changes. Reports arrive continuously, so sub-tab
  /// switches and model-count changes resize with no extra calls.
  ///
  /// Floor is the 380 pt container floor plus the 52 pt toolbar: below that
  /// AppKit would clamp to `contentMinSize` anyway. No tab ScrollView may
  /// declare its own taller minHeight — a 560 floor under a shorter report
  /// compressed the ScrollView until content slid under the toolbar.
  ///
  ///
  /// The zoom step scales typography *inside* the content, so reports
  /// already carry it — no step multiplication here. The floor is the fixed
  /// view-level 380 pt plus chrome; ceiling is the screen.
  func resizeDashboardToContent(
    _ contentHeight: CGFloat, tab: Int, animate: Bool = true
  ) {
    guard let window = dashboardWindow,
      let contentView = window.contentView,
      let visible = (window.screen ?? NSScreen.main)?.visibleFrame
    else { return }
    let chrome = max(0, window.frame.height - contentView.frame.height)
    let height = min(max(contentHeight + chrome, 432), visible.height - 16)
    fittedHeights[tab] = height
    SplashLog.shared.log(
      "resize content=\(Int(contentHeight)) chrome=\(Int(chrome)) -> frame=\(Int(height)) (was \(Int(window.frame.height)))"
    )
    applyDashboardHeight(height, animate: animate)
  }

  private func applyDashboardHeight(_ height: CGFloat, animate: Bool) {
    guard let window = dashboardWindow else { return }
    // Fill Screen owns the frame: skip the whole content-driven refit, or the
    // next tab switch would shrink the filled window back to its content.
    guard !config.config.dashboardFullScreen else { return }
    let delta = height - window.frame.height
    guard abs(delta) > 0.5 else { return }
    var frame = window.frame
    frame.origin.y -= delta
    frame.size.height = height
    if animate {
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0.22
        context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        window.animator().setFrame(frame, display: true)
      }
    } else {
      window.setFrame(frame, display: true)
    }
  }

  /// Size and place a window from the visible frame of the screen it opens on.
  ///
  /// Fixed content sizes are wrong on every machine that is not the one the
  /// number was typed on: too tall on a laptop, too short on a 27", and
  /// anchored to the wrong display in a two-screen setup. Height is the full
  /// visible frame minus 40 pt, capped at 1100 pt so a very large display does
  /// not stretch the window past the point where a Settings field is
  /// comfortable to read. `showDashboard` then trims it to the opening tab.
  private func fitToScreen(_ window: NSWindow) {
    // AppKit-level floor, so no tab's content can talk the window below the
    // size every tab already declares in SwiftUI. 380 rather than the old
    // 560 so the Info tab has room to be short.
    window.minSize = NSSize(width: 760, height: 380)
    guard let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else {
      window.center()
      return
    }
    // The zoom step scales typography inside the content; the window width
    // follows it so the layout keeps its 100 % proportions and grown rows
    // never run past the edge. Height needs no step: tabs report their own
    // (already scaled) content height.
    if config.config.dashboardFullScreen {
      // Opened in Fill Screen mode (persisted across launches): take the
      // visible frame straight away — the tab fit that follows is skipped
      // while the mode is on, so nothing else would fill the window.
      window.setFrame(visible, display: false)
      return
    }
    let width: CGFloat = 880 * CGFloat(config.config.dashboardScaleFactor)
    let height = min(visible.height - 40, 1100)
    window.setContentSize(NSSize(width: width, height: height))
    // Top-inside the visible frame, not `visible.minY + 20`: that put the
    // window's top 20 pt *above* the screen, because the height there was a
    // content height and the frame is that plus the toolbar. Only shows up
    // once a tab grows back to full height and stays there.
    window.setFrameOrigin(
      NSPoint(
        x: visible.midX - width / 2,
        y: visible.maxY - window.frame.height - 16))
  }

  private func showDashboard(tab: Int? = nil) {
    NSApp.activate(ignoringOtherApps: true)
    if let targetTab = tab {
      navigation.selectedTab = targetTab
    }
    if let window = dashboardWindow {
      if window.isMiniaturized { window.deminiaturize(nil) }
      window.makeKeyAndOrderFront(nil)
      if let targetTab = tab {
        resizeDashboard(forTab: targetTab, animate: true)
      }
      return
    }
    let targetTab = tab ?? navigation.selectedTab
    navigation.selectedTab = targetTab
    let view = DashboardView(
      stats: stats, process: process, config: config,
      modelStats: modelStats, bench: bench, coding: codingBench, navigation: navigation,
      callers: callers,
      ask: askModel,
      toggleAsk: { [weak self] in self?.toggleAskPanel() })
    let hosting = NSHostingController(rootView: view)
    let window = NSWindow(contentViewController: hosting)
    window.title = "Splash"
    // Fixed navy in dark mode: the default window background follows the
    // desktop image (Desktop Tinting), which tinted this UI brown. Dynamic, so
    // light mode keeps the system colour.
    window.backgroundColor = Surfaces.window
    // The unified toolbar draws its own material in dark mode, so the navy
    // backgroundColor never reached the titlebar strip. Transparent titlebar
    // lets it show through. No .fullSizeContentView: that would zero the
    // chrome term in resizeDashboardToContent and break window sizing.
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.toolbarStyle = .unified
    window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
    fitToScreen(window)
    window.isReleasedWhenClosed = false
    dashboardWindow = window
    window.delegate = self
    window.makeKeyAndOrderFront(nil)
    // Not from `DashboardView.onAppear`: the hosting view appears inside
    // `NSWindow(contentViewController:)` above, before `dashboardWindow` is
    // assigned, so that call found no window and the window opened at
    // `fitToScreen`'s full-screen height (873 pt) until the first tab switch.
    resizeDashboard(forTab: targetTab, animate: false)
  }

  private func showSettings() {
    showDashboard(tab: 4)
  }

  /// Cmd +/- step the dashboard zoom, matching the editor convention. The
  /// tray is an accessory app without a main menu, so menu key equivalents
  /// only fire while a menu is open - a local event monitor is the path that
  /// works while the dashboard itself has focus. Cmd+= / Cmd++ step up,
  /// Cmd+- steps down, clamped at the ends of the closed step set. The
  /// accepted characters follow the *layout*: US sends the unshifted glyph
  /// ("=" for Cmd+Shift+=), a German layout sends the literal "+" (its +
  /// needs no shift) and "-" likewise.
  private func installZoomKeyShortcuts() {
    zoomKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
      // `contains` + exclusions, not `== [.command]`: AppKit ORs a device
      // side-bit (which Command key) into `deviceIndependentFlagsMask`, so
      // equality against [.command] rejects every real Cmd keystroke. Shift
      // stays allowed: the physical Cmd++ arrives as shift+Cmd+"=" on US.
      let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
      let key = event.charactersIgnoringModifiers
      guard mods.contains(.command), !mods.contains(.control), !mods.contains(.option),
        key == "=" || key == "+" || key == "-"
      else { return event }
      let steps = SplashConfig.dashboardScaleValues
      guard let i = steps.firstIndex(of: self.config.config.dashboardScale) else { return event }
      let dir = (key == "=" || key == "+") ? 1 : -1
      let next = min(max(i + dir, 0), steps.count - 1)
      guard steps[next] != self.config.config.dashboardScale else { return event }
      self.config.config.dashboardScale = steps[next]
      return nil
    }
  }

  /// Open or close the Ask panel, together with the window width that goes
  /// with it. The only door: both the toolbar button and the panel's X come
  /// through here, so the remembered `askAddedWidth` can never disagree with
  /// the frame.
  ///
  /// Opening sets the wider frame *before* the model opens. The tab's
  /// `minWidth` is a SwiftUI minimum, so an open panel would widen the window
  /// on its own and the frame here would grow it a second time. Closing is the
  /// mirror image: the model closes first so the minimum drops, and only then
  /// may the frame shrink — hence the next main-queue turn. Neither is
  /// animated; height and top edge stay, only width and the left edge move.
  func toggleAskPanel() {
    guard let window = dashboardWindow, !config.config.dashboardFullScreen,
      let visible = (window.screen ?? NSScreen.main)?.visibleFrame
    else {
      // Fill Screen owns the frame (issue #55): the panel fits beside the tab
      // in the space the screen already gives, so nothing is added or taken.
      askAddedWidth = 0
      askModel.toggle()
      return
    }
    let s = Double(config.config.dashboardScaleFactor)
    let visibleWidth = Double(visible.width)
    if askModel.isOpen {
      let width = window.frame.width
      let closed = CGFloat(
        AskPanelLayout.closedWidth(current: Double(width), added: Double(askAddedWidth)))
      askModel.toggle()
      askAddedWidth = 0
      SplashLog.shared.log("ask_panel close width=\(Int(width)) -> \(Int(closed))")
      DispatchQueue.main.async {
        var frame = window.frame
        frame.size.width = closed
        frame.origin.x = CGFloat(
          AskPanelLayout.originX(
            x: Double(frame.origin.x), width: Double(closed),
            visibleMinX: Double(visible.minX), visibleMaxX: Double(visible.maxX)))
        window.setFrame(frame, display: true)
      }
      return
    }
    let was = window.frame.width
    let opened = CGFloat(
      AskPanelLayout.openedWidth(current: Double(was), scale: s, visibleWidth: visibleWidth))
    askAddedWidth = opened - was
    var frame = window.frame
    frame.size.width = opened
    frame.origin.x = CGFloat(
      AskPanelLayout.originX(
        x: Double(frame.origin.x), width: Double(opened),
        visibleMinX: Double(visible.minX), visibleMaxX: Double(visible.maxX)))
    window.setFrame(frame, display: true)
    SplashLog.shared.log("ask_panel open width=\(Int(was)) -> \(Int(opened))")
    askModel.toggle()
  }

  /// Apply a new zoom step to the open dashboard (Tray ▸ Zoom through the
  /// config sink). The step lives in the SwiftUI environment, so the content
  /// re-renders at the new text size on its own and reports a new height a
  /// frame later (`ContentHeightKey`) — the window follows through the normal
  /// content-fit path. What cannot re-render itself is the window *width*:
  /// the layout keeps its 100 % proportions only if the frame grows with the
  /// step, so it is set here. Top-left stays pinned, so the toolbar never
  /// jumps; the frame is clamped into the visible display.
  ///
  /// In Fill Screen mode (issue #55) the frame is the screen's visible frame
  /// and the step moves only the type size. The window is titled, so "Fill"
  /// not "Full": it never takes over the display the way macOS full screen
  /// does. A manual resize while filled is not sticky: any step pick or mode
  /// toggle (arriving with `force`) re-asserts the frame from this rule.
  private func applyDashboardZoom(_ scale: Double, force: Bool = false) {
    let s = CGFloat(scale)
    // `force` marks a Fill Screen toggle: the step is unchanged, so without
    // it the guard below would return and the window would keep the frame
    // of the other mode (or a manual resize made while filled).
    guard force || abs(s - lastAppliedScale) > 0.001 else { return }
    lastAppliedScale = s
    guard let window = dashboardWindow,
      let visible = (window.screen ?? NSScreen.main)?.visibleFrame
    else { return }
    if config.config.dashboardFullScreen {
      askAddedWidth = 0
      SplashLog.shared.log("zoom s=\(s) fill -> \(Int(visible.width))x\(Int(visible.height))")
      window.setFrame(visible, display: true)
      window.displayIfNeeded()
      return
    }
    // The panel's share of the frame is the same clamped difference the open
    // button used, so a zoom step while open keeps the pair consistent.
    let visibleWidth = Double(visible.width)
    let width = CGFloat(
      AskPanelLayout.windowWidth(
        open: askModel.isOpen, scale: Double(s), visibleWidth: visibleWidth))
    askAddedWidth = CGFloat(
      AskPanelLayout.windowWidth(open: true, scale: Double(s), visibleWidth: visibleWidth)
        - AskPanelLayout.windowWidth(open: false, scale: Double(s), visibleWidth: visibleWidth))
    SplashLog.shared.log(
      "zoom s=\(s) -> width=\(Int(width)) (was \(Int(window.frame.width)))")
    var frame = window.frame
    frame.size.width = width
    frame.origin.x = min(frame.origin.x, visible.maxX - width - 8)
    frame.origin.x = max(frame.origin.x, visible.minX + 8)
    window.setFrame(frame, display: true)
    // Leaving Fill Screen must hand the height back to the content refit:
    // the frame above only restores the width rule, so re-fit the current
    // tab now instead of waiting for the next content report.
    if force {
      resizeDashboard(forTab: navigation.selectedTab, animate: false)
    }
    // Logs is the only tab that reports no measured height: its frame comes
    // from the `tabHeights` table times the step, applied on tab switches.
    // A zoom change re-renders its rows but refits nothing, so the window
    // would keep the *old* step's height under the new content. Re-apply the
    // tab's height here, same top-pinned path - but never animated: a held
    // Cmd++ lands several steps per second, and overlapping `animator()`
    // transitions leave the window's live-resize drawing pass stuck on the
    // previous step's raster (the filter row and search field kept drawing
    // at 100 % under a 200 % frame until a click dirtied the view). A zoom
    // step is discrete anyway - the width jump is already instant.
    if navigation.selectedTab == 3 {
      resizeDashboard(forTab: 3, animate: false)
    }
    window.displayIfNeeded()
  }

  private func showInfo() {
    showDashboard(tab: 5)
  }
}

// Fill Screen keeps the frame (issue #55): AppKit clamps the window down to
// its content floor whenever that floor drops, and the drop lands late —
// entering `LogsView` lays out the briefly-empty list first and clamps a
// beat after every one-shot correction has already run. Reacting to the
// resize itself catches that late clamp (and any later one) instead of
// racing it.
extension AppDelegate: NSWindowDelegate {
  func windowWillClose(_ notification: Notification) {
    guard notification.object as? NSWindow === dashboardWindow else { return }
    // Only a request still in flight is dropped, and only the request: the
    // question, its answer and a finished explanation stay on the model, so
    // the next window shows the panel where it was.
    if case .explaining = askModel.explain { askModel.stop() }
  }

  func windowDidResize(_ notification: Notification) {
    guard let window = dashboardWindow, notification.object as? NSWindow === window,
      config.config.dashboardFullScreen, !window.inLiveResize,
      let visible = (window.screen ?? NSScreen.main)?.visibleFrame
    else { return }
    // Only a frame that fell *below* the fill frame is the clamp's doing —
    // snap it back. A manual drag that grew the window past the visible
    // frame stays, per the mode's rule: not sticky, re-applied by the next
    // zoom pick or relaunch. The snap-back re-enters here once, where the
    // frame equals `visible` and the guard below ends the loop.
    guard window.frame.height < visible.height - 0.5 || window.frame.width < visible.width - 0.5
    else { return }
    SplashLog.shared.log(
      "fill snap-back \(Int(window.frame.width))x\(Int(window.frame.height)) -> \(Int(visible.width))x\(Int(visible.height))"
    )
    window.setFrame(visible, display: true)
  }
}

/// The app's real switch behind an agent's `load_model`: remembers what
/// serves, saves the requested model (the config sink saves and restarts the
/// server through the existing path), drives the banner, and honours Stop,
/// Undo and the 180 s timeout. One at a time: `running` is the flag
/// `loadModelFacts.switching` reads, and every end — done, failed, stopped,
/// undone — clears it. Every seam is injected; a test records the order with
/// recorders and never touches a server or the wall clock.
@MainActor
final class AgentSwitchRunner {
  static let shared = AgentSwitchRunner()

  /// The new model must be serving and ready within this window of the switch
  /// starting, or the remembered model goes back.
  static let timeout: TimeInterval = 180

  // MARK: - Injected seams.

  var banner: MCPBannerModel = .shared
  var setModel: (String) -> Void = { _ in }
  var serving: () -> String? = { MCPTools.statusSnapshot?.model }
  /// The model the config holds now. The runner ends without a restore the
  /// moment this stops being the requested model: a hand pick is the user's
  /// choice and always wins over an agent's switch or its Undo.
  var configured: () -> String? = { MCPTools.statusSnapshot?.model }
  var now: () -> TimeInterval = { Date().timeIntervalSince1970 }

  // MARK: - State.

  /// True while an agent's switch runs; `loadModelFacts.switching` reads it,
  /// so a second request is refused with "another switch is running".
  private(set) var running = false
  private var previous: String?
  private var requested: String?
  private var startedAt: TimeInterval = 0

  /// The allowed path of `load_model`: remember what serves, show the banner,
  /// then save the requested model — the config sink persists and restarts.
  func start(model: String) {
    guard !running else { return }
    running = true
    previous = serving()
    requested = model
    startedAt = now()
    banner.begin(from: previous ?? "", to: model, agent: "An agent")
    setModel(model)
  }

  /// Fed the status of the poll that just ran: success when the new model is
  /// serving and ready, failure past the timeout (the remembered model goes
  /// back), and the elapsed counter ticks here from the injected clock. A hand
  /// pick mid-switch ends the wait without a restore: the user always wins.
  func observe(status: StatusDTO?) {
    guard running else { return }
    if let configured = configured(), configured != requested {
      running = false
      banner.clear()
      return
    }
    banner.tick()
    if status?.instance?.model == requested, status?.ready == true {
      running = false
      banner.succeed()
      return
    }
    guard now() - startedAt < Self.timeout else {
      running = false
      restore()
      banner.fail()
      return
    }
  }

  /// Stop: end the wait, put the remembered model back, clear the banner.
  func stop() {
    guard running else { return }
    running = false
    restore()
    banner.clear()
  }

  /// Undo (the ready banner): go back to the model that served before —
  /// unless a hand pick replaced it since, which the user keeps.
  func undo() {
    guard !running else { return }
    if let configured = configured(), let requested, configured != requested {
      banner.clear()
      return
    }
    restore()
    banner.clear()
  }

  private func restore() {
    if let previous { setModel(previous) }
  }
}

/// The three config fields `splash serve` reads only at spawn
/// (`--persistent-cache`, `--cache-dir`, `--max-cache-disk`), snapshotted so
/// the config sink can tell a change that needs a restart from one the
/// running server already honours. `nil`, blank and `"auto"` are one unset
/// disk tier; padding and case never distinguish a value.
struct CacheSpawnFlags: Equatable {
  var persistentCache: Bool
  var cacheDir: String
  var maxCacheDisk: String

  init(_ cfg: SplashConfig) {
    persistentCache = cfg.persistentCache
    cacheDir = Self.trimmedCacheField(cfg.cacheDir)
    let disk = Self.trimmedCacheField(cfg.maxCacheDisk).lowercased()
    maxCacheDisk = disk.isEmpty ? "auto" : disk
  }

  /// nil and a blank string are the same unset value.
  static func trimmedCacheField(_ value: String?) -> String {
    (value ?? "").trimmingCharacters(in: .whitespaces)
  }
}
