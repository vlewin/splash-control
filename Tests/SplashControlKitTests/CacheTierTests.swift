import Foundation
import SplashControlKit
import Testing

@Suite("cache tier")
struct CacheTierTests {
  @Test("auto and a size are a live tier")
  func liveTier() {
    #expect(SplashConfig.diskTierIsOn(nil))
    #expect(SplashConfig.diskTierIsOn("auto"))
    #expect(SplashConfig.diskTierIsOn("16G"))
    #expect(SplashConfig.diskTierIsOn(" AUTO "))
  }

  @Test("zero, off and a blank value disable the tier")
  func noTier() {
    #expect(!SplashConfig.diskTierIsOn("0"))
    #expect(!SplashConfig.diskTierIsOn("off"))
    #expect(!SplashConfig.diskTierIsOn(" OFF "))
    #expect(!SplashConfig.diskTierIsOn(""))
    #expect(!SplashConfig.diskTierIsOn(" "))
  }
}
