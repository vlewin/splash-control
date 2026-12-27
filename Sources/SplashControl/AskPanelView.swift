import SplashControlKit
import SwiftUI

/// Server state the Ask panel shows.
enum AskServer: Equatable, Sendable {
  case running
  case loading
  case stopped
}

/// Why the model gave no explanation.
enum AskExplainFailure: Equatable, Sendable {
  case timedOut
  case noAnswer
  case serverBusy
  case serverError
}

/// State of the explanation under an answer.
enum AskExplain: Equatable, Sendable {
  case idle
  case explaining(seconds: Int)
  case explained(String)
  case failed(AskExplainFailure)
}

/// The part the panel draws below the numbers, decided by `explainPart`.
enum AskExplainPart: Equatable, Sendable {
  case explained(String)
  case explaining(seconds: Int)
  case serverStopped
  case serverLoading
  case failed(title: String, text: String)
  case explainButton
}

/// What the panel shows above the ready questions: one line, or a note.
enum AskOpenedPart: Equatable, Sendable {
  case line(String)
  case note(icon: String, title: String, text: String)
}

/// One pure decision, first match wins: an explanation the model already wrote
/// survives a stopped or loading server, a running explanation survives too,
/// then the server state, then a failure, then the idle button.
func explainPart(explain: AskExplain, server: AskServer) -> AskExplainPart {
  switch explain {
  case .explained(let text):
    return .explained(text)
  case .explaining(let seconds):
    return .explaining(seconds: seconds)
  case .idle:
    break
  case .failed(let failure):
    switch server {
    case .stopped:
      return .serverStopped
    case .loading:
      return .serverLoading
    case .running:
      return .failed(title: failureTitle(failure), text: failureText(failure))
    }
  }
  switch server {
  case .stopped:
    return .serverStopped
  case .loading:
    return .serverLoading
  case .running:
    return .explainButton
  }
}

func failureTitle(_ failure: AskExplainFailure) -> String {
  switch failure {
  case .timedOut: return "No explanation after 3 minutes"
  case .noAnswer: return "No explanation"
  case .serverBusy: return "No explanation"
  case .serverError: return "No explanation"
  }
}

func failureText(_ failure: AskExplainFailure) -> String {
  switch failure {
  case .timedOut:
    return "The model did not finish in time. The answer above is complete without it."
  case .noAnswer:
    return "The model gave no usable text. The answer above is complete without it."
  case .serverBusy:
    return "The server is busy with other requests. The answer above is complete without it."
  case .serverError:
    return "The server reported an error. The answer above is complete without it."
  }
}

func openedPart(server: AskServer) -> AskOpenedPart {
  switch server {
  case .running:
    return .line("Pick a question. The app answers it from its own data.")
  case .loading:
    return .note(
      icon: "hourglass", title: "The model is loading",
      text: "The questions below already work. An explanation has to wait.")
  case .stopped:
    return .note(
      icon: "stop.circle", title: "The server is stopped",
      text: "The questions below still work. An explanation needs a running server.")
  }
}

func questionIdentifier(_ question: AskRecorder.Question) -> String {
  switch question {
  case .slow: return "ask.question.slow"
  case .hot: return "ask.question.hot"
  case .lastHour: return "ask.question.last-hour"
  case .memory: return "ask.question.memory"
  }
}

/// The Ask panel: four ready questions, an answer, and the explanation under it.
/// Draw-only: it holds no state and starts no work, and is not yet placed in a
/// window.
struct AskPanelView: View {
  let question: AskRecorder.Question?
  let answer: AskRecorder.Answer?
  let explain: AskExplain
  let server: AskServer
  let onAsk: (AskRecorder.Question) -> Void
  let onExplain: () -> Void
  let onStop: () -> Void
  let onStartServer: () -> Void
  let onNew: () -> Void
  let onClose: () -> Void

  @Environment(\.uiScale) private var uiScale
  private var f: ScaledFont { ScaledFont(s: uiScale) }

