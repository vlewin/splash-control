import Foundation

/// The two messages for "Explain" (issue #129): the rules the local model must
/// follow and the answer the app already worked out, as data it may only restate.
/// No UI, no network, no model call.
public enum AskPrompt {
  /// Every line the model is allowed to use, plus what it must never add.
  private static let rules = """
    You are the Ask panel of Splash Control, a Mac app that runs a local AI model server called Splash. The app has already answered its owner's question. You explain that answer.
    Rules:
    - "answer" is correct and complete. Do not contradict it, do not correct it and do not repeat it word for word.
    - Use only the DATA below. "facts" holds finished lines from the app: what is known, what is not known and what can be done. Use only the lines that belong to the question.
    - A reason, a judgement, an effect or advice may be stated only if a line in "facts" or "answer" says it, with the same direction and the same certainty. "Likely" stays likely.
    - If the line says "not known", "not proven", "not recorded", "not measured" or "not worked out", say exactly that. Do not name a possible reason, do not hint at one, and do not say that something is ruled out.
    - Do not calculate and do not sort: no new sums, differences, durations or orders. Copy numbers and times as they are.
    - Two things at the same time do not prove that one caused the other.
    - Plain, short English. Explain technical words.
    Format: two to four sentences of plain text. No heading, no list, no bold text.
    """

  private struct Number: Encodable {
    let label: String
    let value: String
  }

  private struct Facts: Encodable {
    let about: String
    let lines: [String]
  }

  private struct Payload: Encodable {
    let question: String
    let answer: String
    let numbers: [Number]
    let facts: [Facts]
  }

  /// The system message: the rules, an empty line, then `DATA` and one line of
  /// JSON. Sorted keys and no slash escaping make the text identical for the
  /// same input, so a repeat of the same question sends the same prompt.
  public static func system(
    question: AskRecorder.Question,
    answer: AskRecorder.Answer,
    facts: [AskConclusions.Group]
  ) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let json = try encoder.encode(
      Payload(
        question: question.title,
        answer: answer.sentence,
        numbers: answer.numbers.map { Number(label: $0.label, value: $0.value) },
        facts: facts.map { Facts(about: $0.name, lines: $0.lines) }
      )
    )
    return rules + "\n\nDATA\n" + String(decoding: json, as: UTF8.self)
  }

  public static func user(question: AskRecorder.Question) -> String {
    "The question was: \"\(question.title)\" Explain the app's answer."
  }
}
