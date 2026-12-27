import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

@Suite("AskFeed")
@MainActor
struct AskFeedTests {
  private let utc = TimeZone(identifier: "UTC")!
  private let start = Date(timeIntervalSince1970: 36_000)  // 10:00:00
  private let gb: UInt64 = 1_073_741_824

  private func at(_ offset: Double) -> Date {
    start.addingTimeInterval(offset)
  }

  private func decodeStatus(_ json: String) throws -> StatusDTO {
    try JSONDecoder().decode(StatusDTO.self, from: Data(json.utf8))
  }

  @Test("poll maps metrics, heat, and memory into ready answers")
  func pollMapsFields() throws {
    let feed = AskFeed(start: start)
    var heat = HeatValues()
    heat.level = 2

    let s1 = try decodeStatus(
      """
      {
        "instance": {"model": "qwen4"},
        "metrics": {"decode_output_tokens": 6000, "decode_wall_ms": 60000},
        "memory_pressure": "normal",
        "memory_governor": {"limit_bytes": \(32 * gb), "host_available_bytes": \(14 * gb), "host_measurement_valid": true},
        "memory_plan": {"device": {"physical_memory_bytes": \(64 * gb)}},
        "memory_actual": {"current_bytes": \(30 * gb)}
      }
      """)
    let s2 = try decodeStatus(
      """
      {
        "instance": {"model": "qwen4"},
        "metrics": {"decode_output_tokens": 12000, "decode_wall_ms": 120000},
        "memory_pressure": "normal",
        "memory_governor": {"limit_bytes": \(32 * gb), "host_available_bytes": \(14 * gb), "host_measurement_valid": true},
        "memory_plan": {"device": {"physical_memory_bytes": \(64 * gb)}},
        "memory_actual": {"current_bytes": \(30 * gb)}
      }
      """)

    feed.poll(status: s1, healthy: true, heat: heat, options: nil, hasRequests: true, at: at(60))
    feed.poll(status: s2, healthy: true, heat: heat, options: nil, hasRequests: true, at: at(120))

    let slow = feed.answer(.slow, usual: 150, now: at(120), timeZone: utc)
    #expect(slow.numbers.contains(AskRecorder.Number(label: "Last 10 minutes", value: "100 tok/s")))
    #expect(slow.sentence.contains("100 instead of 150 tokens per second"))

    let hot = feed.answer(.hot, usual: nil, now: at(120), timeZone: utc)
    #expect(hot.sentence == "Your Mac is hot, level 2 Heavy. The likely reason is model work.")
    #expect(
      hot.numbers
        == [
          AskRecorder.Number(label: "Heat level", value: "2 of 4, Heavy"),
          AskRecorder.Number(label: "Requests running while hot", value: "100 %"),
        ])

