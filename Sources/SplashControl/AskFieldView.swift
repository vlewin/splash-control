import SwiftUI

struct AskFieldNumber: Equatable, Sendable {
  let label: String
  let value: String
}

enum AskFieldState: Equatable, Sendable {
  case opened
  case working(question: String, seconds: Int)
  case answered(question: String, sentence: String, numbers: [AskFieldNumber])
  case failed(question: String)
  case loading
  case stopped

  var showsTextField: Bool {
    switch self {
    case .stopped:
      return false
    case .opened, .working, .answered, .failed, .loading:
      return true
    }
  }

  var allowsSending: Bool {
    switch self {
    case .opened, .answered, .failed:
      return true
    case .working, .loading, .stopped:
      return false
    }
  }

  func canSend(text: String) -> Bool {
    allowsSending && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  func submit(text: String, onSend: () -> Void) {
    guard canSend(text: text) else { return }
    onSend()
  }

  var showsStopButton: Bool {
    if case .working = self { return true }
    return false
  }

  var showsRetryButton: Bool {
    if case .failed = self { return true }
    return false
  }

  var showsStartButton: Bool {
    self == .stopped
  }

  var showsNewButton: Bool {
    switch self {
    case .working, .answered, .failed:
      return true
    case .opened, .loading, .stopped:
      return false
    }
  }
}

struct AskFieldView: View {
  let state: AskFieldState
  @Binding var text: String
  let onSend: () -> Void
  let onStop: () -> Void
  let onRetry: () -> Void
  let onStart: () -> Void
  let onNew: () -> Void
  let onClose: () -> Void

  @Environment(\.uiScale) private var uiScale
  private var f: ScaledFont { ScaledFont(s: uiScale) }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 10) {
        Text("Ask").font(f(.title3, .semibold))
        Spacer()
        if state.showsNewButton {
          Button(action: onNew) {
            Image(systemName: "square.and.pencil").foregroundStyle(.secondary)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("New question")
        }
        Button(action: onClose) {
          Image(systemName: "xmark").foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
      }
      content
      Spacer(minLength: 0)
      if state.showsTextField {
        input
      }
    }
    .padding(16)
    .frame(width: 320)
    .frame(maxHeight: .infinity, alignment: .top)
  }

  @ViewBuilder private var content: some View {
    switch state {
    case .opened:
      Text("Ask about speed, heat, memory or settings.")
        .font(f(.callout))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    case .working(let question, let seconds):
      questionBubble(question, f: f)
      HStack(spacing: 8) {
        Image(systemName: "hourglass").foregroundStyle(.secondary)
        Text("Working on an answer… \(seconds) s")
          .font(f(.callout))
          .foregroundStyle(.secondary)
          .monospacedDigit()
        Spacer()
        if state.showsStopButton {
          actionButton("Stop", f: f, action: onStop)
        }
      }
    case .answered(let question, let sentence, let numbers):
      questionBubble(question, f: f)
      card {
        bodyText(sentence, f: f)
        if !numbers.isEmpty {
          Divider()
          sectionHeader("Numbers used", f: f)
          ForEach(Array(numbers.enumerated()), id: \.offset) { _, row in
            factRow(row.label, row.value, f: f)
          }
        }
        Divider()
        modelNote(f: f)
      }
    case .failed(let question):
      questionBubble(question, f: f)
      note(
        "exclamationmark.triangle.fill", .orange, "No answer after 3 minutes",
        "The model did not finish in time.", f: f)
      if state.showsRetryButton {
        actionButton("Try Again", f: f, action: onRetry)
      }
    case .loading:
      note(
        "hourglass", .secondary, "The model is loading",
        "You can ask as soon as it is ready.", f: f)
    case .stopped:
      note(
        "stop.circle", .secondary, "The server is stopped",
        "Answers to your own questions come from the model on this Mac, so they need a running server.",
        f: f
      )
      if state.showsStartButton {
        actionButton("Start Server", f: f, action: onStart)
      }
    }
  }

  private var input: some View {
    let canSend = state.canSend(text: text)
    return VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        // Drawn here because a coloured `prompt:` loses its colour in builds
        // against the macOS 26 SDK and falls back to a darker grey.
        TextField("Ask a question", text: $text, prompt: Text(verbatim: ""))
          .textFieldStyle(.plain)
          .font(f(.callout))
          .onSubmit {
            state.submit(text: text, onSend: onSend)
          }
          .overlay(alignment: .leading) {
            if text.isEmpty {
              Text("Ask a question")
                .font(f(.callout))
                .foregroundStyle(.tertiary)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
          }
        Button(action: onSend) {
          Image(systemName: "arrow.up.circle.fill")
            .font(.title3)
            // A disabled plain button dims its label by half: `.secondary` ends
            // up at the `.tertiary` tone of the design.
            .foregroundStyle(canSend ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
        }
        .buttonStyle(.plain)
        .disabled(!canSend)
        .accessibilityLabel("Send")
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
      .overlay(
        RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.15), lineWidth: 0.5))
      Text("Runs on your local model. It can read data but change nothing.")
        .font(f(.caption))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}
