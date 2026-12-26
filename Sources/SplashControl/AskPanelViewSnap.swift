import SplashControlKit
import SwiftUI

/// Offscreen snapshots of `AskPanelView`: the nine panel states in a 3x3 grid
/// and the long last-hour answer next to the same panel at 150 % zoom.
/// Registered at launch from main.swift.
enum AskPanelViewSnap {
  static var view: some View {
    VStack(alignment: .leading, spacing: 20) {
      HStack(alignment: .top, spacing: 16) {
        panel("1 · Opened", opened(.running))
        panel("2 · Opened, model is loading", opened(.loading))
        panel("3 · Opened, server stopped", opened(.stopped))
      }
      HStack(alignment: .top, spacing: 16) {
        panel("4 · Answer", answer(.hot, hotAnswer, .idle, .running))
        panel("5 · Explaining", answer(.hot, hotAnswer, .explaining(seconds: 25), .running))
        panel("6 · Explained", answer(.hot, hotAnswer, .explained(explanation), .running))
      }
      HStack(alignment: .top, spacing: 16) {
        panel(
          "7 · No explanation",
          answer(.hot, hotAnswer, .failed(.timedOut), .running))
        panel(
          "8 · Server stopped",
          answer(.slow, slowAnswer, .idle, .stopped))
        panel(
          "9 · Model is loading",
          answer(.hot, hotAnswer, .idle, .loading))
      }
    }
    .padding(16)
    .background(Color(nsColor: Surfaces.window))
  }

  static var long: some View {
    HStack(alignment: .top, spacing: 16) {
      lastHour(scale: 1)
      lastHour(scale: 1.5)
    }
    .padding(16)
    .background(Color(nsColor: Surfaces.window))
  }

  private static let hotAnswer = AskRecorder.Answer(
    sentence: "Your Mac is hot, level 2 Heavy. The likely reason is model work.",
    numbers: [
      AskRecorder.Number(label: "Heat level", value: "2 of 4, Heavy"),
      AskRecorder.Number(label: "Requests running while hot", value: "84 %"),
    ])

  private static let slowAnswer = AskRecorder.Answer(
    sentence: "The server is stopped, so there is no speed right now.",
    numbers: [AskRecorder.Number(label: "Usual", value: "151 tok/s")])

  private static let explanation =
    "Requests were running for 84 % of the time the Mac was hot. That is why model "
    + "work is the likely reason. Other apps and the room temperature were not measured."

  private static let eventRows =
    [AskRecorder.Number(label: "1 earlier event", value: "not shown")]
    + (41...48).map {
      AskRecorder.Number(label: String(format: "09:%02d", $0), value: "server stopped")
    }

  private static let longExplanation =
    "The server stopped at 09:48 after the last request finished. Nothing else "
    + "happened in that hour: no model switch, no memory limit hit, no crash. The "
    + "speed before the stop was normal for the loaded model, so the drop you see "
    + "comes from the server being off, not from the machine."

  private static func opened(_ server: AskServer) -> AskPanelView {
    AskPanelView(
      question: nil,
      answer: nil,
      explain: .idle,
      server: server,
      onAsk: { _ in },
      onExplain: {},
      onStop: {},
      onStartServer: {},
      onNew: {},
      onClose: {}
    )
  }

  private static func answer(
    _ question: AskRecorder.Question, _ answer: AskRecorder.Answer,
    _ explain: AskExplain, _ server: AskServer
  ) -> AskPanelView {
    AskPanelView(
      question: question,
      answer: answer,
      explain: explain,
      server: server,
      onAsk: { _ in },
      onExplain: {},
      onStop: {},
      onStartServer: {},
      onNew: {},
      onClose: {}
    )
  }

  private static let longSentence =
    "9 events were recorded in the last hour, the last one at 09:48: server stopped."

  private static func lastHour(scale: CGFloat) -> some View {
    panel(
      "Last hour at \(Int(scale * 100)) %",
      AskPanelView(
        question: .lastHour,
        answer: AskRecorder.Answer(sentence: longSentence, numbers: eventRows),
        explain: .explained(longExplanation),
        server: .running,
        onAsk: { _ in },
        onExplain: {},
        onStop: {},
        onStartServer: {},
        onNew: {},
        onClose: {}
      ),
      scale: scale
    )
  }

  private static func panel(
    _ title: String, _ view: AskPanelView, scale: CGFloat = 1
  ) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
      view
        .environment(\.uiScale, scale)
        .frame(width: 320 * scale, height: 470 * scale)
        .overlay(Rectangle().stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
    }
  }
}
