import Testing

@testable import SplashControl

private let allStates: [AskFieldState] = [
  .opened,
  .working(question: "Why is it slow?", seconds: 25),
  .answered(
    question: "Why is it slow?",
    sentence: "Speed dropped at 09:43.",
    numbers: [AskFieldNumber(label: "Speed", value: "42 tok/s")]),
  .failed(question: "Why is it slow?"),
  .loading,
  .stopped,
]

@Test("Text field is shown in every state except stopped")
func textFieldVisibility() {
  for state in allStates {
    let expected = state != .stopped
    #expect(state.showsTextField == expected)
  }
}

@Test("Sending requires non-empty trimmed text and opened, answered, or failed state")
func sendingAvailability() {
  let sendableTexts = ["Why?", "  Why?\n "]
  let emptyTexts = ["", "   ", "\n\t "]

  for state in allStates {
    let allowsState: Bool
    switch state {
    case .opened, .answered, .failed:
      allowsState = true
    case .working, .loading, .stopped:
      allowsState = false
    }

    for text in sendableTexts {
      #expect(state.canSend(text: text) == allowsState)
    }
    for text in emptyTexts {
      #expect(state.canSend(text: text) == false)
    }
  }
}

@Test("Return in the field sends only when sending is possible")
func submitBehavior() {
  for state in allStates {
    var sentForValid = 0
    state.submit(text: "Why is it slow?") { sentForValid += 1 }
    let expectedValid: Int
    switch state {
    case .opened, .answered, .failed:
      expectedValid = 1
    case .working, .loading, .stopped:
      expectedValid = 0
    }
    #expect(sentForValid == expectedValid)

    var sentForBlank = 0
    state.submit(text: "   \n") { sentForBlank += 1 }
    #expect(sentForBlank == 0)
  }
}

@Test("Stop exists only in working")
func stopVisibility() {
  for state in allStates {
    let expected: Bool
    if case .working = state { expected = true } else { expected = false }
    #expect(state.showsStopButton == expected)
  }
}

@Test("Try Again exists only in failed")
func retryVisibility() {
  for state in allStates {
    let expected: Bool
    if case .failed = state { expected = true } else { expected = false }
    #expect(state.showsRetryButton == expected)
  }
}

@Test("New-question button is shown only in working, answered, and failed")
func newQuestionVisibility() {
  for state in allStates {
    let expected: Bool
    switch state {
    case .working, .answered, .failed:
      expected = true
    case .opened, .loading, .stopped:
      expected = false
    }
    #expect(state.showsNewButton == expected)
  }
}

@Test("Start Server is shown only while the server is stopped")
func startServerVisibility() {
  for state in allStates {
    #expect(state.showsStartButton == (state == .stopped))
  }
}
