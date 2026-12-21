import AppKit

/// The model-switch confirmation shared by Live's model menu
/// (DashboardView.selectModel) and Settings' Model row: a different model
/// serving on the port, or the server decoding, means the switch stops the
/// running server (discarding active work when decoding). True once the
/// user confirms.
@MainActor
func confirmModelSwitch(
  to id: String, config: ConfigStore, stats: StatsModel, serving: String?
) -> Bool {
  if StatsModel.modelMismatch(configured: id, serving: serving) != nil {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = "Switch to \(ModelCatalog.displayName(for: id))?"
    alert.informativeText = """
      A different model is serving on port \(config.config.port):
        \(serving ?? "unknown")

      Switching models will stop the running server and launch \(ModelCatalog.displayName(for: id)) on port \(config.config.port).
      """
    alert.addButton(withTitle: "Switch Model")
    alert.addButton(withTitle: "Cancel")
    guard alert.runModal() == .alertFirstButtonReturn else { return false }
  } else if stats.agentStatus == .decoding {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = "Switch to \(ModelCatalog.displayName(for: id))?"
    alert.informativeText =
      "Splash is currently decoding an inference request. Switching models will stop the server and discard active work."
    alert.addButton(withTitle: "Switch Model")
    alert.addButton(withTitle: "Cancel")
    guard alert.runModal() == .alertFirstButtonReturn else { return false }
  }
  return true
}
