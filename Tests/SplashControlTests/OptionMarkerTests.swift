import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

/// The Metrics tab's option markers, as the sequences `ingest` can produce.
/// Asserted through `OptionMarkerTracker`, not through `StatsModel.ingest`:
/// ingesting appends and persists a marker in the user's real
/// `~/Library/Application Support/SplashControl/markers.json`, which no test
/// may write.
private func options(_ args: [String]) -> RunningOptions {
  RunningOptions(args: args)!
}

private let a = options(["serve", "--model", "qwen4", "--gpu-share", "95"])
private let b = options(["serve", "--model", "other", "--gpu-share", "95"])

/// Feeds a poll sequence the way `ingest` does and returns the marker labels.
private func labels(_ readings: [RunningOptions?]) -> [String] {
  var tracker = OptionMarkerTracker()
  return readings.compactMap { tracker.label(for: $0) }
}

@Test("running-options markers: the first reading of a run marks nothing")
func firstReadingMarksNothing() {
  #expect(labels([a]) == [])
  #expect(labels([nil]) == [])
}

@Test("running-options markers: the same options twice mark once at most")
func sameOptionsMarkNothing() {
  #expect(labels([a, a]) == [])
}

@Test("running-options markers: a nil reading between two runs marks nothing")
func nilBetweenRunsKeepsTheLastOptions() {
  // The server is down between a stop and the next start: the nil keeps the
  // last options, so the same run's next reading is not a change.
  #expect(labels([a, nil, a]) == [])
}

@Test("running-options markers: a change after a nil marks exactly one")
func changeAfterNilMarksOnce() {
  #expect(labels([a, nil, b]) == ["Options: Model qwen4 → other"])
}

@Test("running-options markers: a repeated change marks once")
func repeatedChangeMarksOnce() {
  #expect(labels([a, b, b]) == ["Options: Model qwen4 → other"])
}

@Test("running-options markers: going back marks again")
func backAndForthMarksEachChange() {
  #expect(
    labels([a, b, a]) == [
      "Options: Model qwen4 → other", "Options: Model other → qwen4",
    ])
}

@Test("running-options markers: an adopted and a launched argv are the same options")
func adoptedThenLaunchedMarkNothing() {
  // The server echoes the token count it resolved; the launcher spells the
  // config's vocabulary. Same server, so no marker.
  let adopted = options([
    "python3", "-m", "server.server", "--model", "qwen4", "--max-context=262144",
  ])
  let launched = options(["serve", "--model", "qwen4", "--max-context", "256K"])
  #expect(labels([adopted, launched]) == [])
}
