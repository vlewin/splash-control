import AppKit
import SwiftUI
import Testing

@testable import SplashControl

/// Opened from the tray, Settings asked for a window 24 to 40 pt too short:
/// the cards reported before the tab bar was measured, and the sum was never
/// taken again. Hosts the real view off screen at the opening height, applies
/// the height it asks for, and checks that the cards then fit exactly.
@MainActor
@Test("Settings opens at the height its content needs")
func settingsOpensAtContentHeight() async throws {
  try #require(ProcessInfo.processInfo.environment["SPLASH_CONTROL_CONFIG"] != nil)
  let config = ConfigStore()
  var reports: [ContentReport] = []
  let view = SettingsView(
    config: config, process: SplashProcess(config: config.config), stats: StatsModel(),
    onClose: nil
  ).onPreferenceChange(ContentHeightKey.self) { report in
    MainActor.assumeIsolated { if let report, report.height > 0 { reports.append(report) } }
  }
  let host = NSHostingView(rootView: view)
  host.sizingOptions = []
  let window = NSWindow(
    contentRect: NSRect(x: -10000, y: -10000, width: 880, height: 488),
    styleMask: [.borderless], backing: .buffered, defer: false)
  window.isReleasedWhenClosed = false
  window.contentView = host
  for _ in 0..<10 {
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(50))
  }

  let asked = try #require(reports.last)
  #expect(!asked.source.hasSuffix("-cards"))
  window.setContentSize(NSSize(width: 880, height: asked.height))
  for _ in 0..<5 {
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(50))
  }
  func scrollView(in view: NSView) -> NSScrollView? {
    if let found = view as? NSScrollView { return found }
    return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
  }
  let scroll = try #require(scrollView(in: host))
  let content = try #require(scroll.documentView).frame.height
  #expect(
    abs(content - scroll.frame.height) <= 1,
    "cards \(content) pt, visible \(scroll.frame.height) pt, asked \(asked.height), reports \(reports.map(\.height))"
  )
}
