import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

@Suite("cache tier")
struct CacheTierTests {
  @Test("persistent cache is passed with an auto tier")
  func persistentCacheWithAutoTier() {
    var cfg = SplashConfig()
    cfg.persistentCache = true
    cfg.maxCacheDisk = nil
    cfg.cacheDir = "~/Library/Caches/x"
    let args = SplashProcess.buildLaunchArgs(
      cfg, supports: ["--persistent-cache", "--cache-dir"])
    #expect(args.contains("--persistent-cache"))
    #expect(args.contains("--cache-dir"))
  }

  @Test("persistent cache is withheld when the tier is off")
  func persistentCacheWithTierOff() {
    var cfg = SplashConfig()
    cfg.persistentCache = true
    cfg.maxCacheDisk = "0"
    let args = SplashProcess.buildLaunchArgs(cfg, supports: ["--persistent-cache"])
    #expect(!args.contains("--persistent-cache"))
  }

  @Test("the reset wipes the configured cache folder")
  func wipeUsesConfiguredDir() throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try "x".write(
      to: dir.appendingPathComponent("kv.records"), atomically: true, encoding: .utf8)

    SplashProcess.wipeDiskCache(cacheDir: dir.path)

    #expect(!FileManager.default.fileExists(atPath: dir.path))
  }
}