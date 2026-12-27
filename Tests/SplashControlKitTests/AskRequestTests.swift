import Foundation
import Testing

@testable import SplashControlKit

#if canImport(FoundationNetworking)
  import FoundationNetworking  // Linux: URLError lives here, not in Foundation.
#endif

private func payload(_ data: Data) throws -> [String: Any] {
  try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}

private func decode(_ text: String) throws -> SplashClient.Completion {
  try JSONDecoder().decode(SplashClient.Completion.self, from: Data(text.utf8))
}

@Test("body pins model, budget and both messages, and carries no tools")
func bodyPinsTheSettings() throws {
  let body = try AskRequest.body(system: "sys", question: "why?")
  let sent = try payload(body)
  #expect(sent["model"] as? String == "default")
  #expect(sent["max_tokens"] as? Int == 3000)
  #expect(sent["temperature"] as? Double == 0.2)
  #expect(sent["reasoning_effort"] as? String == "low")
  #expect(sent["stream"] as? Bool == false)
  #expect(sent["tools"] == nil)
  let messages = try #require(sent["messages"] as? [[String: Any]])
  #expect(messages.count == 2)
  #expect(messages[0]["role"] as? String == "system")
  #expect(messages[0]["content"] as? String == "sys")
  #expect(messages[1]["role"] as? String == "user")
  #expect(messages[1]["content"] as? String == "why?")
}

@Test("quotes, line breaks and umlauts survive the body round trip")
func bodyKeepsAwkwardText() throws {
  let question = "Warum ist \"größe\" > 5?\nZweite Zeile"
  let messages = try #require(
    try payload(try AskRequest.body(system: "s", question: question))["messages"]
      as? [[String: Any]])
  #expect(messages.last?["content"] as? String == question)
}

@Test("the request timeout is the 3 minutes the panel promises")
func timeoutMatchesThePromise() {
  #expect(AskRequest.timeout == 180)
}

@Test("the completion request carries the body, the timeout and the key only when there is one")
func completionRequestBuildsTheHeaders() throws {
  let body = Data(#"{"model":"default"}"#.utf8)
  let request = try #require(
    SplashClient.completionRequest(port: 9000, body: body, timeout: 180, apiKey: "test-key")
  )
  #expect(request.url?.absoluteString == "http://127.0.0.1:9000/v1/chat/completions")
  #expect(request.httpMethod == "POST")
  #expect(request.httpBody == body)
  #expect(request.timeoutInterval == 180)
  #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
  #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
  // A key with padding is still one key; nil, "" and blanks mean no key at all,
  // because an empty Bearer header is a refusal rather than an anonymous request.
  #expect(
    SplashClient.completionRequest(port: 9000, body: body, timeout: 60, apiKey: "  test-key  ")?
      .value(forHTTPHeaderField: "Authorization") == "Bearer test-key"
  )
  for key in [nil, "", "  "] {
    #expect(
      SplashClient.completionRequest(port: 9000, body: body, timeout: 60, apiKey: key)?
        .value(forHTTPHeaderField: "Authorization") == nil
    )
  }
}

@Test("a finished answer comes back trimmed, an empty or cut-off one does not")
func outcomeReadsTheFirstChoice() throws {
  #expect(
    try AskRequest.outcome(
      of: decode(#"{"choices":[{"finish_reason":"stop","message":{"content":"  Antwort  "}}]}"#))
      == .answer("Antwort"))
  #expect(
    try AskRequest.outcome(
      of: decode(#"{"choices":[{"finish_reason":"stop","message":{"content":""}}]}"#)) == .noAnswer)
  #expect(
    try AskRequest.outcome(
      of: decode(#"{"choices":[{"finish_reason":"stop","message":{"content":" \n\t "}}]}"#))
      == .noAnswer)
  // A cut-off answer may be missing its limits, so it is not shown at all.
  #expect(
    try AskRequest.outcome(
      of: decode(#"{"choices":[{"finish_reason":"length","message":{"content":"Erste Hälfte"}}]}"#))
      == .noAnswer)
  #expect(try AskRequest.outcome(of: decode(#"{"choices":[]}"#)) == .noAnswer)
  #expect(
    try AskRequest.outcome(
      of: SplashClient.Completion(usage: nil, timings: nil, choices: nil, error: nil)) == .noAnswer)
}

@Test("cancellation reads as stopped, a timeout as timedOut")
func outcomeMapsCancellationAndTimeout() {
  #expect(AskRequest.outcome(of: CancellationError()) == .stopped)
  #expect(AskRequest.outcome(of: URLError(.cancelled)) == .stopped)
  #expect(AskRequest.outcome(of: URLError(.timedOut)) == .timedOut)
}

@Test("a dead or unreachable server reads as serverOff")
func outcomeMapsServerOff() {
  let errors: [Error] = [
    URLError(.cannotConnectToHost), URLError(.networkConnectionLost), URLError(.cannotFindHost),
    URLError(.notConnectedToInternet), SplashClient.SplashError.notReachable,
  ]
  for error in errors {
    #expect(AskRequest.outcome(of: error) == .serverOff)
  }
}

@Test("503 and a busy engine read as serverBusy, the rest as failed")
func outcomeMapsBusyAndFailures() {
  #expect(
    AskRequest.outcome(of: SplashClient.SplashError.completionFailed(status: 503, message: nil))
      == .serverBusy)
  #expect(AskRequest.outcome(of: SplashClient.SplashError.engineBusy) == .serverBusy)
  #expect(
    AskRequest.outcome(
      of: SplashClient.SplashError.completionFailed(status: 400, message: "no vision"))
      == .failed("400: no vision")
  )
  #expect(
    AskRequest.outcome(of: SplashClient.SplashError.badStatus)
      == .failed(SplashClient.SplashError.badStatus.localizedDescription)
  )
}

@Test("send hands the body to complete and returns its answer")
func sendReturnsTheAnswer() async throws {
  var seen: Data?
  let outcome = await AskRequest.send(system: "sys", question: "why?") { data in
    seen = data
    return try decode(#"{"choices":[{"finish_reason":"stop","message":{"content":"Antwort"}}]}"#)
  }
  #expect(outcome == .answer("Antwort"))
  #expect(try payload(try #require(seen))["model"] as? String == "default")
}

@Test("a cancelled task reports stopped, even when the fake ignores the cancel")
func sendReportsStopWhenCancelled() async throws {
  let task = Task<AskRequest.Outcome, Never> {
    await AskRequest.send(system: "sys", question: "why?") { _ in
      try? await Task.sleep(nanoseconds: 30_000_000)
      return try decode(
        #"{"choices":[{"finish_reason":"stop","message":{"content":"späte Antwort"}}]}"#)
    }
  }
  try? await Task.sleep(nanoseconds: 5_000_000)
  task.cancel()
  #expect(await task.value == .stopped)
}
