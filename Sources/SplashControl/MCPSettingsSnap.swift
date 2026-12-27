import SwiftUI

/// The `mcp-settings` snap case: the Settings > App "MCP server" card twice,
/// off (switch only) and on (switch, address, key), as drawn in
/// `docs/mockups/mcp-model-switch.html`. Registered at launch from main.swift —
/// SnapView.swift compiles standalone in check_core.sh, which has no settings
/// sources.
///
/// Nothing here reads or writes the user's settings: `main.swift` points
/// `SPLASH_CONTROL_CONFIG` at a throwaway file before this builds, the switch
/// state comes from `SettingsView.mcpOverride`, and the key's Set/None verdict
/// from `mcpHasAPIKey`. The card body is the real one, not a copy of it.
@MainActor
enum MCPSettingsSnap {
  static var view: some View {
    // Rendered at the Settings tab's 760 pt width (SnapView's width map):
    // the fixed 200 pt label column plus the 320 pt control column cannot
    // fit the narrow default.
    VStack(alignment: .leading, spacing: 12) {
      panel("Off by default: only the switch row, nothing listens", isOn: false, hasKey: false)
      panel("On: the address and the API key appear below, no second key", isOn: true, hasKey: true)
    }
    .padding(16)
    .background(Color(nsColor: Surfaces.window))
  }

  /// One state under its mockup caption, inside the Settings scroll view's
  /// 760 pt width.
  private static func panel(_ caption: String, isOn: Bool, hasKey: Bool) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(caption).font(.caption).foregroundStyle(.secondary)
      card(isOn: isOn, hasKey: hasKey)
    }
  }

  private static func card(isOn: Bool, hasKey: Bool) -> some View {
    let config = ConfigStore()
    return SettingsView(
      config: config,
      process: SplashProcess(config: config.config),
      stats: StatsModel(),
      mcpOverride: isOn,
      mcpHasAPIKey: hasKey
    )
    .mcpCardBody()
  }
}
