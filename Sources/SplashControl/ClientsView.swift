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
  @State private var feedback: String?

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
                    caller.lineage.isEmpty ? "" : caller.lineage.joined(separator: " › ") + " › "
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
