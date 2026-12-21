import AppKit
import SwiftUI

/// Modal catalog of the published harness-hub adapters for the served model's
/// family (docs/mockups/lora-adapters.html, "Catalog sheet"). Static like
/// LoRAAdapters itself: the app never talks to the hub — Copy hands the user
/// the `hf download` command and installs happen in their own terminal.
struct LoRACatalogSheet: View {
  @Environment(\.uiScale) private var uiScale
  private var f: ScaledFont { ScaledFont(s: uiScale) }

  let modelId: String
  let onClose: () -> Void

  /// Folder of the row whose Copy button is showing its checkmark.
  @State private var copiedFolder: String?

  private var family: String? { LoRAAdapters.catalogFamily(forModel: modelId) }

  private var entries: [LoRAAdapters.Entry] {
    guard let family else { return [] }
    return LoRAAdapters.catalog[family] ?? []
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let family {
        VStack(alignment: .leading, spacing: 2) {
          Text("Get adapters for \(family)")
            .font(f(.headline, .semibold))
          Text(
            "PEFT repos only · Installed = already in ~/lora · Copy = hf download command"
          )
          .font(f(.callout))
          .foregroundStyle(.secondary)
          .lineLimit(1)
        }
        catalogTable
        footer
      } else {
        Text("No published harness adapters for this model family")
          .font(f(.body))
      }
      HStack {
        Spacer()
        Button("Done") { onClose() }
          .buttonStyle(.borderedProminent)
          .keyboardShortcut(.defaultAction)
      }
    }
    .padding(16)
    .frame(width: 640)
  }

  // MARK: - Table

  private var catalogTable: some View {
    VStack(alignment: .leading, spacing: 0) {
      tableHeader
      hairline
      ForEach(entries, id: \.repo) { entry in
        catalogRow(entry)
        if entry != entries.last { hairline }
      }
    }
  }

  private var tableHeader: some View {
    HStack(spacing: 8) {
      Text("HARNESS")
        .frame(width: 150, alignment: .leading)
      Text("HUGGING FACE REPO")
        .frame(maxWidth: .infinity, alignment: .leading)
      Text("~/LORA")
        .frame(width: 80, alignment: .leading)
    }
    .font(f(.caption2, .bold))
    .foregroundStyle(.secondary)
    .padding(.vertical, 4)
  }

  private func catalogRow(_ entry: LoRAAdapters.Entry) -> some View {
    HStack(spacing: 8) {
      Text(entry.harness)
        .font(f(.callout))
        .lineLimit(1)
        .frame(width: 150, alignment: .leading)
      Text("harness-hub/\(entry.repo)")
        .font(f(size: 11, design: .monospaced))
        .foregroundStyle(Color.accentColor)
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(maxWidth: .infinity, alignment: .leading)
      // Fixed-width cell in both states: the row baseline must not jump when
      // an adapter gets installed (DESIGN.md § 2.11 rule 3).
      trailingCell(entry)
        .frame(width: 80, alignment: .leading)
    }
    .padding(.vertical, 3)
  }

  @ViewBuilder
  private func trailingCell(_ entry: LoRAAdapters.Entry) -> some View {
    if LoRAAdapters.isInstalled("~/lora/\(entry.folder)") {
      Text("Installed")
        .font(f(.caption2, .bold))
        .foregroundStyle(Color.green)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
    } else {
      copyButton(entry)
    }
  }

  private func copyButton(_ entry: LoRAAdapters.Entry) -> some View {
    let command = LoRAAdapters.downloadCommand(entry)
    let copied = copiedFolder == entry.folder
    return Button {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(command, forType: .string)
      copiedFolder = entry.folder
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
        // Only reset if this row is still the one showing the checkmark.
        if copiedFolder == entry.folder { copiedFolder = nil }
      }
    } label: {
      Label("Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
    }
    .buttonStyle(.bordered)
    .controlSize(.small)
    .help(command)
  }

  private var hairline: some View {
    Divider().opacity(0.4)
  }

  // MARK: - Footer

  private var footer: some View {
    HStack(spacing: 4) {
      Text(otherFamiliesLine)
        .foregroundStyle(.secondary)
      if let hubURL = URL(string: "https://huggingface.co/harness-hub") {
        Link("huggingface.co/harness-hub", destination: hubURL)
      }
    }
    .font(f(.subheadline))
  }

  /// "Other families: 5 for Qwen3.8-27B · 7 for Inkling-2-Mini" — every other
  /// catalog key with its entry count, keys sorted.
  private var otherFamiliesLine: String {
    guard let family else { return "" }
    let others = LoRAAdapters.catalog.keys.filter { $0 != family }.sorted()
    guard !others.isEmpty else { return "" }
    let parts = others.map { key in
      "\(LoRAAdapters.catalog[key]?.count ?? 0) for \(key)"
    }
    return "Other families: " + parts.joined(separator: " · ")
  }
}
