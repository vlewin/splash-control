import AppKit
import SwiftUI

if CommandLine.arguments.contains("--snap") {
  // The snap's config store reads Application Support, which is the user's
  // saved settings: point it at a throwaway path under TMPDIR (the same
  // `SPLASH_CONTROL_CONFIG` redirect the tests use) so the picture is built
  // from defaults and nothing of the user's is read or written.
  let snapConfig =
    NSTemporaryDirectory() + "splash-control-snap-config.json"
  setenv("SPLASH_CONTROL_CONFIG", snapConfig, 1)
  try? "{}".write(toFile: snapConfig, atomically: true, encoding: .utf8)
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
    SnapView.register("mcp-settings") { AnyView(MCPSettingsSnap.view) }
    SnapView.run(CommandLine.arguments)
  }
}
let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
