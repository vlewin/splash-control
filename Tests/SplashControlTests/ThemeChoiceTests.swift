import AppKit
import SplashControlKit
import Testing

@testable import SplashControl

// Theme row (Settings → App): the stored choice maps to an NSAppearance,
// the capture-only debug_theme_override wins, and old configs without the
// key decode to "auto".

@Test("theme choice maps to appearance names")
func themeChoiceMapsToAppearanceNames() {
  #expect(ThemeChoice.appearanceName(config: "auto", override: nil) == nil)
  #expect(ThemeChoice.appearanceName(config: "light", override: nil) == NSAppearance.Name.aqua)
  #expect(ThemeChoice.appearanceName(config: "dark", override: nil) == NSAppearance.Name.darkAqua)
}

@Test("debug_theme_override wins over the stored choice")
func themeOverrideWins() {
  #expect(ThemeChoice.appearanceName(config: "light", override: "dark") == .darkAqua)
  #expect(ThemeChoice.appearanceName(config: "dark", override: "light") == .aqua)
}

@Test("unknown values fall back to auto (nil appearance)")
func themeUnknownFallsBackToAuto() {
  #expect(ThemeChoice.appearanceName(config: "nonsense", override: nil) == nil)
  #expect(ThemeChoice.appearanceName(config: "auto", override: "nonsense") == nil)
}

@Test("missing theme key decodes to auto")
func missingThemeKeyDecodesToAuto() throws {
  let cfg = try JSONDecoder().decode(SplashConfig.self, from: Data(#"{"port":9000}"#.utf8))
  #expect(cfg.theme == "auto")
}

@Test("saved theme survives decode, out-of-set value resets to auto")
func themeSurvivesDecode() throws {
  let dark = try JSONDecoder().decode(SplashConfig.self, from: Data(#"{"theme":"dark"}"#.utf8))
  #expect(dark.theme == "dark")
  let junk = try JSONDecoder().decode(SplashConfig.self, from: Data(#"{"theme":"sepia"}"#.utf8))
  #expect(junk.theme == "auto")
}
