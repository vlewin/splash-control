import AppKit
import Testing

@testable import SplashControl

// The tab bars' segments expose per-segment accessibility identifiers:
// setting ScaledSegmentedControl.axIdentifiers stamps the cell's segment
// children, and the stamps persist - the objects vended later, including the
// ones an AX client's tree walk gets, report them (pinned below, in-process,
// no window on screen). Tests/UI looks the segments up by these identifiers
// instead of by label.

@MainActor
@Test func tabBarSegmentsExposeTheirIdentifiers() {
  let titles = ["Live", "Metrics", "Statistics"]
  let ids = ["main.tab.live", "main.tab.metrics", "main.tab.statistics"]
  let control = ScaledSegmentedControl(
    labels: titles, trackingMode: .selectOne, target: nil, action: nil)
  control.axIdentifiers = ids
  // The walk an AX client does: control -> NSSegmentedCell (AXRadioGroup)
  // -> one AXRadioButton per title.
  let kids = control.accessibilityChildren() ?? []
  #expect(kids.count == 1)
  guard let cell = kids.first as? NSSegmentedCell else {
    Issue.record("control vends no NSSegmentedCell child")
    return
  }
  let segs = cell.accessibilityChildren() ?? []
  guard segs.count == titles.count else {
    Issue.record("expected \(titles.count) segment children, vended \(segs.count)")
    return
  }
  for (i, title) in titles.enumerated() {
    guard let seg = segs[i] as? NSAccessibilityElement else {
      Issue.record("segment child is not an NSAccessibilityElement")
      return
    }
    #expect(seg.accessibilityIdentifier() == ids[i])
    #expect(seg.accessibilityRole() == .radioButton)
    #expect(seg.accessibilityLabel() == title)
  }
}

@MainActor
@Test func identifierStampsPersistAcrossVendsAndSelection() {
  let control = ScaledSegmentedControl(
    labels: ["Live", "Metrics"], trackingMode: .selectOne, target: nil, action: nil)
  control.axIdentifiers = ["main.tab.live", "main.tab.metrics"]
  let kids = control.accessibilityChildren() ?? []
  guard let cell = kids.first as? NSSegmentedCell else {
    Issue.record("control vends no NSSegmentedCell child")
    return
  }
  // A client clicking a tab changes the selection between tree walks; the
  // stamps must survive it.
  control.selectedSegment = 1
  for _ in 0..<3 {
    let segs = cell.accessibilityChildren() ?? []
    #expect(segs.count == 2)
    let got = segs.compactMap { ($0 as? NSAccessibilityElement)?.accessibilityIdentifier() }
    #expect(got == ["main.tab.live", "main.tab.metrics"])
  }
}

@MainActor
@Test func segmentsWithoutIdentifiersStayUnstamped() {
  // Callers that predate the parameter keep the old tree.
  let control = ScaledSegmentedControl(
    labels: ["Live", "Metrics"], trackingMode: .selectOne, target: nil, action: nil)
  let kids = control.accessibilityChildren() ?? []
  guard let cell = kids.first as? NSSegmentedCell else {
    Issue.record("control vends no NSSegmentedCell child")
    return
  }
  let segs = cell.accessibilityChildren() ?? []
  #expect(segs.count == 2)
  for child in segs {
    let seg = child as? NSAccessibilityElement
    #expect(seg?.accessibilityIdentifier() == nil)
  }
}