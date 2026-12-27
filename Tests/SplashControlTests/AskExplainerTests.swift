import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

/// One-shot gate: the fake request waits on it, the virtual clock or the cancel
/// opens it. Nothing polls, nothing sleeps for real.
///
/// The check ("already opened?") and the store (the continuation, the resume)
/// must not be separable, or a lost resume hangs the test and a double resume
/// corrupts memory. One lock holds both, because the cancel handler runs on the
/// cancelling thread, not on the main actor: `@MainActor` on that closure is
/// only a lossy conversion. `withCheckedContinuation` so a double resume traps
/// instead of crashing.
private final class Gate {
  private let lock = NSLock()
  private var cont: CheckedContinuation<Void, Never>?
  private var opened = false

  func wait() async {
    lock.lock()
    if opened {
      lock.unlock()
      return
    }
    await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
      cont = c
      lock.unlock()
    }
  }

  /// Opens it once. A second call does nothing, so a request is never resumed
  /// twice.
  func open() {
    lock.lock()
    guard !opened else { return lock.unlock() }
    opened = true
    let cont = self.cont
    self.cont = nil
    lock.unlock()
    cont?.resume()
  }
}

/// Stands in for the local model and its clock. The clock only moves when the
/// panel's counter sleeps, the request waits on a gate instead of polling, and
/// no wait is a real sleep. So the second at which a cancel lands is decided by
/// the counter, not by the machine: the same run gives the same numbers.
///
/// Everything the cancel handler touches lives in `state`, behind one lock: the
/// handler runs on the cancelling thread (`@MainActor` on it is only a lossy
/// conversion), so the check and the store of "already cancelled / already
/// ended / who waits" must be one step. `reports` and `ticks` stay on the main
/// actor, where the panel writes them and the tests read them.
final class FakeExplain {
  private final class State {
    var clock = 0
    var cancelAt = -1
    var cancellations = 0
    var cancelled = false
    var ended = false
    var gate: Gate?
    var settle: CheckedContinuation<Void, Never>?
  }

  private let lock = NSLock()
  private let state = State()
  private let base = Date(timeIntervalSince1970: 1_000_000)

  /// Virtual seconds the clock advances per counter sleep.
  var step = 1
  /// Virtual second at which the fake answers; nil means it never does.
  var answerAt: Int?
  /// Status the fake server reports instead of an answer.
  var status: Int?
  /// The text the fake answer carries.
  var text = "The model is the load."
  /// When true the fake still returns its answer after being cancelled: the
  /// late reply the panel must ignore.
  var late = false

  /// Virtual seconds since the request started.
  var clock: Int { withLock { $0.clock } }
  /// The virtual second at which a running request saw its cancel.
  var cancelAt: Int { withLock { $0.cancelAt } }
  /// How many requests the fake was asked to answer.
  private(set) var requests = 0
  /// How many of them observed a cancel.
  var cancellations: Int { withLock { $0.cancellations } }
  /// True once the request ended: an answer, an error or a cancel.
  var ended: Bool { withLock { $0.ended } }
  /// Every second the counter reported.
  var ticks: [Int] = []
  /// Every result the panel was given.
  var reports: [AskExplain] = []

  private func withLock<T>(_ body: (State) -> T) -> T {
    lock.lock()
    defer { lock.unlock() }
    return body(state)
  }

  /// One tick of the counter: advance the clock, then hand the scheduler a
  /// chance. Never a real sleep.
  func sleep() async {
    let gate = withLock { state in
      state.clock += step
      guard let answerAt, state.clock >= answerAt else { return Gate?.none }
      return state.gate
    }
    gate?.open()
    await Task.yield()
  }

  func now() -> Date { base.addingTimeInterval(Double(clock)) }

