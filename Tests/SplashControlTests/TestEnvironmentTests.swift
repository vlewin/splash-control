import Foundation
import Testing

@testable import SplashControl

// Tests run through `make test`/`make quick`, which isolate them from the
// user's machine. Without that environment a test reaching SplashProcess.start()
// launched the real splash binary and rotated the user's splash-server.log.
@Test("tests run isolated from the user's logs, config and server")
func testEnvironmentIsIsolated() {
  let env = ProcessInfo.processInfo.environment
  #expect(env["SPLASH_CONTROL_NO_SPAWN"] != nil, "run tests via make test / make quick")
  #expect(env["SPLASH_CONTROL_CONFIG"]?.isEmpty == false)
  let logs = SplashLog.logDirectory.path
  #expect(!logs.contains("/Library/Logs/SplashControl"), "tests must not log to \(logs)")
}
