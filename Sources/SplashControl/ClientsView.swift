import SwiftUI

/// Local processes connected to the splash port. Read-only: the data is
/// published by `CallerMonitor` from the poll loop, never read from a view
/// getter (ARCHITECTURE.md §2, BUG-17).
struct ClientsView: View {
  @ObservedObject var monitor: CallerMonitor
  @ObservedObject var config: ConfigStore

  @Environment(\.uiScale) private var uiScale
  private var f: ScaledFont { ScaledFont(s: uiScale) }
  private static let shown = 8

  @State private var pending: CallerInfo?
  @State private var pendingSession: OpenCodeSession?
  @State private var feedback: String?
  @State private var sessionFeedback: String?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        card("Active callers") {
          Text(
            "Local processes connected to port \(config.config.port). "
              + "Refreshed every \(Int(config.config.pollIntervalSec)) s."
          )
          .font(f(.caption))
          .foregroundStyle(.secondary)

          if monitor.callers.isEmpty {
            Text("No local callers connected")
              .font(f(.caption))
              .foregroundStyle(.tertiary)
              .frame(maxWidth: .infinity, alignment: .leading)
          } else {
            ForEach(Array(monitor.callers.prefix(Self.shown))) { caller in
              HStack(spacing: 8) {
                Text(String(caller.pid))
                  .font(f(.caption2, design: .monospaced))
                  .frame(width: 52, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                  let prefix =
                    (caller.sessionID == nil ? "" : "OpenCode › ")
                    + (caller.lineage.isEmpty
                      ? "" : caller.lineage.joined(separator: " › ") + " › ")
                  Text("\(Text(prefix).foregroundStyle(.secondary))\(caller.process)")
                    .font(f(.caption))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(prefix + caller.process)
                  Text(subtitle(for: caller))
                    .font(f(.caption2, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .help("Started \(caller.started)")
                }
                Spacer(minLength: 4)
                Text("\(caller.connections)")
                  .font(f(.caption2, design: .monospaced))
                  .foregroundStyle(.secondary)
                  .frame(width: 24, alignment: .trailing)
                GhostIconButton(
                  symbol: "stop.fill", font: f,
                  help: "Terminate PID \(caller.pid) (\(caller.process))"
                ) {
                  pending = caller
                }
              }
            }
            if monitor.callers.count > Self.shown {
              Text("+\(monitor.callers.count - Self.shown) more")
                .font(f(.caption2))
                .foregroundStyle(.tertiary)
            }
          }
          if let feedback {
            Text(feedback)
              .font(f(.caption2))
              .foregroundStyle(.secondary)
          }
        }

        openCodeSessionsCard
      }
      .padding(16)
    }
    .frame(minWidth: 760)
    .reportContentHeight("clients")
    .task(id: config.config.port) {
      await monitor.refresh(port: config.config.port)
    }
    .confirmationDialog(
      "Terminate caller?",
      isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
      presenting: pending
    ) { caller in
      Button("Terminate", role: .destructive) {
        pending = nil
        terminate(caller)
      }
      Button("Cancel", role: .cancel) {}
    } message: { caller in
      Text(
        "Send SIGTERM to PID \(caller.pid) (\(caller.process))? "
          + "The process will exit; this cannot be undone."
      )
    }
    .confirmationDialog(
      "Interrupt OpenCode session?",
      isPresented: Binding(
        get: { pendingSession != nil }, set: { if !$0 { pendingSession = nil } }),
      presenting: pendingSession
    ) { session in
      Button("Interrupt", role: .destructive) {
        pendingSession = nil
        interrupt(session)
      }
      Button("Cancel", role: .cancel) {}
    } message: { session in
      Text(
        "Interrupt \"\(sessionTitle(session))\"? Only this session stops its current turn; "
          + "the OpenCode daemon stays running."
      )
    }
  }

  @ViewBuilder
  private var openCodeSessionsCard: some View {
    card("OpenCode sessions") {
      Text(
        "Active OpenCode sessions targeting Splash on port \(String(config.config.port))."
      )
      .font(f(.caption))
      .foregroundStyle(.secondary)

      if monitor.openCodeSessions.isEmpty {
        Text("No active OpenCode sessions targeting port \(String(config.config.port))")
          .font(f(.caption))
          .foregroundStyle(.tertiary)
          .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        ForEach(Array(monitor.openCodeSessions.prefix(Self.shown))) { session in
          HStack(spacing: 8) {
            stateChip(for: session.state)
            VStack(alignment: .leading, spacing: 2) {
              Text(sessionTitle(session))
                .font(f(.caption))
                .lineLimit(1)
                .truncationMode(.tail)
                .help(session.id)
              Text(sessionSubtitle(for: session))
                .font(f(.caption2, design: .monospaced))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(session.directory)
            }
            Spacer(minLength: 4)
            GhostIconButton(
              symbol: "stop.fill", font: f,
              help: "Interrupt session \(sessionTitle(session))"
            ) {
              pendingSession = session
            }
          }
        }
        if monitor.openCodeSessions.count > Self.shown {
          Text("+\(monitor.openCodeSessions.count - Self.shown) more")
            .font(f(.caption2))
            .foregroundStyle(.tertiary)
        }
      }
      if let sessionFeedback {
        Text(sessionFeedback)
          .font(f(.caption2))
          .foregroundStyle(.secondary)
      }
    }
  }

  private func stateChip(for state: OpenCodeSession.ActivityState) -> some View {
    let label: String
    let tint: Color
    let helpText: String
    switch state {
    case .activeTurn:
      label = "turn"
      tint = .blue
      helpText = "Active inference turn"
    case .waitingOnTool(let name):
      label = "tool"
      tint = .secondary
      helpText = name.map { "Waiting on tool: \($0)" } ?? "Waiting on local tool"
    }
    return Text(label)
      .font(f(.caption2, design: .monospaced))
      .foregroundStyle(tint)
      .lineLimit(1)
      .padding(.horizontal, 6)
      .padding(.vertical, 2)
      .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.06)))
      .fixedSize()
      .frame(width: 52, alignment: .leading)
      .help(helpText)
  }

  private func sessionTitle(_ session: OpenCodeSession) -> String {
    session.title.isEmpty ? session.id : session.title
  }

  private func sessionSubtitle(for session: OpenCodeSession) -> String {
    var parts: [String] = []
    if !session.directory.isEmpty {
      parts.append(compactDirectory(session.directory))
    }
    var model = "\(session.providerID)/\(session.modelID)"
    if let variant = session.variant, !variant.isEmpty {
      model += " (\(variant))"
    }
    parts.append(model)
    if case .waitingOnTool(let name) = session.state, let name, !name.isEmpty {
      parts.append("tool: \(name)")
    }
    let elapsed = CallerMonitor.compactElapsed(sinceEpochMs: session.updatedMs ?? session.busyMs)
    if !elapsed.isEmpty { parts.append(elapsed) }
    return parts.joined(separator: " · ")
  }

  private func compactDirectory(_ path: String) -> String {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    if path == home { return "~" }
    if path.hasPrefix(home + "/") {
      return "~" + String(path.dropFirst(home.count))
    }
    return path
  }

  private func interrupt(_ session: OpenCodeSession) {
    Task { @MainActor in
      let sent = await monitor.interruptOpenCodeSession(session, port: config.config.port)
      let message =
        sent
        ? "Interrupted \"\(sessionTitle(session))\""
        : "Session unavailable or already idle"
      sessionFeedback = message
      try? await Task.sleep(for: .seconds(3))
      if sessionFeedback == message { sessionFeedback = nil }
    }
  }

  private func subtitle(for caller: CallerInfo) -> String {
    var parts = [caller.peer]
    if caller.parentPID > 0 { parts.append("ppid \(caller.parentPID)") }
    if !caller.elapsed.isEmpty { parts.append(caller.elapsed) }
    return parts.joined(separator: " · ")
  }

  private func terminate(_ caller: CallerInfo) {
    Task { @MainActor in
      let sent = await monitor.terminate(caller, port: config.config.port)
      let message =
        sent ? "Terminated PID \(caller.pid)" : "Caller changed or is gone; no signal was sent"
      feedback = message
      try? await Task.sleep(for: .seconds(3))
      if feedback == message { feedback = nil }
    }
  }

  @ViewBuilder
  private func card<Content: View>(
    _ title: String,
    @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(title.uppercased())
        .font(f(.caption2, .semibold))
        .foregroundStyle(.secondary)
      content()
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(16)
    .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.12)))
    .overlay(
      RoundedRectangle(cornerRadius: 12)
        .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
    )
  }
}
