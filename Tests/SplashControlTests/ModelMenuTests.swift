import Testing

@testable import SplashControl

@Test("Model menu: no installed models still offers the configured id")
func modelMenuOnlyConfigured() {
  let options = ModelCatalog.menuOptions(selected: "a/only", ids: [])
  #expect(options.map(\.value) == ["a/only"])
  #expect(options.map(\.label) == [ModelCatalog.displayName(for: "a/only")])
}

@Test("Model menu: a selected id already in the list is not duplicated")
func modelMenuSelectedInList() {
  let options = ModelCatalog.menuOptions(selected: "b/beta", ids: ["b/beta", "a/alpha"])
  #expect(options.map(\.value) == ["a/alpha", "b/beta"])
}

@Test("Model menu: a selected id not in the list is unioned in first")
func modelMenuSelectedNotInList() {
  let options = ModelCatalog.menuOptions(selected: "z/zed", ids: ["a/alpha", "b/beta"])
  #expect(options.map(\.value) == ["z/zed", "a/alpha", "b/beta"])
}