  var body: some View {
    VStack(alignment: .leading, spacing: 12 * uiScale) {
      header.padding(.horizontal, 16 * uiScale)
      ScrollView {
        VStack(alignment: .leading, spacing: 12 * uiScale) {
          content
        }
        .padding(.horizontal, 16 * uiScale)
        .padding(.bottom, 16 * uiScale)
      }
    }
    .padding(.top, 16 * uiScale)
    .frame(width: 320 * uiScale)
    .frame(maxHeight: .infinity, alignment: .top)
  }

  private var header: some View {
    HStack(spacing: 10) {
      Text("Ask").font(f(.title3, .semibold))
      Spacer()
      if question != nil {
        Button(action: onNew) {
          Image(systemName: "square.and.pencil").font(f(.body)).foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("New question")
        .accessibilityIdentifier("ask.new")
      }
      Button(action: onClose) {
        Image(systemName: "xmark").font(f(.body)).foregroundStyle(.secondary)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Close")
      .accessibilityIdentifier("ask.close")
    }
  }

  @ViewBuilder private var content: some View {
    if let question {
      questionBubble(question.title, f: f)
      if let answer {
        card {
          bodyText(answer.sentence, f: f, weight: .semibold)
          if !answer.numbers.isEmpty {
            Divider()
            sectionHeader("Numbers used", f: f)
            ForEach(Array(answer.numbers.enumerated()), id: \.offset) { _, row in
              factRow(row.label, row.value, f: f)
            }
          }
          Divider()
          explainContent(explainPart(explain: explain, server: server))
        }
      }
    } else {
      openedContent
    }
  }

  @ViewBuilder private var openedContent: some View {
    switch openedPart(server: server) {
    case .line(let text):
      Text(text)
        .font(f(.callout))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    case .note(let icon, let title, let text):
      note(icon, .secondary, title, text, f: f)
      if server == .stopped {
        actionButton("Start Server", f: f, action: onStartServer)
          .accessibilityIdentifier("ask.start-server")
      }
    }
    VStack(alignment: .leading, spacing: 8 * uiScale) {
      ForEach(AskRecorder.Question.allCases, id: \.self) { q in
        questionRow(q)
      }
    }
  }

  private func questionRow(_ question: AskRecorder.Question) -> some View {
    Button(action: { onAsk(question) }) {
      HStack {
        Text(question.title).font(f(.callout))
        Spacer()
        Image(systemName: "chevron.right")
          .font(f(.caption2))
          .foregroundStyle(.tertiary)
      }
      .padding(.horizontal, 10 * uiScale)
      .padding(.vertical, 8 * uiScale)
      .background(Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
      .contentShape(RoundedRectangle(cornerRadius: 8))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(question.title)
    .accessibilityIdentifier(questionIdentifier(question))
  }

  @ViewBuilder private func explainContent(_ part: AskExplainPart) -> some View {
    switch part {
    case .explained(let text):
      sectionHeader("Explanation", f: f)
      bodyText(text, f: f)
      modelNote(f: f)
    case .explaining(let seconds):
      HStack(spacing: 8) {
        Image(systemName: "hourglass").font(f(.body)).foregroundStyle(.secondary)
        Text("Explaining… \(seconds) s")
          .font(f(.callout))
          .monospacedDigit()
          .foregroundStyle(.secondary)
        Spacer()
        actionButton("Stop", f: f, action: onStop).accessibilityIdentifier("ask.stop")
      }
    case .serverStopped:
      note(
        "stop.circle", .secondary, "No explanation right now",
        "It is written by the model on this Mac, which needs a running server.", f: f)
      actionButton("Start Server", f: f, action: onStartServer)
        .accessibilityIdentifier("ask.start-server")
    case .serverLoading:
      note(
        "hourglass", .secondary, "No explanation right now",
        "The model is still loading.", f: f)
    case .failed(let title, let text):
      note("exclamationmark.triangle.fill", .orange, title, text, f: f)
      actionButton("Try Again", f: f, action: onExplain).accessibilityIdentifier("ask.retry")
    case .explainButton:
      actionButton("Explain", f: f, action: onExplain).accessibilityIdentifier("ask.explain")
    }
  }
}
