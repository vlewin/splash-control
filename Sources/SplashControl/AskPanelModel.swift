import Combine
import Foundation
import SplashControlKit

/// The state behind the Ask panel: whether it is open, the question it shows,
/// that question's answer, and the explanation request running under it.
///
/// It draws nothing and talks to no server. The work comes from the two
/// closures given at init, so a test can drive it without a running splash.
/// One explanation request runs at a time: every action that leaves the current
/// answer cancels it, and a cancel closure is called exactly once — never after
/// the request ended by itself.
@MainActor
final class AskPanelModel: ObservableObject {
  @Published private(set) var isOpen = false
  @Published private(set) var question: AskRecorder.Question?
  @Published private(set) var answer: AskRecorder.Answer?
  @Published private(set) var explain: AskExplain = .idle

  private let answerQuestion: (AskRecorder.Question) -> AskRecorder.Answer
  private let startExplain:
    (
      AskRecorder.Question, AskRecorder.Answer,
      @escaping @MainActor (AskExplain) -> Void
    ) -> () -> Void

  /// Number of the request still running; nil once it ended or was cancelled.
  private var runningId: Int?
  private var nextId = 0
  private var cancelRunning: (() -> Void)?

  init(
    answerQuestion: @escaping (AskRecorder.Question) -> AskRecorder.Answer,
    startExplain:
      @escaping (
        AskRecorder.Question, AskRecorder.Answer, @escaping @MainActor (AskExplain) -> Void
      ) -> () -> Void
  ) {
    self.answerQuestion = answerQuestion
    self.startExplain = startExplain
  }

  /// Opens a closed panel, closes an open one.
  func toggle() {
    if isOpen {
      close()
    } else {
      isOpen = true
    }
  }

  /// Clears everything. An old answer carries old numbers, so the next open
  /// starts at the ready questions.
  func close() {
    cancelRequest()
    isOpen = false
    question = nil
    answer = nil
    explain = .idle
  }

  func ask(_ question: AskRecorder.Question) {
    cancelRequest()
    self.question = question
    answer = answerQuestion(question)
    explain = .idle
  }

  /// Back to the ready questions with the panel still open.
  func new() {
    cancelRequest()
    question = nil
    answer = nil
    explain = .idle
  }

  /// "Explain" and "Try Again". Nothing happens without an answer, and a
  /// request already running is not started twice.
  func requestExplain() {
    guard let question, let answer, runningId == nil else { return }
    explain = .explaining(seconds: 0)
    nextId += 1
    let id = nextId
    runningId = id
    let cancel = startExplain(question, answer) { result in
      self.explainEnded(result, id)
    }
    // The request may already have finished inside startExplain; then its
    // cancel closure must never be called.
    if runningId == id {
      cancelRunning = cancel
    }
  }

  func stop() {
    cancelRequest()
    explain = .idle
  }

  /// Advances the running request's counter. Every other state is left alone.
  func tick(seconds: Int) {
    if case .explaining = explain {
      explain = .explaining(seconds: seconds)
    }
  }

  /// App quit: drop the request, keep nothing else.
  func shutdown() {
    cancelRequest()
  }

  private func cancelRequest() {
    guard runningId != nil else { return }
    runningId = nil
    cancelRunning?()
    cancelRunning = nil
  }

  private func explainEnded(_ result: AskExplain, _ id: Int) {
    // A callback from a cancelled request, or from one that already ended, is
    // ignored — also when a newer request is running. Only explained and
    // failed end a request.
    guard runningId == id else { return }
    switch result {
    case .explained, .failed:
      runningId = nil
      cancelRunning = nil
      explain = result
    case .idle, .explaining:
      break
    }
  }
}