  func complete(_ body: Data) async throws -> SplashClient.Completion {
    requests += 1
    if let status {
      withLock { $0.ended = true }
      throw SplashClient.SplashError.completionFailed(status: status, message: "fake server")
    }
    let gate = Gate()
    withLock { $0.gate = gate }
    await withTaskCancellationHandler {
      await gate.wait()
    } onCancel: {
      // The handler runs on the cancelling thread, and for a cancelled
      // request its end *is* this moment: the count, the second, the end and
      // the wake-up are one step under the one lock, and the gate opens after
      // them so the parked request cannot run ahead of the cancel it sees.
      let wake = withLock { state -> CheckedContinuation<Void, Never>? in
        state.cancellations += 1
        state.cancelAt = state.clock
        state.cancelled = true
        state.ended = true
        let settle = state.settle
        state.settle = nil
        return settle
      }
      gate.open()
      wake?.resume()
    }
    withLock { $0.ended = true }
    if withLock({ $0.cancelled }) {
      if late { return answer() }
      throw CancellationError()
    }
    return answer()
  }

  /// Waits for the request to be over: the report that ends it, or the cancel
  /// that leaves no report at all. The check and the store of the waiter share
  /// the one lock with both events, so the waiter cannot miss either one. A
  /// plain end never wakes it: the report that follows is the event the test
  /// reads, and waking before it would show an empty list.
  func settle() async {
    await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
      let already = withLock { state -> Bool in
        if !reports.isEmpty || (state.ended && state.cancelled) { return true }
        state.settle = c
        return false
      }
      if already { c.resume() }
    }
  }

  /// A report the panel received, recorded so the test can wait for it. The
  /// append and the wake-up are one step: a waiter resumed by anything else
  /// would read the empty list.
  func report(_ result: AskExplain) {
    let settle = withLock { state -> CheckedContinuation<Void, Never>? in
      reports.append(result)
      let settle = state.settle
      state.settle = nil
      return settle
    }
    settle?.resume()
  }

  private func answer() -> SplashClient.Completion {
    let json = """
      {"choices":[{"finish_reason":"stop","message":{"content":"\(text)"}}]}
      """
    return try! JSONDecoder().decode(SplashClient.Completion.self, from: Data(json.utf8))
  }
}

/// A real panel driven by the fake model: same state machine, no server.
@MainActor
private func makePanel(_ fake: FakeExplain, limit: Int = Int(AskRequest.timeout)) -> AskPanelModel {
  var panel: AskPanelModel?
  let model = AskPanelModel(
    answerQuestion: { _ in
      AskRecorder.Answer(sentence: "The model is the load.", numbers: [])
    },
    startExplain: { _, _, report in
      AskExplainer.start(
        system: "DATA",
        user: "Explain the answer.",
        limit: limit,
        sleep: { try await fake.sleep() },
        now: fake.now,
        complete: { try await fake.complete($0) },
        tick: { seconds in
          fake.ticks.append(seconds)
          panel?.tick(seconds: seconds)
        },
        report: { result in
          fake.report(result)
          report(result)
        })
    }
  )
  panel = model
  return model
}

@Test("an answer from the model is shown, and the request is not cancelled")
@MainActor func answerIsExplained() async {
  let fake = FakeExplain()
  fake.answerAt = 2
  let model = makePanel(fake)
  model.ask(.slow)
  model.requestExplain()
  await fake.settle()

  #expect(fake.ended)
  #expect(model.explain == AskExplain.explained("The model is the load."))
  #expect(fake.requests == 1 && fake.cancellations == 0)
  #expect(fake.reports == [AskExplain.explained("The model is the load.")])
  #expect(fake.ticks.first == 1 && fake.clock >= 2)
}

@Test("Stop leaves the panel idle, cancels the request, and nothing comes after")
@MainActor func stopCancels() async {
  let fake = FakeExplain()
  let model = makePanel(fake)
  model.ask(.slow)
  model.requestExplain()
  model.stop()
  await fake.settle()

  #expect(model.explain == .idle)
  #expect(fake.cancellations == 1)
  #expect(fake.cancelAt == 0)
  #expect(fake.reports.isEmpty)
  #expect(fake.ticks.isEmpty)
  model.stop()
  await fake.settle()
  #expect(fake.cancellations == 1)
}

