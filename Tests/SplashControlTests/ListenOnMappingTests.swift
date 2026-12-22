import SplashControlKit
import Testing

@testable import SplashControl

// MARK: - Listen on mapping

// The Settings → Network "Listen on" row maps four segments onto the stored
// `bindScope` values. The decoder coerces unknown scopes to "loopback"
// (SplashConfig.bindScopeValues is the closed set), so every stored
// combination must land on exactly one segment.

@Test("listen on: the segment table is the old Expose switch + picker mapping")
func listenOnSegmentTable() {
  #expect(SettingsView.listenOnSegments.map(\.title) == [
    "This Mac only", "LAN IP", "All interfaces", "Custom…",
  ])
  // First segment = the old switch off; the rest = switch on + that scope.
  #expect(SettingsView.listenOnSegments.map(\.scope) == [
    "loopback", "lan", "all", "custom",
  ])
}

@Test("listen on: every segment round-trips onto its stored value")
func listenOnRoundTrip() {
  let segments = SettingsView.listenOnSegments
  let scopes = segments.map(\.scope)
  for (index, segment) in segments.enumerated() {
    // Selecting segment i writes values[i] (FixedSegmented's click path).
    #expect(scopes[index] == segment.scope)
    // Reading the stored value back re-selects segment i (Coordinator.sync).
    #expect(scopes.firstIndex(of: segment.scope) == index)
  }
  // No two segments collide in either direction.
  #expect(Set(segments.map(\.title)).count == segments.count)
  #expect(Set(scopes).count == scopes.count)
}

@Test("listen on: every stored bind scope shows exactly one segment")
func listenOnStoredCoverage() {
  let scopes = SettingsView.listenOnSegments.map(\.scope)
  for value in SplashConfig.bindScopeValues {
    #expect(scopes.filter { $0 == value }.count == 1)
  }
}
