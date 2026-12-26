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
/// one row. The Ask ToolbarItem hides the shared background in dark, as the
/// pill's does, and the circle then draws the pill's own fill and hairline.
struct AskToolbarButton: NSViewRepresentable {
  static let accessibilityIdentifier = "main.ask"

  /// The tab pill's height, measured in the running window at 100 %.
  static let side: CGFloat = 36

  let isOpen: Bool
  let scale: CGFloat
  let action: () -> Void

  func makeNSView(context: Context) -> CircleButton {
    let button = CircleButton()
    button.translatesAutoresizingMaskIntoConstraints = false
    button.isBordered = false
    button.bezelStyle = .regularSquare
    button.title = ""
    button.target = context.coordinator
    button.action = #selector(Coordinator.press)
    button.setAccessibilityLabel("Ask")
    button.setAccessibilityIdentifier(Self.accessibilityIdentifier)
    button.toolTip = "Ask"
    apply(button)
    return button
  }

  func updateNSView(_ button: CircleButton, context: Context) {
    context.coordinator.action = action
    apply(button)
  }

  /// Size, colours and the action, applied again on every update and on every
  /// change of appearance, so a new `scale` or an appearance switch cannot leave
  /// the button with the old size or the old colours.
  private func apply(_ button: CircleButton) {
    button.applyStyle(isOpen: isOpen, scale: scale)
  }

  func makeCoordinator() -> Coordinator { Coordinator(action: action) }

  final class Coordinator: NSObject {
    var action: () -> Void
    init(action: @escaping () -> Void) { self.action = action }
    @objc func press() { action() }
  }
}

extension AskToolbarButton {
  /// The circle itself, as an AppKit button.
  ///
  /// The SwiftUI version of this button made the accessibility tree unreadable
  /// for tools that walk the app's windows: with the item in the toolbar, a modal
  /// alert could not be classified at all ("Dialog hierarchy classification or
  /// children could not be read completely", Tests/UI switch flow). The tab pill
  /// is a representable and never caused it.
  final class CircleButton: NSButton {
    private var isOpen = false
    private var scale: CGFloat = 1
    private var sizeConstraints: [NSLayoutConstraint] = []

    /// A square bezel's own insets made the frame taller than wide.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }

    override func layout() {
      super.layout()
      layer?.cornerRadius = bounds.width / 2
    }

    /// Only the circle takes clicks, as `.contentShape(Circle())` did in SwiftUI.
    /// The point arrives in the superview's coordinates, so it is converted
    /// before the circle is tested; super still gets the point as it came.
    override func hitTest(_ point: NSPoint) -> NSView? {
      let local = superview.map { convert(point, from: $0) } ?? point
      let radius = bounds.width / 2
      let dx = local.x - bounds.midX
      let dy = local.y - bounds.midY
      guard dx * dx + dy * dy <= radius * radius else { return nil }
      return super.hitTest(point)
    }

    override func viewDidChangeEffectiveAppearance() {
      super.viewDidChangeEffectiveAppearance()
      applyStyle(isOpen: isOpen, scale: scale)
    }

    func applyStyle(isOpen: Bool, scale: CGFloat) {
      self.isOpen = isOpen
      self.scale = scale
      wantsLayer = true
      sizeConstraints.forEach(removeConstraint)
      let side = AskToolbarButton.side * scale
      sizeConstraints = [NSLayoutConstraint.Attribute.width, .height].map {
        NSLayoutConstraint(
          item: self, attribute: $0, relatedBy: .equal, toItem: nil, attribute: .notAnAttribute,
          multiplier: 1, constant: side)
      }
      sizeConstraints.forEach(addConstraint)
      // Resolved here, in the view's own appearance: a cgColor set once would
      // survive a light/dark switch with the wrong fill, and `updateNSView` runs
      // in whatever appearance the caller happens to be in.
      effectiveAppearance.performAsCurrentDrawingAppearance {
        self.layer?.backgroundColor = Surfaces.pillBackground.cgColor
        self.layer?.borderWidth = 1
        self.layer?.borderColor = Surfaces.pillHairline.cgColor
      }
      let image = NSImage(systemSymbolName: "questionmark.bubble", accessibilityDescription: "Ask")?
        .withSymbolConfiguration(.init(pointSize: 15 * scale, weight: .regular))
      image?.isTemplate = true
      contentTintColor = isOpen ? .controlAccentColor : .labelColor
      imageScaling = .scaleProportionallyDown
      imagePosition = .imageOnly
      self.image = image
    }
  }
}
