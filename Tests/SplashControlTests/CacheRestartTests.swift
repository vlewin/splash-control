import SplashControlKit
import Testing

@testable import SplashControl

@Suite("cache restart")
struct CacheRestartTests {
  @Test("nil, blank and auto are one unset disk tier")
  func diskNilBlankAutoEqual() {
    var a = SplashConfig()
    var b = SplashConfig()
    a.maxCacheDisk = nil
    b.maxCacheDisk = "  "
    #expect(CacheSpawnFlags(a) == CacheSpawnFlags(b))
    b.maxCacheDisk = "auto"
    #expect(CacheSpawnFlags(a) == CacheSpawnFlags(b))
  }

  @Test("padding never distinguishes a size")
  func paddingIgnored() {
    var a = SplashConfig()
    var b = SplashConfig()
    a.maxCacheDisk = "0"
    b.maxCacheDisk = "0 "
    #expect(CacheSpawnFlags(a) == CacheSpawnFlags(b))
  }

  @Test("case never distinguishes a size")
  func caseIgnored() {
    var a = SplashConfig()
    var b = SplashConfig()
    a.maxCacheDisk = "5G"
    b.maxCacheDisk = "5g"
    #expect(CacheSpawnFlags(a) == CacheSpawnFlags(b))
  }

  @Test("a persistent-cache toggle differs")
  func persistentCacheDiffers() {
    var a = SplashConfig()
    var b = SplashConfig()
    b.persistentCache = true
    #expect(CacheSpawnFlags(a) != CacheSpawnFlags(b))
  }

  @Test("an unrelated edit yields no change")
  func unchangedPair() {
    var a = SplashConfig()
    a.persistentCache = true
    a.maxCacheDisk = "5G"
    a.cacheDir = " ~/x "
    var b = a
    b.model = "other/model"
    b.cacheDir = "~/x"
    #expect(CacheSpawnFlags(a) == CacheSpawnFlags(b))
  }
}
