import SplashControlKit
import Testing

@testable import SplashControl

/// Stands in for the explanation request: counts how many times one was
/// started and how many times its cancel closure was called, and lets the test
/// deliver a result to a request by its number.
@MainActor
final class ExplainFake {
  private struct Request {
    let id: Int
    let callback: @MainActor (AskExplain) -> Void
    var cancels: Int
  }

  private var requests: [Request] = []

  /// When set, a request reports this result inside `start`, before returning
  /// its cancel closure.
  var synchronousResult: AskExplain?

  var starts: Int { requests.count }
  var cancels: Int { requests.reduce(0) { $0 + $1.cancels } }

  func cancelsFor(_ id: Int) -> Int {
    requests.first { $0.id == id }?.cancels ?? 0
  }

  func start(
    _ question: AskRecorder.Question,
    _ answer: AskRecorder.Answer,
    callback: @escaping @MainActor (AskExplain) -> Void
  ) -> () -> Void {
    let id = requests.count + 1
    requests.append(Request(id: id, callback: callback, cancels: 0))
    if let result = synchronousResult {
      callback(result)
    }
    return { self.requests[id - 1].cancels += 1 }
  }

  /// The request with this number reports `result`.
  func finish(_ id: Int, _ result: AskExplain) {
    requests.first { $0.id == id }?.callback(result)
  }
}

@MainActor
private func makeModel() -> (AskPanelModel, ExplainFake) {
  let fake = ExplainFake()
  let model = AskPanelModel(
    answerQuestion: { question in answerFor(question) },
    startExplain: fake.start
  )
  return (model, fake)
}

private let slowAnswer = AskRecorder.Answer(
  sentence: "The model is doing the work.",
  numbers: [AskRecorder.Number(label: "Decode", value: "140 tok/s")]
)

private let hotAnswer = AskRecorder.Answer(
  sentence: "The Mac is warm from the model.",
  numbers: [AskRecorder.Number(label: "GPU heat", value: "82 C")]
)

private func answerFor(_ question: AskRecorder.Question) -> AskRecorder.Answer {
  question == .hot ? hotAnswer : slowAnswer
}

@Test("toggle opens the panel and closing clears it, so a later open is ready")
@MainActor func toggleOpensAndClears() {
  let (model, fake) = makeModel()
  #expect(!model.isOpen)
  model.toggle()
  #expect(model.isOpen)
  #expect(model.question == nil && model.answer == nil && model.explain == .idle)

  model.ask(.slow)
  model.toggle()
  #expect(!model.isOpen)
  #expect(model.question == nil && model.answer == nil && model.explain == .idle)

  model.toggle()
  #expect(model.isOpen && model.question == nil && model.answer == nil)
  #expect(fake.starts == 0 && fake.cancels == 0)
}

@Test("ask stores the question and the answer the closure returns")
@MainActor func askStoresQuestionAndAnswer() {
  let (model, fake) = makeModel()
  model.toggle()
  model.ask(.memory)
  #expect(model.question == AskRecorder.Question.memory)
  #expect(model.answer == slowAnswer)
  #expect(model.explain == .idle)
  #expect(fake.starts == 0)
}

@Test("a finished explanation is stored as explained")
@MainActor func explanationArrives() {
  let (model, fake) = makeModel()
  model.ask(.slow)
  model.requestExplain()
  #expect(model.explain == AskExplain.explaining(seconds: 0))
  fake.finish(1, .explained("Model work keeps the GPU busy."))
  #expect(model.explain == AskExplain.explained("Model work keeps the GPU busy."))
  #expect(fake.starts == 1 && fake.cancels == 0)
}

@Test("a failure is stored, and Try Again starts a second request")
@MainActor func failureThenRetry() {
  let (model, fake) = makeModel()
  model.ask(.slow)
  model.requestExplain()
  fake.finish(1, .failed(.timedOut))
  #expect(model.explain == AskExplain.failed(.timedOut))

  model.requestExplain()
  #expect(fake.starts == 2)
  #expect(model.explain == AskExplain.explaining(seconds: 0))
  fake.finish(2, .explained("The model ran out of memory."))
  #expect(model.explain == AskExplain.explained("The model ran out of memory."))
  #expect(fake.cancels == 0)
}

@Test("stop cancels the running request once and keeps question and answer")
@MainActor func stopCancelsOnceAndKeepsAnswer() {
  let (model, fake) = makeModel()
  model.ask(.slow)
  model.requestExplain()
  model.stop()
  #expect(fake.cancels == 1 && fake.cancelsFor(1) == 1)
  #expect(model.explain == .idle)
  #expect(model.question == AskRecorder.Question.slow && model.answer == slowAnswer)

  model.close()
  #expect(fake.cancels == 1)
}

@Test("close while explaining cancels once and clears the panel")
@MainActor func closeWhileExplaining() {
  let (model, fake) = makeModel()
  model.ask(.slow)
  model.requestExplain()
  model.close()
  #expect(fake.starts == 1 && fake.cancels == 1)
  #expect(!model.isOpen)
  #expect(model.question == nil && model.answer == nil && model.explain == .idle)
}

