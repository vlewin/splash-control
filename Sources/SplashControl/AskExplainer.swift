import Foundation
import SplashControlKit

/// The "Explain" request and the seconds counter shown under it.
///
/// `AskRequest.send` alone cannot keep the panel's promise: the URL timeout
/// only measures silence on the connection, so a server that keeps the socket
/// open and never answers would run forever. The counter is the wall clock that
/// ends the request when the seconds reach `limit`.
@MainActor
enum AskExplainer {
  /// The panel state an outcome maps to. nil for a request the panel already
  /// left: its state was cleared before the answer arrived.
  static func result(of outcome: AskRequest.Outcome) -> AskExplain? {
    switch outcome {
    case .answer(let text):
      return .explained(text)
    case .noAnswer:
      return .failed(.noAnswer)
    case .timedOut:
      return .failed(.timedOut)
    case .serverBusy:
      return .failed(.serverBusy)
    case .serverOff, .failed:
      return .failed(.serverError)
    case .stopped:
      return nil
    }
  }

  /// Runs one explanation: the request through `complete`, and a counter that
  /// reports every whole second since the start. Returns the closure that
  /// stops both; after it neither `tick` nor `report` runs.
  static func start(
    system: String,
    user: String,
    limit: Int = Int(AskRequest.timeout),
    sleep: @escaping () async throws -> Void = { try await Task.sleep(for: .seconds(1)) },
    now: @escaping () -> Date = Date.init,
    complete: @escaping (Data) async throws -> SplashClient.Completion,
    tick: @escaping @MainActor (Int) -> Void,
    report: @escaping @MainActor (AskExplain) -> Void
  ) -> () -> Void {
    let run = Run(report: report)

    run.request = Task { @MainActor in
      run.finish(
        result(of: await AskRequest.send(system: system, question: user, complete: complete)))
    }

    run.counter = Task { @MainActor in
      let started = now()
      while !run.over {
        do {
          try await sleep()
        } catch {
          return  // the counter itself was cancelled with the request
        }
        if run.over { return }
        let seconds = Int(now().timeIntervalSince(started))
        if seconds >= limit {
          run.finish(.failed(.timedOut))
          return
        }
        tick(seconds)
      }
    }

    return { run.finish(nil) }
  }

  /// The two tasks of one explanation and the single report they may make.
  @MainActor
  private final class Run {
    var request: Task<Void, Never>?
    var counter: Task<Void, Never>?
    private var finished = false
    private let report: @MainActor (AskExplain) -> Void

    init(report: @escaping @MainActor (AskExplain) -> Void) {
      self.report = report
    }

    var over: Bool { finished }

    /// Ends the run once. Nothing after this reaches the panel.
    func finish(_ result: AskExplain?) {
      if finished { return }
      finished = true
      request?.cancel()
      counter?.cancel()
      if let result { report(result) }
    }
  }
}