    let memory = feed.answer(.memory, usual: nil, now: at(120), timeZone: utc)
    #expect(
      memory.sentence
        == "Your memory limit of 32 GB fits. It can be raised to at most 44 GB while the other apps are open.")
  }

  @Test("memory pressure falls back to memoryGovernor.systemPressure")
  func memoryPressureFallback() throws {
    let feed = AskFeed(start: start)
    let status = try decodeStatus(#"{"memory_governor": {"system_pressure": "warning"}}"#)

    feed.poll(status: status, healthy: true, heat: nil, options: nil, hasRequests: nil, at: at(60))

    let lastHour = feed.answer(.lastHour, usual: nil, now: at(60), timeZone: utc)
    #expect(
      lastHour.numbers
        == [AskRecorder.Number(label: "10:01", value: "macOS reported low memory")])
  }

  @Test("missing values stay nil instead of falling back to zero")
  func missingValuesStayNil() throws {
    let feed = AskFeed(start: start)
    let empty = try decodeStatus("{}")
    feed.poll(status: empty, healthy: true, heat: nil, options: nil, hasRequests: nil, at: at(60))

    #expect(
      feed.answer(.slow, usual: nil, now: at(60), timeZone: utc)
        == AskRecorder.Answer(
          sentence: "Nothing was measured in the last 10 minutes, so the speed is not known.",
          numbers: []))
    #expect(
      feed.answer(.hot, usual: nil, now: at(60), timeZone: utc)
        == AskRecorder.Answer(sentence: "The heat level is not known right now.", numbers: []))
    #expect(
      feed.answer(.memory, usual: nil, now: at(60), timeZone: utc)
        == AskRecorder.Answer(
          sentence: "It is not known whether your memory limit fits.", numbers: []))
  }

  @Test("down server sets serverRunning false")
  func serverDownSetsNotRunning() {
    let feed = AskFeed(start: start)
    feed.poll(status: nil, healthy: false, heat: nil, options: nil, hasRequests: nil, at: at(60))

    let slow = feed.answer(.slow, usual: 100, now: at(60), timeZone: utc)
    #expect(slow.sentence == "The server is stopped, so there is no speed right now.")
    #expect(!slow.numbers.contains { $0.label == "Last 10 minutes" })
  }

  @Test("stale status drops decode counters and hasRequests")
  func staleStatusDropsCountersAndRequests() throws {
    let feed = AskFeed(start: start)
    var heat = HeatValues()
    heat.level = 2

    let s1 = try decodeStatus(
      """
      {
        "instance": {"model": "qwen4"},
        "metrics": {"decode_output_tokens": 6000, "decode_wall_ms": 60000},
        "transport": {"status_stale": false}
      }
      """)
    let s2 = try decodeStatus(
      """
      {
        "instance": {"model": "qwen4"},
        "metrics": {"decode_output_tokens": 12000, "decode_wall_ms": 120000},
        "transport": {"status_stale": true}
      }
      """)

    feed.poll(status: s1, healthy: true, heat: heat, options: nil, hasRequests: false, at: at(60))
    feed.poll(status: s2, healthy: true, heat: heat, options: nil, hasRequests: true, at: at(120))

    let slow = feed.answer(.slow, usual: 150, now: at(120), timeZone: utc)
    #expect(
      slow.sentence == "Nothing was measured in the last 10 minutes, so the speed is not known.")

    let hot = feed.answer(.hot, usual: nil, now: at(120), timeZone: utc)
    #expect(hot.sentence == "Your Mac is hot, level 2 Heavy. The reason is not known.")
    #expect(hot.numbers.contains(AskRecorder.Number(label: "Requests running while hot", value: "0 %")))
  }

  @Test("invalid host measurement drops availableBytes")
  func invalidHostMeasurementDropsAvailableBytes() throws {
    let feed = AskFeed(start: start)
    let status = try decodeStatus(
      """
      {
        "memory_governor": {"limit_bytes": \(32 * gb), "host_available_bytes": \(14 * gb), "host_measurement_valid": false},
        "memory_plan": {"device": {"physical_memory_bytes": \(64 * gb)}},
        "memory_actual": {"current_bytes": \(30 * gb)}
      }
      """)
    feed.poll(status: status, healthy: true, heat: nil, options: nil, hasRequests: nil, at: at(60))

    let memory = feed.answer(.memory, usual: nil, now: at(60), timeZone: utc)
    #expect(memory.sentence == "It is not known whether your memory limit fits.")
    #expect(memory.numbers.isEmpty)
  }

  @Test("first reading of an old server adds no serverStarted event")
  func oldServerFirstReadingAddsNothing() throws {
    let feed = AskFeed(start: start)
    let oldStartedAt = at(-300).timeIntervalSince1970
    let status = try decodeStatus(#"{"instance": {"started_at": \#(oldStartedAt)}}"#)

    feed.poll(status: status, healthy: true, heat: nil, options: nil, hasRequests: nil, at: at(10))

    let lastHour = feed.answer(.lastHour, usual: nil, now: at(10), timeZone: utc)
    #expect(lastHour.numbers.isEmpty)
    #expect(lastHour.sentence == "Nothing special was recorded since 10:00.")
  }

  @Test("first reading at or after start adds serverStarted, same startedAt twice adds once")
  func newStartedAtAndSameTwice() throws {
    let feed = AskFeed(start: start)
    let started = at(60).timeIntervalSince1970
    let status = try decodeStatus(#"{"instance": {"started_at": \#(started)}}"#)

    feed.poll(status: status, healthy: true, heat: nil, options: nil, hasRequests: nil, at: at(60))
    feed.poll(status: status, healthy: true, heat: nil, options: nil, hasRequests: nil, at: at(70))

    let lastHour = feed.answer(.lastHour, usual: nil, now: at(70), timeZone: utc)
    #expect(lastHour.numbers == [AskRecorder.Number(label: "10:01", value: "server started")])
  }

  @Test("missing startedAt adds nothing and preserves last known startedAt")
  func missingStartedAtPreservesLastKnown() throws {
    let feed = AskFeed(start: start)
    let oldStartedAt = at(-300).timeIntervalSince1970
    let newerStartedAt = at(120).timeIntervalSince1970

    let oldStatus = try decodeStatus(#"{"instance": {"started_at": \#(oldStartedAt)}}"#)
    let missingStatus = try decodeStatus("{}")
    let newStatus = try decodeStatus(#"{"instance": {"started_at": \#(newerStartedAt)}}"#)

    feed.poll(status: oldStatus, healthy: true, heat: nil, options: nil, hasRequests: nil, at: at(10))
    feed.poll(
      status: missingStatus, healthy: true, heat: nil, options: nil, hasRequests: nil, at: at(20))
    feed.poll(status: oldStatus, healthy: true, heat: nil, options: nil, hasRequests: nil, at: at(30))
    #expect(feed.answer(.lastHour, usual: nil, now: at(30), timeZone: utc).numbers.isEmpty)

    feed.poll(status: newStatus, healthy: true, heat: nil, options: nil, hasRequests: nil, at: at(120))
    let lastHour = feed.answer(.lastHour, usual: nil, now: at(120), timeZone: utc)
    #expect(lastHour.numbers == [AskRecorder.Number(label: "10:02", value: "server started")])
  }

  @Test("serverEnded records requested stop vs unexpected end")
  func serverEndedEvents() {
    let feed = AskFeed(start: start)
    feed.serverEnded(requested: true, at: at(60))
    feed.serverEnded(requested: false, at: at(120))

    let lastHour = feed.answer(.lastHour, usual: nil, now: at(120), timeZone: utc)
    #expect(
      lastHour.numbers
        == [
          AskRecorder.Number(label: "10:01", value: "server stopped"),
          AskRecorder.Number(label: "10:02", value: "server ended unexpectedly, reason not recorded"),
        ])
  }

  @Test("option changes strip the chart marker prefix")
  func changedSettingsStripsPrefix() {
    let feed = AskFeed(start: start)
    let first = RunningOptions(args: ["serve", "--model", "qwen4", "--gpu-share", "95"])
    let second = RunningOptions(args: ["serve", "--model", "other", "--gpu-share", "95"])

    feed.poll(status: nil, healthy: true, heat: nil, options: first, hasRequests: nil, at: at(60))
    feed.poll(status: nil, healthy: false, heat: nil, options: nil, hasRequests: nil, at: at(90))
    feed.poll(status: nil, healthy: true, heat: nil, options: second, hasRequests: nil, at: at(120))

    let lastHour = feed.answer(.lastHour, usual: nil, now: at(120), timeZone: utc)
    #expect(
      lastHour.numbers
        == [AskRecorder.Number(label: "10:02", value: "settings changed: Model qwen4 → other")])
  }

  @Test("cacheCleared records automatic and manual clears")
  func cacheClearedEvents() {
    let feed = AskFeed(start: start)
    feed.cacheCleared(lowMemory: true, at: at(60))
    feed.cacheCleared(lowMemory: false, at: at(120))

    let lastHour = feed.answer(.lastHour, usual: nil, now: at(120), timeZone: utc)
    #expect(
      lastHour.numbers
        == [
          AskRecorder.Number(
            label: "10:01", value: "Splash Control cleared the cache because of low memory"),
          AskRecorder.Number(label: "10:02", value: "cache cleared by the user"),
        ])
  }

  @Test("usual returns nil below 150 samples and median at 150 samples")
  func usualThreshold() {
    let feed = AskFeed(start: start)
    let key = ModelStats.Key(
      model: "m", kvFormat: "", maxContext: "", maxMemory: "", maxCacheDisk: "")
    var row = ModelStats.Row(key: key)
    for i in 1...149 {
      row.decodeReservoir.add(Double(i))
    }
    #expect(feed.usual(row: row) == nil)
    #expect(feed.usual(row: nil) == nil)

    row.decodeReservoir.add(150)
    #expect(feed.usual(row: row) == 75.5)
  }

  @Test("peak_bytes from the status reaches the server memory line")
  func peakBytesReachFacts() throws {
    let feed = AskFeed(start: start)
    let status = try decodeStatus(
      #"""
      {
        "memory_governor": {"limit_bytes": \#(32 * gb), "host_available_bytes": \#(14 * gb), "host_measurement_valid": true},
        "memory_plan": {"device": {"physical_memory_bytes": \#(64 * gb)}},
        "memory_actual": {"current_bytes": \#(30 * gb), "peak_bytes": \#(38 * gb)}
      }
      """#
    )
    feed.poll(status: status, healthy: true, heat: nil, options: nil, hasRequests: nil, at: at(60))

    let groups = feed.facts(
      usual: nil, openToNetwork: nil, hasPassword: nil, now: at(60), timeZone: utc)
    let memory = groups.first { $0.name == "memory" }!
    #expect(
      memory.lines
        == [
          "memory limit: fits. If the server used its full limit: limit 32 GB + other apps and system 20 GB = 52 GB of the 64 GB in this Mac. This is the limit plus the other apps, not the memory used now",
          "lower the limit: not needed, because 32 GB fits",
          "raise the limit: possible, to at most 44 GB while the other apps are open",
          "server memory: 30 GB now. The highest value so far was 38 GB; it is a separate reading and must not be added to anything",
          "low memory: not known",
        ])
  }
}
