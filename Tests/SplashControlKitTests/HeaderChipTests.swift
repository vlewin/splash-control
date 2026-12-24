import Foundation
import SplashControlKit
import Testing

@Suite("Live header chips")
struct HeaderChipTests {
  static let piAdapter = "/opt/adapters/qwen4-pi"
  static let opencodeAdapter = "/opt/adapters/qwen4-opencode"

  /// Every state's shared values, so each test states only what it is about:
  /// GPU paced to 95 %, Auto power, an Apple M5 Pro, 5 completed requests,
  /// nominal heat.
  func chips(
    isRunning: Bool = true,
    runningAdapter: String? = HeaderChipTests.piAdapter,
    savedAdapter: String? = HeaderChipTests.piAdapter,
    gpuShare: Int = 95,
    powerName: String? = "Auto",
    thermal: String? = "nominal",
    deviceName: String? = "Apple M5 Pro",
    completed: UInt64? = 5,
    timedOut: UInt64? = nil
  ) -> [HeaderChip] {
    HeaderChip.chips(
      isRunning: isRunning, runningAdapter: runningAdapter, savedAdapter: savedAdapter,
      gpuShare: gpuShare, powerName: powerName, thermal: thermal, deviceName: deviceName,
      completed: completed, timedOut: timedOut)
  }

  @Test("state 1 — idle: the five neutral chips in order")
  func idleState() {
    #expect(
      chips() == [
        HeaderChip(label: "Adapter", value: "qwen4-pi"),
        HeaderChip(label: "GPU", value: "95%"),
        HeaderChip(label: "Power", value: "Auto"),
        HeaderChip(label: "Chip", value: "Apple M5 Pro"),
        HeaderChip(label: "Requests", value: "5"),
      ])
  }

  @Test("state 2 — running without an adapter reads None in muted ink")
  func decodingWithoutAdapter() {
    let result = chips(runningAdapter: nil, savedAdapter: nil)
    #expect(result.first == HeaderChip(label: "Adapter", value: "None", isMuted: true))
    #expect(result.count == 5)
  }

  @Test("state 3 — a saved adapter the server has not restarted to warns")
  func pendingRestart() {
    let result = chips(savedAdapter: HeaderChipTests.opencodeAdapter)
    #expect(
      result.first
        == HeaderChip(
          label: "Adapter", value: "qwen4-pi → qwen4-opencode after restart", needsAttention: true))
  }

  @Test("state 4 — heat and timed-out requests render in the warning colour")
  func attentionState() {
    let result = chips(thermal: "serious", completed: 42, timedOut: 2)
    #expect(result.contains(HeaderChip(label: "Heat", value: "Serious", needsAttention: true)))
    #expect(
      result.contains(
        HeaderChip(label: "Requests", value: "42 · 2 timed out", needsAttention: true)))
  }

  @Test("state 5 — stopped shows only Adapter and GPU, never pending")
  func stoppedState() {
    #expect(
      chips(isRunning: false, savedAdapter: HeaderChipTests.opencodeAdapter) == [
        HeaderChip(label: "Adapter", value: "qwen4-opencode"),
        HeaderChip(label: "GPU", value: "95%"),
      ])
  }

  @Test("pending reads in both None directions")
  func pendingNoneDirections() {
    let gained = chips(runningAdapter: nil, savedAdapter: HeaderChipTests.piAdapter)
    #expect(
      gained.first
        == HeaderChip(
          label: "Adapter", value: "None → qwen4-pi after restart", needsAttention: true))
    let lost = chips(savedAdapter: nil)
    #expect(
      lost.first
        == HeaderChip(
          label: "Adapter", value: "qwen4-pi → None after restart", needsAttention: true))
  }

  @Test("a trailing slash is the same adapter, not a pending restart")
  func trailingSlash() {
    let result = chips(
      runningAdapter: HeaderChipTests.piAdapter + "/", savedAdapter: HeaderChipTests.piAdapter)
    #expect(result.first == HeaderChip(label: "Adapter", value: "qwen4-pi"))
  }

  @Test("GPU 100 is the absence of a pacing setting, so it stays hidden")
  func gpuHundredHidden() {
    #expect(!chips(gpuShare: 100).contains { $0.label == "GPU" })
  }

  @Test("nominal heat stays hidden; only fair, serious, critical show")
  func nominalHeatHidden() {
    #expect(!chips(thermal: "nominal").contains { $0.label == "Heat" })
    #expect(chips(thermal: "fair").contains { $0.label == "Heat" })
  }

  @Test("no chip device and no completed requests: neither chip appears")
  func missingOptionals() {
    let result = chips(deviceName: nil, completed: nil)
    #expect(!result.contains { $0.label == "Chip" })
    #expect(!result.contains { $0.label == "Requests" })
  }

  @Test("a blank adapter path reads as None, not an empty chip")
  func blankAdapter() {
    let result = chips(runningAdapter: "  ", savedAdapter: "")
    #expect(result.first == HeaderChip(label: "Adapter", value: "None", isMuted: true))
  }
}
