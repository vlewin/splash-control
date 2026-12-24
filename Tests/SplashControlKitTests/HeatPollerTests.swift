import Foundation
import Testing

@testable import SplashControlKit

// Every test names the wrong behaviour that makes it fail.

/// A sensor whose reads wait for `release`, with the values each read gives.
private final class FakeSensor: @unchecked Sendable {
  private let lock = NSLock()
  private let gate = DispatchSemaphore(value: 0)
  private var answers: [HeatValues]
  private var count = 0

  init(_ answers: [HeatValues]) { self.answers = answers }

  var reads: Int { lock.withLock { count } }

  func release() { gate.signal() }

  func read() -> HeatValues {
    lock.withLock { count += 1 }
    // Bounded: a read on the main thread would otherwise hang the test run.
    _ = gate.wait(timeout: .now() + 2)
    return lock.withLock { answers.isEmpty ? HeatValues() : answers.removeFirst() }
  }
}

private func hot(_ celsius: Double) -> HeatValues {
  var values = HeatValues()
  values.gpuTemperature = celsius
  return values
}

private let first = Date(timeIntervalSince1970: 100)
private let second = Date(timeIntervalSince1970: 102)
private let third = Date(timeIntervalSince1970: 104)

/// Waits until `done`, for at most 3 s.
@MainActor private func wait(_ done: () -> Bool) async {
  for _ in 0..<600 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
}

// Fails when a second poll queues another read behind a slow one, or gets the
// slow read's late values as its own.
@Test @MainActor func slowReadStartsNoSecondOne() async {
  let sensor = FakeSensor([hot(50), hot(60)])
  let poller = HeatPoller { sensor.read() }
  poller.start(poll: first)
  await wait { sensor.reads == 1 }
  poller.start(poll: second)
  #expect(poller.values(poll: first) == nil)

  sensor.release()
  await wait { poller.values(poll: first) != nil }
  #expect(poller.values(poll: first) == hot(50))
  #expect(poller.values(poll: second) == nil)

  // The next poll reads again; a queued read would have taken this answer.
  sensor.release()
  poller.start(poll: third)
  await wait { poller.values(poll: third) != nil }
  #expect(poller.values(poll: third) == hot(60))
  #expect(sensor.reads == 2)
}

// Fails when a read without an answer keeps showing the values before it.
@Test @MainActor func failedReadIsMissingNotOld() async {
  let sensor = FakeSensor([hot(50), HeatValues()])
  let poller = HeatPoller { sensor.read() }
  sensor.release()
  poller.start(poll: first)
  await wait { poller.values(poll: first) != nil }
  sensor.release()
  poller.start(poll: second)
  await wait { poller.values(poll: second) != nil }
  #expect(poller.values(poll: second) == HeatValues())
}

// Fails when the read runs on the main thread, where it blocks the window.
@Test @MainActor func readsOffTheMainThread() async {
  let poller = HeatPoller { Thread.isMainThread ? hot(99) : hot(50) }
  poller.start(poll: first)
  await wait { poller.values(poll: first) != nil }
  #expect(poller.values(poll: first) == hot(50))
}
