import SwiftUI

// The variant chip's editor: a popover anchored to the chip — the row's
// "+ variant" chip opens it empty — built from the same families facts the
// run's point builder uses: only the knobs the model supports get a row,
// each offering "baseline (<value>)" plus the values that differ from it
// (docs/mockups/benchmark-two-axis.html § Config management). Done commits
// the row's chip and is disabled while the knobs change nothing.

/// What the popover editor is open for: `preset` is the chip's preset (nil =
/// the row's "+ variant" chip, an empty editor), `model` names the row it
/// anchors to.
struct BenchChipEditorItem: Identifiable {
  let id = UUID()
  var model: String
  var preset: BenchPreset?
}

struct BenchPresetEditor: View {
  @Environment(\.uiScale) var uiScale
  var f: ScaledFont { ScaledFont(s: uiScale) }
  let bench: BenchmarkEngine
  let model: String
  /// The chip's preset, nil = a fresh "+ variant" editor.
  let editing: BenchPreset?
  /// Done: the working preset.
  var onDone: (BenchPreset) -> Void
  /// Cancel: close without committing anything.
  var onCancel: () -> Void

  @State private var loopEnabled: Bool?
  /// The adapter folder, only meaningful while `loopEnabled == true`.
  @State private var loopAdapter: String?
  @State private var lanes: Int?
  @State private var kvFormat: String?
  @State private var aneEnabled: Bool?

  init(
    bench: BenchmarkEngine, model: String, editing: BenchPreset?,
    onDone: @escaping (BenchPreset) -> Void, onCancel: @escaping () -> Void
  ) {
    self.bench = bench
    self.model = model
    self.editing = editing
    self.onDone = onDone
    self.onCancel = onCancel
    _loopEnabled = State(initialValue: editing?.loopAdapterEnabled)
    _loopAdapter = State(initialValue: editing?.loopAdapter)
    _lanes = State(initialValue: editing?.lanes)
    _kvFormat = State(initialValue: editing?.kvFormat)
    _aneEnabled = State(initialValue: editing?.aneEnabled)
  }

  private var supported: Set<BenchKnob> { BenchKnob.supportedKnobs(for: model) }
  private var settings: BenchModelSettings { bench.baselineSettings(for: model) }

  /// The preset the editor's knobs stand for right now — the chip's id and
  /// name kept, so a Done refreshes the chip in place.
  private var working: BenchPreset {
    BenchPreset(
      id: editing?.id ?? UUID().uuidString, name: editing?.name ?? "",
      loopAdapterEnabled: loopEnabled,
      loopAdapter: loopEnabled == true ? loopAdapter : nil,
      lanes: lanes, kvFormat: kvFormat, aneEnabled: aneEnabled)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if supported.contains(.loop) { loopRow }
      if supported.contains(.ane) { aneRow }
      kvRow
      lanesRow
      changesRow
      actionsRow
    }
    .padding(12)
    .frame(width: 380 * uiScale, alignment: .leading)
  }

  // MARK: - Knob rows

  private var loopRow: some View {
    let baseline =
      settings.loopAdapterEnabled
      ? "on" + (BenchPreset.loopVariant(settings.loopAdapter).map { " · \($0)" } ?? "") : "off"
    let move = !settings.loopAdapterEnabled
    return row("Loop") {
      HStack(spacing: 6) {
        FixedSegmented(
          width: nil, titles: ["baseline (\(baseline))", move ? "on" : "off"],
          values: [Bool?.none, move], selection: $loopEnabled
        )
        // The folder only decides anything while the loop is on; the picker
        // offers each installed variant folder by its variant name ("t3").
        if loopEnabled == true {
          Menu {
            ForEach(bench.knownLoopAdapters, id: \.self) { path in
              Button(adapterLabel(path)) { loopAdapter = path }
            }
            if bench.knownLoopAdapters.isEmpty {
              Text("No valid adapter folder found")
            }
          } label: {
            Text(adapterLabel(loopAdapter))
              .frame(width: 110 * uiScale, alignment: .leading)
          }
          .menuStyle(.borderlessButton)
          .fixedSize()
        }
      }
    }
  }

  private var aneRow: some View {
    row("ANE") {
      FixedSegmented(
        width: nil,
        titles: [
          "baseline (\(settings.disableAne ? "off" : "on"))", settings.disableAne ? "on" : "off",
        ],
        values: [Bool?.none, !settings.disableAne], selection: $aneEnabled
      )
    }
  }

  private var kvRow: some View {
    // nvfp4 rides the family gate and the binary's flag, like the menu's.
    var formats = ["int8", "bf16"]
    if supported.contains(.kvNvfp4), bench.supportsNVFP4 { formats.append("nvfp4") }
    let others = formats.filter { $0 != settings.kvFormat }
    return row("KV format") {
      FixedSegmented(
        width: nil, titles: ["baseline (\(settings.kvFormat))"] + others,
        values: [String?.none] + others.map { $0 as String? }, selection: $kvFormat
      )
    }
  }

  private var lanesRow: some View {
    let others = [1, 4, 8].filter { $0 != settings.lanes }
    return row("Lanes") {
      FixedSegmented(
        width: nil, titles: ["baseline (\(settings.lanes))"] + others.map { "\($0)" },
        values: [Int?.none] + others.map { $0 as Int? }, selection: $lanes
      )
    }
  }

  // MARK: - Summary, actions

  private var changesRow: some View {
    let changes = working.summary
    return VStack(alignment: .leading, spacing: 8) {
      Rectangle()
        .fill(Color.primary.opacity(0.06))
        .frame(height: 1)
      HStack(spacing: 4) {
        Text("changes:")
          .font(f(.caption))
          .foregroundStyle(.tertiary)
          .lineLimit(1)
        Text(changes.isEmpty ? "none" : changes)
          .font(f(.caption, .semibold))
          .foregroundStyle(changes.isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.orange))
          .lineLimit(1)
          .truncationMode(.middle)
      }
    }
  }

  private var actionsRow: some View {
    HStack(spacing: 8) {
      Spacer()
      Button("Cancel") { onCancel() }
        .keyboardShortcut(.cancelAction)
      Button("Done") { onDone(working) }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.defaultAction)
        .disabled(working.isEqualToBaseline(settings))
    }
  }

  /// One editor row: the label left, the control right — the Settings
  /// form-row rhythm (DESIGN.md § 2.6) compressed to the popover's width.
  private func row<Control: View>(_ label: String, @ViewBuilder _ control: () -> Control)
    -> some View
  {
    HStack(spacing: 10) {
      Text(label)
        .font(f(.subheadline))
        .foregroundStyle(.secondary)
        .frame(width: 70, alignment: .leading)
      control()
      Spacer(minLength: 0)
    }
  }

  /// The adapter folder's label: the variant it names when it has one
  /// ("t3"), else its last path component.
  private func adapterLabel(_ path: String?) -> String {
    guard let path else { return "current folder" }
    if let variant = BenchPreset.loopVariant(path) { return variant }
    return (path as NSString).lastPathComponent
  }
}