@Test("new while explaining cancels once and keeps the panel open")
@MainActor func newWhileExplaining() {
  let (model, fake) = makeModel()
  model.toggle()
  model.ask(.slow)
  model.requestExplain()
  model.new()
  #expect(fake.starts == 1 && fake.cancels == 1)
  #expect(model.isOpen)
  #expect(model.question == nil && model.answer == nil && model.explain == .idle)
}

@Test("another question while explaining cancels once and shows the new answer")
@MainActor func askWhileExplaining() {
  let (model, fake) = makeModel()
  model.ask(.slow)
  model.requestExplain()
  model.ask(.hot)
  #expect(fake.starts == 1 && fake.cancels == 1)
  #expect(model.question == AskRecorder.Question.hot)
  #expect(model.answer == hotAnswer)
  #expect(model.explain == .idle)
}

@Test("shutdown while explaining cancels the request once")
@MainActor func shutdownWhileExplaining() {
  let (model, fake) = makeModel()
  model.ask(.slow)
  model.requestExplain()
  model.shutdown()
  #expect(fake.cancels == 1)
  model.close()
  #expect(fake.cancels == 1)
}

@Test("requestExplain twice while running starts only one request")
@MainActor func requestExplainTwiceStartsOnce() {
  let (model, fake) = makeModel()
  model.ask(.slow)
  model.requestExplain()
  model.requestExplain()
  model.requestExplain()
  #expect(fake.starts == 1)
  #expect(model.explain == AskExplain.explaining(seconds: 0))
}

@Test("requestExplain with no answer starts nothing and changes nothing")
@MainActor func requestExplainWithoutAnswer() {
  let (model, fake) = makeModel()
  model.toggle()
  model.requestExplain()
  #expect(fake.starts == 0)
  #expect(model.explain == .idle)

  model.ask(.slow)
  model.new()
  model.requestExplain()
  #expect(fake.starts == 0)
  #expect(model.explain == .idle)
}

@Test("closing after a finished request calls no cancel closure")
@MainActor func closeAfterFinishedRequest() {
  let (model, fake) = makeModel()
  model.ask(.slow)
  model.requestExplain()
  fake.finish(1, .explained("Model work keeps the GPU busy."))
  model.close()
  model.stop()
  model.shutdown()
  #expect(fake.starts == 1 && fake.cancels == 0)
}

@Test("a late callback of a cancelled request is ignored while a newer one runs")
@MainActor func lateCallbackOfCancelledRequestIsIgnored() {
  let (model, fake) = makeModel()
  model.ask(.slow)
  model.requestExplain()
  model.ask(.hot)  // cancels request 1
  model.requestExplain()  // request 2 starts
  #expect(fake.cancelsFor(1) == 1 && fake.cancelsFor(2) == 0)

  fake.finish(1, .failed(.serverError))
  #expect(model.explain == AskExplain.explaining(seconds: 0))
  model.tick(seconds: 7)

  fake.finish(2, .explained("The model is the load."))
  #expect(model.explain == AskExplain.explained("The model is the load."))
  model.close()
  #expect(fake.cancelsFor(2) == 0)
}

@Test("a callback delivered inside startExplain is stored, and never cancelled")
@MainActor func synchronousCallback() {
  let fake = ExplainFake()
  fake.synchronousResult = .explained("Answered at once.")
  let model = AskPanelModel(
    answerQuestion: { question in answerFor(question) },
    startExplain: fake.start
  )
  model.ask(.slow)
  model.requestExplain()
  #expect(fake.starts == 1)
  #expect(model.explain == AskExplain.explained("Answered at once."))
  model.stop()
  model.close()
  #expect(fake.cancels == 0)
}

@Test("a tab switch leaves the open panel, its answer and a running explanation alone")
@MainActor func tabSwitchKeepsThePanelAndItsRequest() {
  let (model, fake) = makeModel()
  let navigation = DashboardNavigation(selectedTab: 0)
  model.toggle()
  model.ask(.slow)
  model.requestExplain()

  navigation.selectedTab = 2
  navigation.selectedTab = 5

  #expect(model.isOpen)
  #expect(model.question == AskRecorder.Question.slow && model.answer == slowAnswer)
  #expect(model.explain == AskExplain.explaining(seconds: 0))
  #expect(fake.starts == 1 && fake.cancels == 0)
}

@Test("tick advances only a running explanation")
@MainActor func tickOnlyWhileExplaining() {
  let (model, fake) = makeModel()
  model.toggle()
  model.tick(seconds: 3)
  #expect(model.explain == .idle)

  model.ask(.slow)
  model.tick(seconds: 3)
  #expect(model.explain == .idle)

  model.requestExplain()
  model.tick(seconds: 12)
  #expect(model.explain == AskExplain.explaining(seconds: 12))

  fake.finish(1, .failed(.noAnswer))
  model.tick(seconds: 20)
  #expect(model.explain == AskExplain.failed(.noAnswer))

  model.stop()
  model.tick(seconds: 30)
  #expect(model.explain == .idle)
}
