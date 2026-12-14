@testable import SplashControlKit
import Testing

// splash 1.8.1+ answers /health with 503 while the engine recovers: the
// server is up, so 503 must not paint the service dot red.
@Test("healthIsUp accepts 200 and 503, rejects 500 and 404")
func healthIsUpAcceptsRecovering503() {
  #expect(SplashClient.healthIsUp(200) == true)
  #expect(SplashClient.healthIsUp(503) == true)
  #expect(SplashClient.healthIsUp(500) == false)
  #expect(SplashClient.healthIsUp(404) == false)
}
