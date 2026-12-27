import Combine
import SwiftUI

/// What the Live tab's model-switch banner shows: the model being replaced,
/// the model asked for, the agent that asked, the elapsed seconds and the
/// phase. One of the three phases at a time; the phases replace each other,
/// so the blue (switching/ready) and the orange (failed) banner are never
/// on screen together (docs/mockups/mcp-model-switch.html).
struct MCPBannerState: Equatable {
  enum Phase: Equatable {
    case switching, ready, failed
  }

  let from: String
  let to: String
  let agentName: String
  let elapsed: Int
  let phase: Phase
}

/// The state behind the Live tab's model-switch banner. It draws nothing and
/// talks to no server: one method per transition, the elapsed seconds read
/// from the clock given at init, so a test can drive every state without a
/// running splash. The real switch arrives in a later card; until then only
/// a test moves this object.
@MainActor
final class MCPBannerModel: ObservableObject {
  @Published private(set) var state: MCPBannerState?

  private let now: () -> TimeInterval
  private var startedAt: TimeInterval = 0

  init(now: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 }) {
    self.now = now
  }

  /// A switch started: replaces any banner still on screen, count from zero.
  func begin(from: String, to: String, agent: String) {
    startedAt = now()
    state = MCPBannerState(from: from, to: to, agentName: agent, elapsed: 0, phase: .switching)
  }

  /// Advances the elapsed counter. Only while switching; the result keeps
  /// the frozen time.
  func tick() {
    guard var state, case .switching = state.phase else { return }
    state = MCPBannerState(
      from: state.from, to: state.to, agentName: state.agentName,
      elapsed: Int(now() - startedAt), phase: state.phase)
    self.state = state
  }

  func succeed() {
    guard let state else { return }
    self.state = MCPBannerState(
      from: state.from, to: state.to, agentName: state.agentName, elapsed: state.elapsed,
      phase: .ready)
  }

  func fail() {
    guard let state else { return }
    self.state = MCPBannerState(
      from: state.from, to: state.to, agentName: state.agentName, elapsed: state.elapsed,
      phase: .failed)
  }

  /// The banner is gone (undo, or the user dismissed it).
  func clear() {
    state = nil
  }
}

/// The one banner on the Live tab (DESIGN.md § 2.14 tokens, mockup
/// "Live tab: the one banner stays"). Blue while the switch runs or is ready
/// (`Stop` / `Undo`), orange when the switch failed (`Open log`). Only
/// renders when there is something to say.
struct MCPBannerView: View {
  @Environment(\.uiScale) private var uiScale
  private var f: ScaledFont { ScaledFont(s: uiScale) }

  let state: MCPBannerState
  let onStop: () -> Void
  let onUndo: () -> Void
  let onOpenLog: () -> Void

  var body: some View {
    HStack(alignment: .center, spacing: 10) {
      VStack(alignment: .leading, spacing: 2) {
        title
          .font(f(.body, .medium))
          .foregroundStyle(.primary)
        Text(caption)
          .font(f(.caption))
          .foregroundStyle(.secondary)
      }
      Spacer(minLength: 8)
      button
    }
    .padding(.vertical, 10)
    .padding(.horizontal, 12)
    .background(tint, in: RoundedRectangle(cornerRadius: 12))
    .overlay(
      RoundedRectangle(cornerRadius: 12)
        .stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
  }

  /// Bold model names inside the sentence: the mockup's `<b>` spans.
  private var title: Text {
    switch state.phase {
    case .switching:
      Text("\(state.from) is being replaced by \(state.to)")
    case .ready:
      Text("\(state.to) is running")
    case .failed:
      Text("\(state.to) did not start, \(state.from) is back")
    }
  }

  private var caption: String {
    switch state.phase {
    case .switching:
      return "\(state.agentName) asked for this · \(state.elapsed) s elapsed"
    case .ready:
      return "\(state.agentName) asked for this · back to \(state.from) with one click"
    case .failed:
      return "Splash Control restored your model on its own"
    }
  }

  @ViewBuilder
  private var button: some View {
    switch state.phase {
    case .switching:
      Button("Stop", action: onStop)
    case .ready:
      Button("Undo", action: onUndo)
        .buttonStyle(.borderedProminent)
        .foregroundStyle(.white)
    case .failed:
      Button("Open log", action: onOpenLog)
    }
  }

  /// Blue for switching and ready, orange for the failure (mockup `.banner.on`
  /// and `.banner.warn`; never both at once).
  private var tint: Color {
    state.phase == .failed ? .orange.opacity(0.13) : .accentColor.opacity(0.14)
  }
}

/// Offscreen picture of the three banner states in order
/// (`--snap mcp-banner`); registered in main.swift.
enum MCPBannerSnap {
  static var view: some View {
    VStack(alignment: .leading, spacing: 12) {
      banner(from: "Swift-Qwen4 35B", to: "Qwen3.8 Flash", elapsed: 20, phase: .switching)
      banner(from: "Swift-Qwen4 35B", to: "Qwen3.8 Flash", elapsed: 20, phase: .ready)
      banner(from: "Swift-Qwen4 35B", to: "Qwen3.8 Flash", elapsed: 20, phase: .failed)
    }
    .padding(16)
    .background(Color(nsColor: Surfaces.window))
  }

  private static func banner(
    from: String, to: String, elapsed: Int, phase: MCPBannerState.Phase
  ) -> some View {
    MCPBannerView(
      state: MCPBannerState(
        from: from, to: to, agentName: "Claude Code", elapsed: elapsed,
        phase: phase),
      onStop: {}, onUndo: {}, onOpenLog: {}
    )
  }
}
