import SplashControlKit
import Testing

// Widths are hand-computed below, not recomputed from the functions: a test
// that restates the expression proves nothing. Screen used unless stated:
// 1512 pt visible width.

@Test("at 100 % the panel is 320 and the open window 1200")
func panelAtOneHundredPercent() {
  #expect(AskPanelLayout.panelWidth(scale: 1) == 320.0)
  #expect(AskPanelLayout.windowWidth(open: false, scale: 1, visibleWidth: 1512) == 880.0)
  #expect(AskPanelLayout.windowWidth(open: true, scale: 1, visibleWidth: 1512) == 1200.0)
  #expect(AskPanelLayout.tabMinWidth(open: false, scale: 1, visibleWidth: 1512) == 760.0)
  #expect(AskPanelLayout.tabMinWidth(open: true, scale: 1, visibleWidth: 1512) == 760.0)
}

@Test("at 150 % the screen caps the window, and closing undoes only what opened")
func partialOpeningAtOneHundredFiftyPercent() {
  // 880 * 1.5 = 1320; (880 + 320) * 1.5 = 1800, capped at 1512 - 16 = 1496.
  #expect(AskPanelLayout.windowWidth(open: false, scale: 1.5, visibleWidth: 1512) == 1320.0)
  #expect(AskPanelLayout.windowWidth(open: true, scale: 1.5, visibleWidth: 1512) == 1496.0)
  #expect(AskPanelLayout.openedWidth(current: 1320, scale: 1.5, visibleWidth: 1512) == 1496.0)
  // Opening added 176, not 480: closing must return to 1320, not to 1016.
  #expect(AskPanelLayout.closedWidth(current: 1496, added: 176) == 1320.0)
}

@Test("at 200 % the tab minimum follows the screen, not the zoom step")
func tabMinimumAtTwoHundredPercent() {
  // 1512 - 16 - 640 = 856, so the 760 cap holds.
  #expect(AskPanelLayout.tabMinWidth(open: true, scale: 2, visibleWidth: 1512) == 760.0)
  #expect(AskPanelLayout.windowWidth(open: true, scale: 2, visibleWidth: 1512) == 1496.0)
}

@Test("on a 1280 pt screen at 200 % the tab bar has to give ground")
func tabMinimumOnASmallScreen() {
  // 1280 - 16 - 640 = 624, above the 380 floor.
  #expect(AskPanelLayout.tabMinWidth(open: true, scale: 2, visibleWidth: 1280) == 624.0)
  #expect(AskPanelLayout.tabMinWidth(open: false, scale: 2, visibleWidth: 1280) == 760.0)
}

@Test("opening a window that is already full width adds nothing")
func openingAgainstAFullWidthWindow() {
  let full = 1496.0
  #expect(AskPanelLayout.openedWidth(current: full, scale: 1, visibleWidth: 1512) == full)
  #expect(AskPanelLayout.closedWidth(current: full, added: 0) == full)
}

@Test("closing never goes below the tab bar minimum")
func closingFloorsAtTheTabMinimum() {
  #expect(AskPanelLayout.closedWidth(current: 900, added: 320) == 760.0)
  #expect(AskPanelLayout.closedWidth(current: 800, added: 480) == 760.0)
}

@Test("a window hanging off the right edge slides back inside the screen")
func rightEdgePullsTheWindowLeft() {
  // Right edge at 1000 + 1200 = 2200 on a 1512 pt screen: 1512 - 8 - 1200 = 304.
  #expect(AskPanelLayout.originX(x: 1000, width: 1200, visibleMinX: 0, visibleMaxX: 1512) == 304.0)
  // Already inside: x is kept.
  #expect(AskPanelLayout.originX(x: 200, width: 1200, visibleMinX: 0, visibleMaxX: 1512) == 200.0)
  // Pushing left cannot cross the left edge: 1512 - 8 - 1496 = 8.
  #expect(AskPanelLayout.originX(x: 1400, width: 1496, visibleMinX: 0, visibleMaxX: 1512) == 8.0)
  #expect(AskPanelLayout.originX(x: -50, width: 320, visibleMinX: 0, visibleMaxX: 1512) == 8.0)
}
