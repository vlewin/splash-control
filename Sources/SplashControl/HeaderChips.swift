import SplashControlKit
import SwiftUI

/// The Live header's second line (DESIGN.md § 2.4 "Live header"): every fact
/// except engine status — which keeps the only coloured pill on line 1 — as a
/// neutral labelled chip. A chip that needs attention renders whole in the
/// warning colour; the adapter chip is the row's one flexible element, so a
/// 760 pt window never clips the line.
struct HeaderChips: View {
  let chips: [HeaderChip]
  /// Help texts kept from the old GPU and heat pills, matched by label.
  var gpuHelp: String?
  var heatHelp: String?
  /// The adapter chip shows the adapter's name; its help carries the full
  /// path the name was cut from.
  var adapterHelp: String?

  @Environment(\.uiScale) private var uiScale
  private var f: ScaledFont { ScaledFont(s: uiScale) }

  var body: some View {
    HStack(spacing: 8 * uiScale) {
      ForEach(Array(chips.enumerated()), id: \.offset) { _, chip in
        chipCell(chip)
      }
    }
  }

  /// Every chip holds its size except the adapter chip, which truncates in
  /// the middle when the row is tight.
  @ViewBuilder
  private func chipCell(_ chip: HeaderChip) -> some View {
    if chip.label == "Adapter" {
      if let adapterHelp {
        chipView(chip).help(adapterHelp)
      } else {
        chipView(chip)
      }
    } else {
      let view = chipView(chip).fixedSize()
      if chip.label == "GPU", let gpuHelp {
        view.help(gpuHelp)
      } else if chip.label == "Heat", let heatHelp {
        view.help(heatHelp)
      } else {
        view
      }
    }
  }

  private func chipView(_ chip: HeaderChip) -> some View {
    let attention = chip.needsAttention
    return HStack(spacing: 5 * uiScale) {
      Text(chip.label)
        .fixedSize()
        .foregroundStyle(attention ? Color.orange : Color.secondary)
      Text(chip.value)
        .foregroundStyle(
          attention ? Color.orange : (chip.isMuted ? Color.secondary : Color.primary))
    }
    .font(f(.caption))
    .padding(.horizontal, 6 * uiScale)
    .padding(.vertical, 2 * uiScale)
    .background(
      attention ? Color.orange.opacity(0.15) : Color.primary.opacity(0.06),
      in: RoundedRectangle(cornerRadius: 4)
    )
    .lineLimit(1)
    .truncationMode(.middle)
  }
}

/// The `header-chips` snap case: the five approved states of DESIGN.md § 2.4,
/// stacked with a caption each, at the Live tab's 760 pt minimum width.
/// Registered at launch from main.swift — SnapView.swift compiles standalone
/// in check_core.sh, which has no header sources.
enum HeaderChipsSnap {
  private static let piAdapter = "/opt/adapters/qwen4-pi"
  private static let opencodeAdapter = "/opt/adapters/qwen4-opencode"

  static var view: some View {
    VStack(alignment: .leading, spacing: 14) {
      row(
        "Idle",
        HeaderChip.chips(
          isRunning: true, runningAdapter: piAdapter, savedAdapter: piAdapter,
          gpuShare: 95, powerName: "Auto", thermal: "nominal", deviceName: "Apple M5 Pro",
          completed: 5, timedOut: nil))
      row(
        "Decoding, no adapter",
        HeaderChip.chips(
          isRunning: true, runningAdapter: nil, savedAdapter: nil,
          gpuShare: 95, powerName: "Auto", thermal: "nominal", deviceName: "Apple M5 Pro",
          completed: 5, timedOut: nil))
      row(
        "Another adapter saved, server not restarted yet",
        HeaderChip.chips(
          isRunning: true, runningAdapter: piAdapter, savedAdapter: opencodeAdapter,
          gpuShare: 95, powerName: "Auto", thermal: "nominal", deviceName: "Apple M5 Pro",
          completed: 5, timedOut: nil))
      row(
        "Something needs attention: Mac is hot, requests timed out",
        HeaderChip.chips(
          isRunning: true, runningAdapter: piAdapter, savedAdapter: piAdapter,
          gpuShare: 95, powerName: "Auto", thermal: "serious", deviceName: "Apple M5 Pro",
          completed: 42, timedOut: 2))
      row(
        "Server stopped: only what the next start will use",
        HeaderChip.chips(
          isRunning: false, runningAdapter: nil, savedAdapter: piAdapter,
          gpuShare: 95, powerName: "Auto", thermal: "nominal", deviceName: "Apple M5 Pro",
          completed: 5, timedOut: nil))
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    // The snap canvas is transparent; without a surface the dark render's
    // white text would be invisible. The window background follows the
    // render's appearance, so light stays white and dark goes dark.
    .background(Color(nsColor: .windowBackgroundColor))
  }

  private static func row(_ caption: String, _ chips: [HeaderChip]) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(caption)
        .font(.caption)
        .foregroundStyle(.secondary)
      HeaderChips(chips: chips)
    }
  }
}
