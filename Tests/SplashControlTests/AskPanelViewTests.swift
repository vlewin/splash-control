import Testing

@testable import SplashControl

@Test("explainPart follows the fixed order: text, running explanation, server, failure, button")
func explainPartOrder() {
  let table: [(AskExplain, AskServer, AskExplainPart)] = [
    // An explanation the model already wrote stays, whatever the server does.
    (.explained("Model work kept the GPU busy."), .running,
      .explained("Model work kept the GPU busy.")),
    (.explained("Model work kept the GPU busy."), .stopped,
      .explained("Model work kept the GPU busy.")),
    (.explained("Model work kept the GPU busy."), .loading,
      .explained("Model work kept the GPU busy.")),
    // A running explanation stays, whatever the server does.
    (.explaining(seconds: 25), .running, .explaining(seconds: 25)),
    (.explaining(seconds: 25), .stopped, .explaining(seconds: 25)),
    (.explaining(seconds: 25), .loading, .explaining(seconds: 25)),
    // A stopped server beats a loading one, which beats the idle button.
    (.idle, .stopped, .serverStopped),
    (.idle, .loading, .serverLoading),
    (.idle, .running, .explainButton),
    // A failure is replaced by the server note when the server is down or loading.
    (.failed(.timedOut), .stopped, .serverStopped),
    (.failed(.noAnswer), .stopped, .serverStopped),
    (.failed(.timedOut), .loading, .serverLoading),
    (.failed(.serverError), .loading, .serverLoading),
    // Only a running server shows the failure itself.
    (.failed(.timedOut), .running,
      .failed(
        title: "No explanation after 3 minutes",
        text: "The model did not finish in time. The answer above is complete without it.")),
    (.failed(.noAnswer), .running,
      .failed(
        title: "No explanation",
        text: "The model gave no usable text. The answer above is complete without it.")),
    (.failed(.serverBusy), .running,
      .failed(
        title: "No explanation",
        text: "The server is busy with other requests. The answer above is complete without it.")),
    (.failed(.serverError), .running,
      .failed(
        title: "No explanation",
        text: "The server reported an error. The answer above is complete without it.")),
  ]
  for (explain, server, expected) in table {
    #expect(explainPart(explain: explain, server: server) == expected)
  }
}

@Test("Every failed explain part shows its own title and text")
func failureTexts() {
  #expect(
    failureTitle(.timedOut) == "No explanation after 3 minutes"
      && failureText(.timedOut)
        == "The model did not finish in time. The answer above is complete without it.")
  #expect(
    failureTitle(.noAnswer) == "No explanation"
      && failureText(.noAnswer)
        == "The model gave no usable text. The answer above is complete without it.")
  #expect(
    failureTitle(.serverBusy) == "No explanation"
      && failureText(.serverBusy)
        == "The server is busy with other requests. The answer above is complete without it.")
  #expect(
    failureTitle(.serverError) == "No explanation"
      && failureText(.serverError)
        == "The server reported an error. The answer above is complete without it.")
}

@Test("The opened header is a line while running, a note when loading or stopped")
func openedHeaders() {
  #expect(
    openedPart(server: .running)
      == .line("Pick a question. The app answers it from its own data."))
  #expect(
    openedPart(server: .loading)
      == .note(
        icon: "hourglass", title: "The model is loading",
        text: "The questions below already work. An explanation has to wait."))
  #expect(
    openedPart(server: .stopped)
      == .note(
        icon: "stop.circle", title: "The server is stopped",
        text: "The questions below still work. An explanation needs a running server."))
}

@Test("Each ready question has its own accessibility identifier")
func questionIdentifiers() {
  #expect(questionIdentifier(.slow) == "ask.question.slow")
  #expect(questionIdentifier(.hot) == "ask.question.hot")
  #expect(questionIdentifier(.lastHour) == "ask.question.last-hour")
  #expect(questionIdentifier(.memory) == "ask.question.memory")
}
