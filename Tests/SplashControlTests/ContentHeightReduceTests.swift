import Testing

@testable import SplashControl

// MARK: - ContentHeightKey fold

// SettingsView publishes two reports through one key: the inner cards-only
// height ("settings-<sub>-cards") and the republished whole-tab height
// ("settings-<sub>", cards + sub-tab bar + restart bar). DashboardView fits
// the window to the republished one and filters the cards-only copy out, so
// the fold must keep the republished report whichever order the children are
// visited in. `value = nextValue() ?? value` let the cards report overwrite
// the republished one, so DashboardView never saw a report it would apply and
// the Settings tab never refit after launch (it stayed at the 540 pt fallback
// until a tab switch produced a fresh report).

@Test("reduce: the republished report wins over the cards report folded after it")
func reduceRepublishedBeatsCardsFoldedLast() {
  var value: ContentReport? = ContentReport(height: 646, source: "settings-Memory")
  ContentHeightKey.reduce(value: &value) {
    ContentReport(height: 606, source: "settings-Memory-cards")
  }
  #expect(value == ContentReport(height: 646, source: "settings-Memory"))
}

@Test("reduce: the republished report wins over the cards report folded before it")
func reduceRepublishedBeatsCardsFoldedFirst() {
  var value: ContentReport? = ContentReport(height: 606, source: "settings-Memory-cards")
  ContentHeightKey.reduce(value: &value) {
    ContentReport(height: 646, source: "settings-Memory")
  }
  #expect(value == ContentReport(height: 646, source: "settings-Memory"))
}

@Test("reduce: a nil next keeps the accumulated report; a nil value takes any report")
func reduceNilHandling() {
  var value: ContentReport? = ContentReport(height: 646, source: "settings-Memory")
  ContentHeightKey.reduce(value: &value) { nil }
  #expect(value == ContentReport(height: 646, source: "settings-Memory"))

  var empty: ContentReport?
  ContentHeightKey.reduce(value: &empty) {
    ContentReport(height: 606, source: "settings-Memory-cards")
  }
  #expect(empty == ContentReport(height: 606, source: "settings-Memory-cards"))
}