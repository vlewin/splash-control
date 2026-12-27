import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking  // Linux: URLError lives here, not in Foundation.
#endif

/// One question from the Ask panel (issue #129): a JSON chat-completions body,
/// the request through an injected `complete`, and one outcome for the UI.
/// No prompt wording, no UI, no network of its own.
public enum AskRequest {
  /// The panel promises "No explanation after 3 minutes", so the request has
  /// to end right there: a prose answer from a local model needs far more than
  /// the 4 s of a poll request, and anything past 180 s is already too late.
  public static let timeout: TimeInterval = 180

  private struct Message: Encodable {
    let role: String
    let content: String
  }

  private struct Payload: Encodable {
    let model = "default"
    let maxTokens = 3000
    let temperature = 0.2
    let reasoningEffort = "low"
    let stream = false
    let messages: [Message]

    enum CodingKeys: String, CodingKey {
      case model
      case maxTokens = "max_tokens"
      case temperature
      case reasoningEffort = "reasoning_effort"
      case stream
      case messages
    }
  }

  /// The request body. No `tools`: a question about the server must not give
  /// the model the means to change it.
  public static func body(system: String, question: String) throws -> Data {
    try JSONEncoder().encode(
      Payload(
        messages: [
          Message(role: "system", content: system), Message(role: "user", content: question),
        ]
      )
    )
  }

  public enum Outcome: Equatable {
    case answer(String)
    /// Nothing to show: empty, blank, or cut off by `max_tokens`.
    case noAnswer
    case timedOut
    case serverOff
    case serverBusy
    case stopped
    case failed(String)
  }

  /// `complete` is `SplashClient.complete(port:body:timeout:)` in the app and a
  /// fake in tests, so nothing here touches the network.
  public static func send(
    system: String,
    question: String,
    complete: @escaping (Data) async throws -> SplashClient.Completion
  ) async -> Outcome {
    let payload: Data
    do {
      payload = try body(system: system, question: question)
    } catch {
      return Task.isCancelled ? .stopped : .failed(error.localizedDescription)
    }
    let result: Outcome
    do {
      result = outcome(of: try await complete(payload))
    } catch {
      result = outcome(of: error)
    }
    // A cancel wins over whatever the request ended up doing: the panel is
    // gone, so the answer has no reader.
    return Task.isCancelled ? .stopped : result
  }

  /// The first choice's text, trimmed. A cut-off answer is `.noAnswer` rather
  /// than a half sentence, because it may be missing its limits.
  public static func outcome(of completion: SplashClient.Completion) -> Outcome {
    guard
      let choice = completion.choices?.first,
      let text = choice.message?.content?.trimmingCharacters(in: .whitespacesAndNewlines),
      !text.isEmpty,
      choice.finishReason != "length"
    else { return .noAnswer }
    return .answer(text)
  }

  public static func outcome(of error: Error) -> Outcome {
    if error is CancellationError { return .stopped }
    if let error = error as? URLError {
      switch error.code {
      case .cancelled: return .stopped
      case .timedOut: return .timedOut
      case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .notConnectedToInternet:
        return .serverOff
      default: break
      }
    }
    if let error = error as? SplashClient.SplashError {
      switch error {
      case .notReachable: return .serverOff
      case .engineBusy: return .serverBusy
      case .completionFailed(let status, _) where status == 503:
        // The server is up but full, recovering or shutting down.
        return .serverBusy
      default: break
      }
    }
    return .failed(error.localizedDescription)
  }
}
