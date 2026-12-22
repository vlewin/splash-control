import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

@Suite("cache tier")
struct CacheTierTests {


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
