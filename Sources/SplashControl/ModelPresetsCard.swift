import SplashControlKit
import SwiftUI

/// Model presets card for Settings → Model: three fixed slots (Max Speed, Low
/// Memory, Max Quality) for the current model family. Slots the family has no
/// preset for are still drawn, dimmed, and explain why.
///
/// The card chrome (`cardChrome`/`card`) is copied from SettingsView on purpose:
/// DESIGN.md § 4 keeps each view file self-contained.
struct ModelPresetsCard: View {
  @Environment(\.uiScale) private var uiScale
  private var f: ScaledFont { ScaledFont(s: uiScale) }
  @ObservedObject var config: ConfigStore
  @ObservedObject var stats: StatsModel
  @ObservedObject var process: SplashProcess
  @AppStorage(SettingsView.subTabDefaultsKey) private var subTab: SettingsView.SettingsSubTab =
    .memory

  var body: some View {
    let presets = ModelPreset.presets(for: config.config)
    let family = ModelPreset.family(for: config.config.model) ?? config.config.model
    let verdict = MemoryBudgetBar<EmptyView>.hubVerdict(
      config: config, stats: stats, process: process
    )

    card(
      "Model presets", family: family,
      detail: ModelPreset.quant(for: config.config.model).map { " · \($0)" } ?? ""
    ) {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 10) {
          ForEach(ModelPreset.Kind.allCases, id: \.self) { kind in
            if let preset = presets[kind] {
              Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                  preset.set(on: &config.config)
                }
              } label: {
                presetRows(preset, active: preset.matches(config.config))
              }
              .buttonStyle(.plain)
            } else {
              let reason = ModelPreset.unavailableReason(kind, config: config.config)
              VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                  Image(systemName: ModelPreset.icon(for: kind))
                    .font(f(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                  Text(kindTitle(kind))
                    .font(f(.subheadline, .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                }
                Text("Not available for this model")
                  .font(f(size: 11, weight: .medium, design: .monospaced))
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
                Text("—")
                  .font(f(size: 11))
                  .foregroundStyle(.green)
                  .lineLimit(1)
                Text("—")
                  .font(f(size: 11))
                  .foregroundStyle(.orange)
                  .lineLimit(1)
                Text(reason)
                  .font(f(size: 11))
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
              }
              .padding(.horizontal, 12)
              .padding(.vertical, 9)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
              .overlay(
                RoundedRectangle(cornerRadius: 8)
                  .stroke(Color.primary.opacity(0.07), lineWidth: 0.5)
              )
              .opacity(0.5)
              .help(reason)
            }
          }
        }

        if verdict.verdict != .unknown {
          let (outcome, color) =
            switch verdict.verdict {
            case .fitsInRAM: ("fits in RAM", Color.green)
            case .spills:
              (
                "\(verdict.lanes) full lanes spill \(HubSummary.gib(verdict.spillGiB)) GiB",
                Color.orange
              )
            case .exceedsSSD:
              ("overflows the SSD cache by \(HubSummary.gib(verdict.spillGiB)) GiB", Color.red)
            case .unknown: ("", Color.secondary)
            }
          HStack(spacing: 4) {
            Text("\(verdict.presetTitle) with \(verdict.lanes) × \(verdict.contextLabel):")
              .font(f(size: 12))
              .foregroundStyle(.secondary)
              .lineLimit(1)
            Text(outcome)
              .font(f(size: 12, weight: .bold))
              .foregroundStyle(color)
              .lineLimit(1)
            Text("·")
              .font(f(size: 12))
              .foregroundStyle(.secondary)
            Button("Memory →") { subTab = .memory }
              .font(f(size: 12))
              .buttonStyle(.link)
          }
        }

        Text(
          "Writes this model's profile · lanes, window and RAM stay global · applied after Restart Server (⌘R)."
        )
        .font(f(.caption))
        .foregroundStyle(.tertiary)
      }
    }
  }

  private func presetRows(_ preset: ModelPreset, active: Bool) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 6) {
        Image(systemName: preset.icon)
          .font(f(size: 13, weight: .medium))
          .foregroundStyle(active ? Color.accentColor : .secondary)
        Text(preset.title)
          .font(f(.subheadline, .semibold))
          .foregroundStyle(.primary)
          .lineLimit(1)
        Spacer(minLength: 4)
        if active {
          HStack(spacing: 3) {
            Image(systemName: "checkmark")
              .font(f(size: 8, weight: .bold))
            Text("ACTIVE")
              .font(f(size: 9, weight: .bold))
          }
          .foregroundStyle(Color.accentColor)
          .padding(.horizontal, 6)
          .padding(.vertical, 2)
          .background(Color.accentColor.opacity(0.12), in: Capsule())
        } else {
          Text(preset.measured ? "measured" : "est.")
            .font(f(size: 9, weight: .medium))
            .foregroundStyle(.tertiary)
            .lineLimit(1)
        }
      }
      Text(preset.spec)
        .font(f(size: 11, weight: .medium, design: .monospaced))
        .foregroundStyle(active ? .primary : .secondary)
        .lineLimit(1)
      Text("+ \(preset.gain)")
        .font(f(size: 11))
        .foregroundStyle(.green)
        .lineLimit(1)
      Text("− \(preset.cost)")
        .font(f(size: 11))
        .foregroundStyle(.orange)
        .lineLimit(1)
      Text(
        "needs ≥ \(preset.minMaxMemoryGiB) GiB · budget \(budgetGiB().map { "\($0) GiB" } ?? "auto")"
      )
      .font(f(size: 11))
      .foregroundStyle(
        (budgetGiB() ?? Int.max) < preset.minMaxMemoryGiB ? Color.orange : Color.secondary
      )
      .lineLimit(1)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 9)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      active ? Color.accentColor.opacity(0.08) : Color.primary.opacity(0.03),
      in: RoundedRectangle(cornerRadius: 8)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 8)
        .stroke(
          active ? Color.accentColor : Color.primary.opacity(0.07),
          lineWidth: active ? 1.5 : 0.5
        )
    )
  }

  private func kindTitle(_ kind: ModelPreset.Kind) -> String {
    switch kind {
    case .maxSpeed: return "Max Speed"
    case .lowMemory: return "Low Memory"
    case .maxQuality: return "Max Quality"
    }
  }

  // shortcut: digits only, "48G" / "48"; upgrade if a non-GiB unit ever lands.
  private func budgetGiB() -> Int? {
    guard let raw = config.config.maxMemory else { return nil }
    return Int(raw.filter { $0.isNumber })
  }

  private func cardChrome<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      content()
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(12)
    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    .overlay(
      RoundedRectangle(cornerRadius: 12)
        .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
    )
  }

  private func card<Content: View>(
    _ title: String, family: String, detail: String, @ViewBuilder content: () -> Content
  )
    -> some View
  {
    cardChrome {
      HStack {
        Text(title.uppercased())
          .font(f(.caption2, .bold))
          .foregroundStyle(.secondary)
        Spacer()
        HStack(spacing: 0) {
          Text(family)
            .font(f(.caption, .bold))
            .lineLimit(1)
          Text(detail)
            .font(f(.caption))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
      }
      content()
    }
  }
}
