import Foundation
import Testing

@testable import SplashControlKit

private struct PromptData: Decodable, Equatable {
  struct Number: Decodable, Equatable {
    let label: String
    let value: String
  }
  struct Facts: Decodable, Equatable {
    let about: String
    let lines: [String]
  }
  let question: String
  let answer: String
  let numbers: [Number]
  let facts: [Facts]
}

/// The rules end with an empty line and the `DATA` line, so the JSON is
/// everything after it. A serialized JSON line never holds a raw newline, so
/// this split cannot cut into the data itself.
private func rulesSection(_ text: String) -> String {
  text.components(separatedBy: "\nDATA\n").first ?? ""
}

private func dataSection(_ text: String) throws -> PromptData {
  let parts = text.components(separatedBy: "\nDATA\n")
  let json = try #require(parts.count == 2 ? parts[1] : nil)
  return try JSONDecoder().decode(PromptData.self, from: Data(json.utf8))
}

private let answer = AskRecorder.Answer(
  sentence: "Decoding is slow, likely because the model is large.",
  numbers: [
    AskRecorder.Number(label: "Last 10 minutes", value: "12 tok/s"),
    AskRecorder.Number(label: "Usual", value: "40 tok/s"),
  ]
)

private let facts = [
  AskConclusions.Group(
    name: "Speed",
    lines: ["Decoding was slow for 3 minutes.", "The cause is not known."]
  ),
  AskConclusions.Group(name: "Memory", lines: ["The limit is 40 GB."]),
]

@Test("DATA carries the question, the answer, its numbers and the facts in order")
func theDataSectionIsTheAppAnswer() throws {
  let data = try dataSection(try AskPrompt.system(question: .slow, answer: answer, facts: facts))
  #expect(data.question == "Why is it slow?")
  #expect(data.answer == "Decoding is slow, likely because the model is large.")
  #expect(
    data.numbers
      == [
        PromptData.Number(label: "Last 10 minutes", value: "12 tok/s"),
        PromptData.Number(label: "Usual", value: "40 tok/s"),
      ]
  )
  #expect(
    data.facts
      == [
        PromptData.Facts(
          about: "Speed",
          lines: ["Decoding was slow for 3 minutes.", "The cause is not known."]
        ),
        PromptData.Facts(about: "Memory", lines: ["The limit is 40 GB."]),
      ]
  )
}

@Test("quotes, a line break and an umlaut in a fact line survive the round trip")
func awkwardFactTextSurvives() throws {
  let awkward = [
    AskConclusions.Group(
      name: "Speed",
      lines: ["Server says \"restart\".", "First line\nsecond line", "Größe is 40.4 GB."]
    )
  ]
  let data = try dataSection(try AskPrompt.system(question: .hot, answer: answer, facts: awkward))
  #expect(
    data.facts
      == [
        PromptData.Facts(
          about: "Speed",
          lines: ["Server says \"restart\".", "First line\nsecond line", "Größe is 40.4 GB."]
        )
      ]
  )
}

@Test("the same input gives the same prompt twice, and the data is one line")
func thePromptIsDeterministic() throws {
  let first = try AskPrompt.system(question: .memory, answer: answer, facts: facts)
  let second = try AskPrompt.system(question: .memory, answer: answer, facts: facts)
  #expect(first == second)
  #expect(try dataSection(first) == dataSection(second))
  #expect(first.components(separatedBy: "\nDATA\n").last?.contains("\n") == false)
}

@Test("before DATA the rules say what may be said and how long the answer is")
func theRulesAreTheWholePromptBeforeData() throws {
  let prompt = try AskPrompt.system(question: .slow, answer: answer, facts: facts)
  #expect(prompt.components(separatedBy: "\n\nDATA\n").count == 2)
  let rules = rulesSection(prompt)
  #expect(rules.contains(#"- "answer" is correct and complete."#) == true)
  #expect(
    rules.contains("Format: two to four sentences of plain text. No heading, no list, no bold text.")
  )
}

@Test("the user line quotes each of the four ready questions")
func theUserLineQuotesEachQuestion() {
  #expect(
    AskPrompt.user(question: .slow)
      == "The question was: \"Why is it slow?\" Explain the app's answer."
  )
  #expect(
    AskPrompt.user(question: .hot)
      == "The question was: \"Why is my Mac hot?\" Explain the app's answer."
  )
  #expect(
    AskPrompt.user(question: .lastHour)
      == "The question was: \"What happened in the last hour?\" Explain the app's answer."
  )
  #expect(
    AskPrompt.user(question: .memory)
      == "The question was: \"Is my memory setting right?\" Explain the app's answer."
  )
}
