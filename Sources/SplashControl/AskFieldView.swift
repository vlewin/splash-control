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

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 10) {
        Text("Ask").font(.title3.weight(.semibold))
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
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    case .working(let question, let seconds):
      questionBubble(question)
      HStack(spacing: 8) {
        Image(systemName: "hourglass").foregroundStyle(.secondary)
        Text("Working on an answer… \(seconds) s")
          .font(.callout)
          .foregroundStyle(.secondary)
          .monospacedDigit()
        Spacer()
        if state.showsStopButton {
          actionButton("Stop", action: onStop)
        }
      }
    case .answered(let question, let sentence, let numbers):
      questionBubble(question)
      card {
        bodyText(sentence)
        if !numbers.isEmpty {
          Divider()
          sectionHeader("Numbers used")
          ForEach(Array(numbers.enumerated()), id: \.offset) { _, row in
            factRow(row.label, row.value)
          }
        }
        Divider()
        modelNote
      }
    case .failed(let question):
      questionBubble(question)
      note(
        "exclamationmark.triangle.fill", .orange, "No answer after 3 minutes",
        "The model did not finish in time.")
      if state.showsRetryButton {
        actionButton("Try Again", action: onRetry)
      }
    case .loading:
      note(
        "hourglass", .secondary, "The model is loading",
        "You can ask as soon as it is ready.")
    case .stopped:
      note(
        "stop.circle", .secondary, "The server is stopped",
        "Answers to your own questions come from the model on this Mac, so they need a running server."
      )
      if state.showsStartButton {
        actionButton("Start Server", action: onStart)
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
          .font(.callout)
          .onSubmit {
            state.submit(text: text, onSend: onSend)
          }
          .overlay(alignment: .leading) {
            if text.isEmpty {
              Text("Ask a question")
                .font(.callout)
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
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func questionBubble(_ text: String) -> some View {
    HStack {
      Spacer(minLength: 40)
      Text(text)
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
    }
  }

  private func note(_ icon: String, _ color: Color, _ title: String, _ text: String) -> some View {
    HStack(alignment: .top, spacing: 8) {
      Image(systemName: icon).foregroundStyle(color)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.callout.weight(.semibold))
        Text(text)
          .font(.callout)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  private func bodyText(_ text: String) -> some View {
    Text(text)
      .font(.callout)
      .fixedSize(horizontal: false, vertical: true)
  }

  private var modelNote: some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      Image(systemName: "sparkles")
      Text("Written by your local model. It can be wrong.")
        .fixedSize(horizontal: false, vertical: true)
    }
    .font(.caption)
    .foregroundStyle(.secondary)
  }

  private func sectionHeader(_ text: String) -> some View {
    Text(text.uppercased())
      .font(.caption2.weight(.bold))
      .foregroundStyle(.secondary)
  }

  private func factRow(_ label: String, _ value: String) -> some View {
    HStack {
      Text(label).foregroundStyle(.secondary)
      Spacer()
      Text(value).monospacedDigit()
    }
    .font(.callout)
  }

  private func actionButton(_ title: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title)
        .font(.callout.weight(.medium))
        .foregroundStyle(Color.primary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(RoundedRectangle(cornerRadius: 8))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(title)
  }

  private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
    VStack(alignment: .leading, spacing: 8, content: content)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(16)
      .background(.surfaceCard, in: RoundedRectangle(cornerRadius: 12))
      .overlay(
        RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.06), lineWidth: 0.5))
  }
}
