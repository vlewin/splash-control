import Foundation
import SplashControlKit

/// Feeds `AskRecorder` with polls, server lifecycle events, option changes, and
/// cache clears, and answers the four ready Ask questions.
@MainActor
final class AskFeed {
  static let shared = AskFeed(start: Date())

  private var recorder: AskRecorder
  private var lastStartedAt: Double?
  private var optionMarkers = OptionMarkerTracker()

  init(start: Date) {
    self.recorder = AskRecorder(start: start)
  }

  /// Records one poll tick. Missing values stay `nil`, stale status drops
  /// decode counters and `hasRequests`, and `instance.startedAt` drives
  /// `.serverStarted` events.
  func poll(
    status: StatusDTO?,
    healthy: Bool,
    heat: HeatValues?,
    options: RunningOptions?,
    hasRequests: Bool?,
    at time: Date
  ) {
    if let startedAt = status?.instance?.startedAt {
      let startedDate = Date(timeIntervalSince1970: startedAt)
      if let lastStartedAt {
        if startedAt != lastStartedAt {
          recorder.add(.serverStarted, at: startedDate)
        }
      } else if startedDate >= recorder.start {
        recorder.add(.serverStarted, at: startedDate)
      }
      lastStartedAt = startedAt
    }

    if let label = optionMarkers.label(for: options) {
      let change =
        label.hasPrefix(StatsModel.optionsMarkerPrefix)
        ? String(label.dropFirst(StatsModel.optionsMarkerPrefix.count))
        : label
      recorder.add(.settingsChanged(change), at: time)
    }

    let stale = status?.transport?.statusStale == true
    let governor = status?.memoryGovernor
    let availableBytes = governor?.hostMeasurementValid == true ? governor?.hostAvailableBytes : nil

    recorder.record(
      AskRecorder.Poll(
        time: time,
        serverRunning: healthy,
        model: status?.instance?.model,
        decodeTokens: stale ? nil : status?.metrics?.decodeOutputTokens.map { Double($0) },
        decodeMs: stale ? nil : status?.metrics?.decodeWallMs,
        hasRequests: stale ? nil : hasRequests,
        heatLevel: heat?.level,
        memoryPressure: status?.memoryPressure ?? governor?.systemPressure,
        limitBytes: governor?.limitBytes,
        availableBytes: availableBytes,
        totalBytes: status?.memoryPlan?.device?.physicalMemoryBytes,
        serverBytes: status?.memoryActual?.currentBytes,
        serverPeakBytes: status?.memoryActual?.peakBytes))
  }

  /// Records that the managed server ended, distinguishing a requested stop
  /// from an unexpected exit.
  func serverEnded(requested: Bool, at time: Date) {
    recorder.add(requested ? .serverStopped : .serverEndedUnexpectedly, at: time)
  }

  /// Records a completed memory release.
  func cacheCleared(lowMemory: Bool, at time: Date) {
    recorder.add(.cacheCleared(lowMemory: lowMemory), at: time)
  }

  /// Usual decode speed (median tok/s) once at least 150 samples exist.
  func usual(row: ModelStats.Row?) -> Double? {
    guard let row, row.decodeReservoir.values.count >= 150 else { return nil }
    return row.decodeReservoir.percentile(0.5)
  }

  /// Passes a ready question through to the underlying `AskRecorder`.
  func answer(
    _ question: AskRecorder.Question,
    usual: Double?,
    now: Date,
    timeZone: TimeZone
  ) -> AskRecorder.Answer {
    recorder.answer(question, usual: usual, now: now, timeZone: timeZone)
  }

  /// Passes the fact lines through to the underlying `AskRecorder`.
  func facts(
    usual: Double?,
    openToNetwork: Bool?,
    hasPassword: Bool?,
    now: Date,
    timeZone: TimeZone
  ) -> [AskConclusions.Group] {
    recorder.facts(
      usual: usual, openToNetwork: openToNetwork, hasPassword: hasPassword, now: now,
      timeZone: timeZone)
  }
}
