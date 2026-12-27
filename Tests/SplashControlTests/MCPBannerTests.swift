import Foundation
import Testing

@testable import SplashControl

/// A clock the test moves by hand: the banner's elapsed seconds must come
/// from the injected clock, never from wall time.
@MainActor
final class FakeClock {
  var now = 1000.0
  func advance(by seconds: TimeInterval) { now += seconds }
}

@MainActor
private func makeModel(_ clock: FakeClock) -> MCPBannerModel {
  MCPBannerModel(now: { clock.now })
}

private let from = "Swift-Qwen4 35B"
private let to = "Qwen3.8 Flash"

@Test("a fresh model shows no banner")
@MainActor func startsIdle() {
  let model = makeModel(FakeClock())
  #expect(model.state == nil)
}

@Test("begin starts a switch: both model names, the agent, zero elapsed, switching")
@MainActor func beginStartsSwitch() {
  let model = makeModel(FakeClock())
  model.begin(from: from, to: to, agent: "Claude Code")
  #expect(
    model.state
      == MCPBannerState(
        from: from, to: to, agentName: "Claude Code", elapsed: 0,
        phase: .switching))
}

@Test("elapsed counts up only while switching, and freezes when the phase ends")
@MainActor func elapsedCountsWhileSwitching() {
  let clock = FakeClock()
  let model = makeModel(clock)
  model.begin(from: from, to: to, agent: "Claude Code")
  clock.advance(by: 20)
  model.tick()
  #expect(model.state?.elapsed == 20)
  clock.advance(by: 5)
  model.tick()
  #expect(model.state?.elapsed == 25)

  model.succeed()
  clock.advance(by: 100)
  model.tick()
  #expect(model.state?.elapsed == 25, "the result keeps the frozen time, not the wall clock")
}

@Test("a switch that finishes shows the result: ready names the running model")
@MainActor func succeedShowsReady() {
  let model = makeModel(FakeClock())
  model.begin(from: from, to: to, agent: "Claude Code")
  model.succeed()
  #expect(
    model.state
      == MCPBannerState(
        from: from, to: to, agentName: "Claude Code", elapsed: 0,
        phase: .ready))
}

@Test("a failed switch shows the failure with the restored model")
@MainActor func failShowsFailed() {
  let model = makeModel(FakeClock())
  model.begin(from: from, to: to, agent: "Claude Code")
  model.fail()
  #expect(
    model.state
      == MCPBannerState(
        from: from, to: to, agentName: "Claude Code", elapsed: 0,
        phase: .failed))
}

@Test("clear removes the banner")
@MainActor func clearHidesBanner() {
  let model = makeModel(FakeClock())
  model.begin(from: from, to: to, agent: "Claude Code")
  model.succeed()
  model.clear()
  #expect(model.state == nil)
}

@Test("a second begin replaces the running switch and restarts the count")
@MainActor func beginReplacesRunningSwitch() {
  let clock = FakeClock()
  let model = makeModel(clock)
  model.begin(from: from, to: to, agent: "Claude Code")
  clock.advance(by: 20)
  model.begin(from: to, to: from, agent: "Codex")
  #expect(
    model.state
      == MCPBannerState(
        from: to, to: from, agentName: "Codex", elapsed: 0,
        phase: .switching))
}

/// Point-1 regression check: the banner object must sit in `@StateObject`.
/// SwiftUI never subscribes to `@Published` behind `@State`, so the view would
/// hold `State<MCPBannerModel>` and the banner would never appear; the
/// reflected wrapper type says which one it is without rendering the view.
/// (The click flow that proves the update on screen stays with the switch
/// card.)
@Test("DashboardView holds the banner model in @StateObject, not @State")
@MainActor func bannerModelUsesStateObject() throws {
  let config = ConfigStore()
  let view = DashboardView(
    stats: StatsModel(), process: SplashProcess(config: config.config), config: config,
    modelStats: ModelStats(ephemeral: true),
    bench: BenchmarkEngine(config: config, process: SplashProcess(config: config.config), stats: StatsModel(), history: ModelStats(ephemeral: true)),
    coding: CodingBenchEngine(), navigation: DashboardNavigation(),
    callers: CallerMonitor(),
    ask: AskPanelModel(answerQuestion: { _ in fatalError("unused") }, startExplain: { _, _, _ in {} }),
    toggleAsk: {}
  )
  let banner = try #require(
    Mirror(reflecting: view).children.first { $0.label == "_mcpBanner" }?.value)
  #expect(
    String(reflecting: type(of: banner)).contains("StateObject<"),
    "mcpBanner must be @StateObject (a @State copy never observes @Published): \(type(of: banner))"
  )
}
