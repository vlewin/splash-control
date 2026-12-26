import SwiftUI

/// Offscreen snapshot of `AskFieldView` across all six states, matching the
/// 3x2 grid in `AskPanelSnap.explain`. Registered at launch from `main.swift`.
enum AskFieldSnap {
  static var view: some View {
    VStack(alignment: .leading, spacing: 20) {
      HStack(alignment: .top, spacing: 16) {
        panel("1 · Opened", .opened)
        panel(
          "2 · Working on an answer",
          .working(question: "Why is it slow?", seconds: 25))
        panel(
          "3 · Answer",
          .answered(
            question: "What came first this morning, the heat or the slow speed?",
            sentence:
              "The heat came first, at 09:32. The speed fell below usual at 09:43. This does not prove that the heat was the reason.",
            numbers: [
              AskFieldNumber(label: "Heat level 1, Moderate", value: "09:32"),
              AskFieldNumber(label: "Speed below usual", value: "09:43"),
            ]))
      }
      HStack(alignment: .top, spacing: 16) {
        panel("4 · No answer", .failed(question: "What happened in the last hour?"))
        panel("5 · Model is loading", .loading)
        panel("6 · Server stopped", .stopped)
      }
    }
    .padding(16)
    .background(Color(nsColor: Surfaces.window))
  }

  private static func panel(_ title: String, _ state: AskFieldState) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
      AskFieldView(
        state: state,
        text: .constant(""),
        onSend: {},
        onStop: {},
        onRetry: {},
        onStart: {},
        onNew: {},
        onClose: {}
      )
      .frame(width: 320, height: 470)
      .overlay(Rectangle().stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
    }
  }
}
