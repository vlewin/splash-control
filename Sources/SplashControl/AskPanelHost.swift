import SwiftUI

/// The Ask panel's chrome: the toolbar button that opens it and the view that
/// wires `AskPanelView` to its model, the process and the stats.
///
/// Nothing here draws a window: the width rules live in `AskPanelLayout`, and
/// the panel itself in `AskPanelView`.
struct AskPanelHost: View {
  /// What the panel is allowed to promise about the model.
  ///
  /// A process the app knows is up is never "stopped", even when the last
  /// `/status` says nothing about readiness: `ready` is false or missing while
  /// the engine loads, and a stale snapshot is still a running server.
  nonisolated static func serverState(state: SplashProcess.State, ready: Bool?) -> AskServer {
    switch state {
    case .stopped, .failed:
      return .stopped
    case .starting, .restarting:
      return .loading
    case .running:
      return ready == true ? .running : .loading
    }
  }

  @ObservedObject var model: AskPanelModel
  @ObservedObject var process: SplashProcess
  @ObservedObject var stats: StatsModel
  let onClose: () -> Void

  var body: some View {
    AskPanelView(
      question: model.question,
      answer: model.answer,
      explain: model.explain,
      server: AskPanelHost.serverState(state: process.state, ready: stats.latest?.ready),
      onAsk: model.ask,
      onExplain: model.requestExplain,
      onStop: model.stop,
      // A start while one is already in flight would spawn a second server.
      onStartServer: { if !process.isBusy { process.start() } },
      onNew: model.new,
      onClose: onClose
    )
  }
}

/// The toolbar button that toggles the panel. The zoom step is a parameter
/// because the toolbar does not carry `environment(\.uiScale)`.
struct AskToolbarButton: View {
  static let accessibilityIdentifier = "main.ask"

  let isOpen: Bool
  let scale: CGFloat
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: "questionmark.bubble")
        .font(.system(size: 16 * scale))
    }
    .buttonStyle(.plain)
    .foregroundStyle(isOpen ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
    .help("Ask")
    .accessibilityLabel("Ask")
    .accessibilityIdentifier(AskToolbarButton.accessibilityIdentifier)
  }
}
