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
///
/// The circle is 36 pt, the measured height of the tab pill, so the two read as
/// one row. Light keeps the system glass the toolbar gives the item; dark hides
/// it for the whole bar and the circle draws the pill's own fill and hairline.
struct AskToolbarButton: View {
  static let accessibilityIdentifier = "main.ask"

  /// The tab pill's height, measured in the running window at 100 %.
  static let side: CGFloat = 36

  let isOpen: Bool
  let scale: CGFloat
  let action: () -> Void

  var body: some View {
    let side = Self.side * scale
    Button(action: action) {
      Image(systemName: "questionmark.bubble")
        .font(.system(size: 15 * scale))
        .frame(width: side, height: side)
        .background(Circle().fill(Color(nsColor: Surfaces.pillBackground)))
        .overlay(Circle().strokeBorder(Color(nsColor: Surfaces.pillHairline), lineWidth: 1))
        // The whole circle is the button, not only the icon's strokes.
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .foregroundStyle(isOpen ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
    .help("Ask")
    .accessibilityLabel("Ask")
    .accessibilityIdentifier(AskToolbarButton.accessibilityIdentifier)
  }
}
