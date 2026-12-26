import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

/// One-shot gate: the fake request waits on it, the virtual clock or the cancel
/// opens it. Nothing polls, nothing sleeps for real.
private final class Gate {
  private var cont: UnsafeContinuation<Void, Never>?
  private var opened = false

  func wait() async {
    if opened { return }
    await withUnsafeContinuation { (c: UnsafeContinuation<Void, Never>) in cont = c }
  }

  /// Opens it once. A second call does nothing, so a request is never resumed
  /// twice.
  func open() {
    if opened { return }
    opened = true
    cont?.resume()
    cont = nil
  }
}

/// Stands in for the local model and its clock. The clock only moves when the
/// panel's counter sleeps, the request waits on a gate instead of polling, and
/// no wait is a real sleep. So the second at which a cancel lands is decided by
/// the counter, not by the machine: the same run gives the same numbers.
final class FakeExplain {
  /// Virtual seconds since the request started.
  private(set) var clock = 0
  /// The virtual second at which a running request saw its cancel.
  private(set) var cancelAt = -1
  /// How many requests the fake was asked to answer.
  private(set) var requests = 0
  /// How many of them observed a cancel.
  private(set) var cancellations = 0
  /// Every second the counter reported.
  var ticks: [Int] = []
  /// Every result the panel was given.
  var reports: [AskExplain] = []
  /// True once the request ended: an answer, an error or a cancel.
  private(set) var ended = false

  private let base = Date(timeIntervalSince1970: 1_000_000)
  private var gate: Gate?
  private var cancelled = false
  private var settle: UnsafeContinuation<Void, Never>?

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

  /// One tick of the counter: advance the clock, then hand the scheduler a
  /// chance. Never a real sleep.
  func sleep() async {
    clock += step
    if let answerAt, clock >= answerAt { gate?.open() }
    await Task.yield()
  }

  func now() -> Date { base.addingTimeInterval(Double(clock)) }

  func complete(_ body: Data) async throws -> SplashClient.Completion {
    requests += 1
    if let status {
      requestOver()
      throw SplashClient.SplashError.completionFailed(status: status, message: "fake server")
    }
    let gate = Gate()
    self.gate = gate
    await withTaskCancellationHandler {
      await gate.wait()
    } onCancel: {
      cancellations += 1
      cancelAt = clock
      cancelled = true
      gate.open()
    }
    requestOver()
    if cancelled {
      if late { return answer() }
      throw CancellationError()
    }
    return answer()
  }

  /// Waits for the request to be over: the report that ends it, or the cancel
  /// that leaves no report at all.
  func settle() async {
    if ended && (reports.isEmpty ? cancellations > 0 : true) { return }
    await withUnsafeContinuation { (c: UnsafeContinuation<Void, Never>) in settle = c }
  }

  /// A report the panel received, recorded so the test can wait for it.
  func report(_ result: AskExplain) {
    reports.append(result)
    done()
  }

  private func done() {
    settle?.resume()
    settle = nil
  }

  private func requestOver() {
    ended = true
    // A cancelled request reports nothing, so its end is the last event.
    if cancelled { done() }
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
        sleep: fake.sleep,
        now: fake.now,
        complete: fake.complete,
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
