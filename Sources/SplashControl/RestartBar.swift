import AppKit
import SplashControlKit
import SwiftUI

/// The sticky restart bar (DESIGN.md § 2.6 shape 11, docs/mockups/restart-bar.html):
/// shown on every Settings sub-tab while the saved settings would launch splash
/// with different flags than the running server. Discard restores the config to
/// the running argv; Restart Server posts the same request the tray menu runs.
struct RestartBar: View {
  @Environment(\.uiScale) private var uiScale
  private var f: ScaledFont { ScaledFont(s: uiScale) }
  @ObservedObject var config: ConfigStore
  @ObservedObject var stats: StatsModel
  @ObservedObject var process: SplashProcess
  /// Saved vs running argv, computed once by SettingsView instead of a second
  /// copy here.
  let changes: [PendingRestart.Change]

  var body: some View {
    if process.isBusy || !changes.isEmpty {
      HStack(spacing: 10) {
        if process.isBusy {
          ProgressView()
            .controlSize(.small)
          // `.restarting` is preserved across `start()` (SplashProcess), so a
          // first start and a restart read differently here.
          Text(
            (process.state == .restarting ? "Restarting… loading " : "Starting… loading ")
              + ModelCatalog.displayName(for: config.config.model)
          )
          .font(f(size: 13, weight: .bold))
          .foregroundStyle(.orange)
        } else if process.benchLoRAOverrideActive {
          // A Coding bench run holds a run-only LoRA override: Discard would
          // rebuild the saved config from that argv and overwrite the everyday
          // adapter. The run restores the server itself when it ends.
          Text("⚠")
            .font(f(size: 13))
            .foregroundStyle(.orange)
          Text("Coding run active · changes apply after it ends")
            .font(f(size: 13, weight: .bold))
            .foregroundStyle(.orange)
        } else {
          Text("⚠")
            .font(f(size: 13))
            .foregroundStyle(.orange)
          message(changes)
        }
        Spacer()
        // While a restart is in flight, or a bench run holds the LoRA override,
        // there is nothing to discard or restart: both buttons would fight the
        // running one (mockup Rules) and Discard would save the run's adapter.
        if !process.isBusy, !process.benchLoRAOverrideActive {
          Button("Discard") {
            guard let running = process.launchedArgs ?? process.adoptedArgs else { return }
            // `configDescribingServer` only restores flags; the model needs
            // setModel so the running model's own profile is reloaded. The
            // deferred flag keeps the config sink from restarting on it. A
            // running argv that names no model (model-dir-only) has none to
            // restore, and `changes` reports no Model change for it.
            if let runningModel = PendingRestart.runningModel(running),
              runningModel != config.config.model
            {
              config.deferRestart = true
              config.setModel(runningModel)
            }
            config.config = PendingRestart.discarded(
              config: config.config, running: running, lan: SplashProcess.lanIPv4Address())
          }
          .accessibilityIdentifier("settings.discard")
          Button("Restart Server") { restart() }
            .accessibilityIdentifier("settings.restart-server")
            .buttonStyle(.borderedProminent)
            .foregroundStyle(.white)
        }
      }
      .font(f(size: 13))
      .padding(.vertical, 8)
      .padding(.horizontal, 12)
      .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
      .overlay(
        RoundedRectangle(cornerRadius: 10).stroke(Color.orange.opacity(0.35), lineWidth: 1)
      )
      // Spacing lives inside the visible branch: the safe-area bar sizes to
      // this view, so padding outside would reserve space while the bar is
      // hidden. 12 pt below matches the mockup's `.rbar` margin-bottom.
      .padding(.horizontal, 16)
      .padding(.bottom, 12)
    }
  }

  /// Summary bold, labels regular (mockup `.rbar b`); one line, tail cut.
  /// AttributedString concatenation, not `Text +`: that operator is deprecated
  /// in macOS 26 and the lint gate is zero-warning.
  private func message(_ changes: [PendingRestart.Change]) -> some View {
    var summary = AttributedString((PendingRestart.summary(changes) ?? "") + " — ")
    summary.font = f(size: 13, weight: .bold)
    var labels = AttributedString(changes.map(\.label).joined(separator: ", "))
    labels.font = f(size: 13)
    return Text(summary + labels)
      .foregroundStyle(.orange)
      .lineLimit(1)
      .truncationMode(.tail)
  }

  /// While a request is decoding the restart destroys it, so ask first — the
  /// tray's own ⌘R path shows its confirmation for active requests. No
  /// `.keyboardShortcut("r")` here: the tray menu already binds ⌘R globally.
  private func restart() {
    guard !process.isBusy else { return }
    // An AX press gets past runModal(): never stack a second confirmation.
    guard NSApp.modalWindow == nil else { return }
    if stats.agentStatus == .decoding {
      let alert = NSAlert()
      alert.alertStyle = .warning
      alert.messageText = "Restart now?"
      alert.informativeText =
        "Splash is currently decoding an inference request. Restarting stops the server and discards active work."
      alert.addButton(withTitle: "Restart")
      alert.addButton(withTitle: "Cancel")
      guard alert.runModal() == .alertFirstButtonReturn else { return }
    }
    NotificationCenter.default.post(name: .restartServerRequest, object: nil)
  }
}
