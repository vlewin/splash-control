import Testing

@testable import SplashControlKit

/// The refusals of `load_model` before anything changes, as one decision.
@Suite("agent model switch decisions")
struct AgentSwitchTests {
  private let installed = ["ukisai/Swift-Qwen4:Q4_K_XL", "qwen3.8-flash:Q4"]

  private func decide(
    _ requested: String,
    serves: String? = "ukisai/Swift-Qwen4:Q4_K_XL",
    fits: Bool? = true,
    activeRequests: Int = 0,
    switching: Bool = false
  ) -> AgentSwitchDecision {
    AgentSwitch.decide(
      requested: requested, installed: installed, serves: serves, fits: fits,
      activeRequests: activeRequests, switching: switching)
  }

  @Test("an installed model that fits and meets no traffic is allowed")
  func allowed() {
    #expect(decide("qwen3.8-flash:Q4") == .allowed)
  }

  @Test("the model that already serves is a no-op, not a switch")
  func alreadyServing() {
    #expect(decide("ukisai/Swift-Qwen4:Q4_K_XL") == .alreadyLoaded)
  }

  @Test("a model that is not installed is refused by name")
  func notInstalled() {
    #expect(decide("nope:Q8") == .notInstalled)
  }

  @Test("a model that does not fit is refused before anything changes")
  func noRoom() {
    #expect(decide("qwen3.8-flash:Q4", fits: false) == .noRoom)
  }

  @Test("live traffic blocks the switch")
  func busy() {
    #expect(decide("qwen3.8-flash:Q4", activeRequests: 2) == .busy)
  }

  @Test("a switch already running blocks the second one")
  func oneAtATime() {
    #expect(decide("qwen3.8-flash:Q4", switching: true) == .switching)
  }

  @Test("the order of the refusals does not depend on the arguments' order")
  func orderIsStable() {
    // Not installed wins over every other reason: the caller learns the useful
    // fact first.
    #expect(decide("nope:Q8", fits: false, activeRequests: 3, switching: true) == .notInstalled)
    #expect(decide("qwen3.8-flash:Q4", fits: false, switching: true) == .noRoom)
    #expect(decide("qwen3.8-flash:Q4", activeRequests: 1, switching: true) == .switching)
  }
}