@Test("the wall clock ends the request at 180 seconds, not at 179")
@MainActor func hardLimitEndsTheRequest() async {
  let fake = FakeExplain()
  let model = makePanel(fake)
  model.ask(.slow)
  model.requestExplain()
  await fake.settle()

  #expect(fake.ended)
  #expect(model.explain == AskExplain.failed(.timedOut))
  #expect(fake.cancelAt == 180)
  #expect(fake.ticks == Array(1...179))
  #expect(fake.reports == [AskExplain.failed(.timedOut)])

  // A shorter limit stops the same machinery at that limit instead.
  let short = FakeExplain()
  let shortModel = makePanel(short, limit: 5)
  shortModel.ask(.slow)
  shortModel.requestExplain()
  await short.settle()
  #expect(shortModel.explain == AskExplain.failed(.timedOut))
  #expect(short.cancelAt == 5 && short.ticks == [1, 2, 3, 4])
}

@Test("a 500 is a server error, a 503 the server being busy")
@MainActor func serverErrorsReportTheRightFailure() async {
  for (status, expected) in [
    (500, AskExplain.failed(.serverError)), (503, AskExplain.failed(.serverBusy)),
  ] {
    let fake = FakeExplain()
    fake.status = status
    let model = makePanel(fake)
    model.ask(.slow)
    model.requestExplain()
    await fake.settle()

    #expect(fake.ended, "the request never finished: explain=\(model.explain)")
    #expect(model.explain == expected, "explain=\(model.explain)")
    #expect(fake.cancellations == 0)
    #expect(fake.reports == [expected])
  }
}

@Test("closing the panel empties it, cancels the request, and a late answer is ignored")
@MainActor func closingWhileExplaining() async {
  let fake = FakeExplain()
  fake.late = true
  let model = makePanel(fake)
  model.ask(.slow)
  model.requestExplain()
  model.close()
  await fake.settle()

  #expect(!model.isOpen)
  #expect(model.question == nil && model.answer == nil && model.explain == .idle)
  #expect(fake.cancellations == 1)
  #expect(fake.cancelAt == 0)
  #expect(fake.reports.isEmpty)
  #expect(fake.ticks.isEmpty)
}

@Test("an app quit cancels the explanation just as Stop does")
@MainActor func shutdownCancels() async {
  let fake = FakeExplain()
  let model = makePanel(fake)
  model.ask(.slow)
  model.requestExplain()
  model.shutdown()
  await fake.settle()

  #expect(fake.cancellations == 1)
  #expect(fake.reports.isEmpty)
  model.close()
  #expect(fake.cancellations == 1)
}

@Test("the counter reports the seconds the clock shows, not a counted index")
@MainActor func ticksComeFromTheClock() async {
  let fake = FakeExplain()
  fake.step = 7
  let model = makePanel(fake)
  model.ask(.slow)
  model.requestExplain()
  await fake.settle()

  #expect(fake.ticks == (1...25).map { $0 * 7 })
  #expect(fake.clock == 182)
  #expect(model.explain == AskExplain.failed(.timedOut))
}

@Test("every outcome maps to one panel state, and a stopped request to none")
@MainActor func outcomeTable() {
  let table: [(AskRequest.Outcome, AskExplain?)] = [
    (.answer("The model is the load."), .explained("The model is the load.")),
    (.noAnswer, .failed(.noAnswer)),
    (.timedOut, .failed(.timedOut)),
    (.serverBusy, .failed(.serverBusy)),
    (.serverOff, .failed(.serverError)),
    (.failed("400: bad request"), .failed(.serverError)),
    (.stopped, nil),
  ]
  for (outcome, expected) in table {
    #expect(AskExplainer.result(of: outcome) == expected)
  }
}
