import SplashControlKit
import Testing

@testable import SplashControl

@Suite("server argv to config")
struct ServerArgvConfigTests {

  @Test("an unverified extra flag is dropped with its value")
  func dropsUnverifiedExtraArgs() {
    let tokens = ["--allowed-origin", "app://obsidian.md", "--keep=true", "positional"]
    let kept = SplashProcess.verifiedExtraArgs(tokens, supports: ["--keep"])
    #expect(kept == ["--keep=true", "positional"])
  }

  @Test("a failed capability probe keeps extra args untouched")
  func failedProbeKeepsExtraArgs() {
    let tokens = ["--allowed-origin", "app://obsidian.md"]
    #expect(SplashProcess.verifiedExtraArgs(tokens, supports: []) == tokens)
  }
}
