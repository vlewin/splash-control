import AppKit
import SwiftUI

if CommandLine.arguments.contains("--snap") {
  // Offscreen one-case render (issue #90): exits before the tray exists.
  MainActor.assumeIsolated {
    SnapView.register("saved-runs") { AnyView(CodingBenchHistoryCard.savedRunsSnap) }
    SnapView.register("header-chips") { AnyView(HeaderChipsSnap.view) }
    SnapView.register("metrics-header") { AnyView(MetricsHeaderSnap.view) }
    SnapView.register("metrics-heat") { AnyView(MetricsHeatSnap.view) }
    SnapView.register("metrics-unmarked") { AnyView(MetricsHeatSnap.unmarked) }
    SnapView.register("metrics-marker") { AnyView(MetricsMarkerSnap.view) }
    SnapView.register("ask-field") { AnyView(AskFieldSnap.view) }
    SnapView.register("ask-panel") { AnyView(AskPanelViewSnap.view) }
    SnapView.register("ask-panel-long") { AnyView(AskPanelViewSnap.long) }
    SnapView.register("mcp-banner") { AnyView(MCPBannerSnap.view) }
    SnapView.run(CommandLine.arguments)
  }
}
let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
