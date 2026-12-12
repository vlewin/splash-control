import SwiftUI

// Two-axis benchmark setup: one row per selected model — the model's chip,
// its fixed Baseline chip, its variant chips and the "+ variant" add chip —
// the two axes meeting per model instead of two shared rows
// (docs/mockups/benchmark-two-axis.html § Setup), then the "+ add model"
// chip and the cost line that prices the selection before it runs. Split
// out of BenchView.swift (DESIGN.md: a view file stops growing past ~600
// lines).

/// Minutes one measurement point is expected to take, as a range, for the
/// cost line. Documented constants, not derived: the five scenarios are
/// fixed and the long-context one dominates; the design reference prices a
/// point at 15–20 min. Flat across context sizes — an order-of-magnitude
/// price, not a schedule.
private let minutesPerPointMin = 15
private let minutesPerPointMax = 20

/// Wraps content-sized children into as many rows as the width allows — the
/// mockup's `.modelrow` flex-wrap. `LazyVGrid` stretches every cell to a
/// fixed column, and a flat `HStack` of fixed-size chips overflows the
/// window and clips (BenchView's planCard records it), so the rows get a
/// flow: chips keep their own width (DESIGN.md § 2.4) and wrap instead.
/// Always proposed a concrete width — a card body never proposes
/// `.unspecified`, so the nil-width fallback never renders.
struct ChipFlow: Layout {
  var spacing: CGFloat = 8

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
    let width = proposal.width ?? .infinity
    var rowY: CGFloat = 0
    var lineHeight: CGFloat = 0
    var x: CGFloat = 0
    for view in subviews {
      let size = view.sizeThatFits(.unspecified)
      if x > 0, x + size.width > width {
        rowY += lineHeight + spacing
        x = 0
        lineHeight = 0
      }
      x += size.width + spacing
      lineHeight = max(lineHeight, size.height)
    }
    return CGSize(width: proposal.width ?? 0, height: rowY + lineHeight)
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void
  ) {
    // Two passes: row bands first, then each chip centred in its band —
    // chips of differing height share one centre line (DESIGN.md § 2.4).
    var placed: [(size: CGSize, x: CGFloat, row: Int)] = []
    var rowY: [CGFloat] = []
    var rowHeights: [CGFloat] = []
    var x = bounds.minX
    var y = bounds.minY
    var lineHeight: CGFloat = 0
    for view in subviews {
      let size = view.sizeThatFits(.unspecified)
      if x > bounds.minX, x + size.width > bounds.maxX {
        rowY.append(y)
        rowHeights.append(lineHeight)
        y += lineHeight + spacing
        x = bounds.minX
        lineHeight = 0
      }
      placed.append((size, x, rowY.count))
      x += size.width + spacing
      lineHeight = max(lineHeight, size.height)
    }
    rowY.append(y)
    rowHeights.append(lineHeight)
    for (view, spot) in zip(subviews, placed) {
      view.place(
        at: CGPoint(x: spot.x, y: rowY[spot.row] + (rowHeights[spot.row] - spot.size.height) / 2),
        proposal: ProposedViewSize(width: spot.size.width, height: spot.size.height))
    }
  }
}

/// One model row's hover flag: the row under the pointer draws the 1 pt
/// ring and sharpens its trailing × (docs/mockups/bench-row-remove.html
/// § Proposed row states). Each row owns its own flag — only one row can
/// be under the pointer at a time, so a shared value would read the same.
private struct ModelRowHover<Content: View>: View {
  @State private var hovered = false
  @ViewBuilder var content: (Bool) -> Content

  var body: some View {
    content(hovered)
      .onHover { inside in hovered = inside }
  }
}

extension BenchSection {
  // MARK: - Model rows

  /// The two axes, one row per selected model in run order: the model chip,
  /// the fixed Baseline chip — the current Settings resolved to real values
  /// for that model — the model's variant chips, and the "+ variant" add
  /// chip; then the "+ add model" chip below. Every chip is one measurement
  /// point, which is what the cost line counts.
  var modelRows: some View {
    let models = bench.plannedModels
    return VStack(alignment: .leading, spacing: 8) {
      ForEach(Array(models.enumerated()), id: \.element) { idx, model in
        modelRow(number: idx + 1, model: model)
      }
      addModelChip
    }
  }

  /// One model's row: its chips on a tile (the mockup's `.modelrow`:
  /// surface-tile, radius `md`), wrapping when they outgrow the card — with
  /// the row's remove × at the trailing edge and the hover ring
  /// (docs/mockups/bench-row-remove.html § Proposed row states).
  private func modelRow(number: Int, model: String) -> some View {
    ModelRowHover { hovered in
      HStack(spacing: 8) {
        ChipFlow(spacing: 8) {
          modelChip(number: number, model: model)
          baselineChip(model)
          ForEach(Array(variantsOf(model).enumerated()), id: \.element.id) { i, preset in
            variantChip(number: i + 1, model: model, preset: preset) {
              variantsByModel[model, default: []].removeAll { $0.id == preset.id }
            }
          }
          addVariantChip(model)
        }
        Spacer(minLength: 8)
        Button {
          bench.autoSelected = nil
          bench.selectedModels.remove(model)
          variantsByModel[model] = nil
        } label: {
          Image(systemName: "xmark")
            .font(f(size: 10, weight: .bold))
            .foregroundStyle(hovered ? Color.red : Color.secondary.opacity(0.45))
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Remove \(ModelCatalog.displayName(for: model)) and its variants from the run")
        .accessibilityLabel("Remove \(ModelCatalog.displayName(for: model)) from the run")
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
      .overlay(
        RoundedRectangle(cornerRadius: 8)
          .stroke(hovered ? Color.accentColor : Color.clear, lineWidth: 1)
      )
    }
  }

  /// The variants a model's row carries, in chip order.
  func variantsOf(_ model: String) -> [BenchPreset] {
    variantsByModel[model] ?? []
  }

  /// The model's selection chip (DESIGN.md § 2.4): run-order badge on the
  /// models axis colour and the name in SF Pro — never monospaced, it is a
  /// label. The chip stands for the whole row, so it carries no × of its
  /// own; removal lives at the row's trailing edge.
  private func modelChip(number: Int, model: String) -> some View {
    chipShell(stroke: .green.opacity(0.5)) {
      chipBadge("\(number)", fill: .green, ink: .black)
      Text(ModelCatalog.displayName(for: model))
        .font(f(size: 12))
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(maxWidth: 300 * uiScale, alignment: .leading)
    }
  }

  /// The fixed Baseline chip: badge "B" on text-tertiary, the word, and the
  /// current Settings resolved for this model in tertiary (held, not
  /// changed). The border-subtle stroke marks it fixed — no axis colour.
  /// Clicking it opens the read-only popover that names where to change the
  /// settings; the chip itself edits nothing.
  private func baselineChip(_ model: String) -> some View {
    let summary = bench.baselineSummary(for: model)
    return chipShell(stroke: Color.primary.opacity(0.06), spacing: 6) {
      Button {
        baselineInfoModel = model
      } label: {
        HStack(spacing: 6) {
          chipBadge("B", fill: Color(nsColor: .tertiaryLabelColor), ink: .black)
          Text("Baseline")
            .font(f(size: 12))
          if !summary.isEmpty {
            Text("· \(summary)")
              .font(f(size: 10))
              .foregroundStyle(.tertiary)
              .lineLimit(1)
          }
        }
      }
      .buttonStyle(.plain)
    }
    .popover(
      isPresented: Binding(
        get: { baselineInfoModel == model },
        set: { if !$0 { baselineInfoModel = nil } }),
      arrowEdge: .bottom
    ) {
      baselinePopover(model)
    }
  }

  /// The Baseline chip's read-only popover: what this model runs with today,
  /// in one sentence, and where to change it.
  private func baselinePopover(_ model: String) -> some View {
    let summary = bench.baselineSummary(for: model)
    let text =
      summary.isEmpty
      ? "Baseline = this model's current Settings. Change it in Settings."
      : "Baseline = this model's current Settings (\(summary)). Change it in Settings."
    return VStack(alignment: .leading, spacing: 10) {
      Text(text)
        .font(f(.subheadline))
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 280 * uiScale, alignment: .leading)
      HStack {
        Spacer()
        Button("Done") { baselineInfoModel = nil }
      }
    }
    .padding(12)
  }

  /// One variant chip: numbered on the configs axis colour, the changed
  /// knobs in warning semibold — the chip names exactly what moved against
  /// the Baseline, nothing else — and the remove control. Clicking the chip
  /// (not the ×) opens its popover editor; the × removes from the row only.
  private func variantChip(
    number: Int, model: String, preset: BenchPreset, onRemove: @escaping () -> Void
  ) -> some View {
    chipShell(stroke: .purple.opacity(0.5)) {
      Button {
        chipEditor = BenchChipEditorItem(model: model, preset: preset)
      } label: {
        HStack(spacing: 8) {
          chipBadge("\(number)", fill: .purple, ink: .white)
          Text(preset.summary.isEmpty ? preset.name : preset.summary)
            .font(f(size: 12, weight: .semibold))
            .foregroundStyle(.orange)
            .lineLimit(1)
            .truncationMode(.middle)
        }
      }
      .buttonStyle(.plain)
      removeChipButton(onRemove)
    }
    .popover(item: chipEditorBinding(preset: preset, model: model), arrowEdge: .bottom) {
      item in
      chipEditorView(item, model: model)
    }
  }

  /// The popover binding for one anchor: non-nil only while `chipEditor`
  /// names exactly this variant chip, or this row's "+ variant" add chip (a
  /// nil `preset`). One state slot, so a second opening closes the first.
  private func chipEditorBinding(
    preset: BenchPreset?, model: String
  ) -> Binding<BenchChipEditorItem?> {
    Binding(
      get: {
        guard let item = chipEditor, item.model == model else { return nil }
        let matches = preset == nil ? item.preset == nil : item.preset?.id == preset?.id
        return matches ? item : nil
      },
      set: { chipEditor = $0 }
    )
  }

  /// The popover editor for one anchor: the chip's knobs (or an empty editor
  /// for the row's "+ variant" chip), committing back into the row on Done.
  private func chipEditorView(_ item: BenchChipEditorItem, model: String) -> some View {
    BenchPresetEditor(
      bench: bench, model: model, editing: item.preset,
      onDone: { preset in
        commitChipEditor(model: model, working: preset)
      },
      onCancel: { chipEditor = nil })
  }

  /// The chip editor's Done: replaces the chip the editor was opened for in
  /// every row carrying it; the "+ variant" chip opens the editor with a
  /// fresh id, so Done appends there instead. Only knobs that differ from
  /// the model's Baseline survive; an editor whose knobs change nothing is
  /// never committable (its Done is disabled).
  private func commitChipEditor(model: String, working: BenchPreset) {
    var replaced = false
    for key in Array(variantsByModel.keys) {
      if let i = variantsByModel[key]?.firstIndex(where: { $0.id == working.id }) {
        variantsByModel[key]?[i] = working.reduced(against: bench.baselineSettings(for: key))
        replaced = true
      }
    }
    if !replaced, !working.isEqualToBaseline(bench.baselineSettings(for: model)) {
      variantsByModel[model, default: []].append(
        working.reduced(against: bench.baselineSettings(for: model)))
    }
    chipEditor = nil
  }

  /// The selection-chip shell (DESIGN.md § 2.4): surface-control fill,
  /// radius `md`, 10 × 6 pt padding, 1 pt stroke in the axis colour, 8 pt
  /// gaps, `chip` type ink from the content. `compact` is the collapsed
  /// line's mini form: 8 × 3 pt padding (mockup `.chip.mini`).
  private func chipShell<Content: View>(
    stroke: Color, spacing: CGFloat = 8, compact: Bool = false,
    @ViewBuilder _ content: () -> Content
  ) -> some View {
    HStack(spacing: spacing, content: content)
      .padding(.horizontal, compact ? 8 : 10)
      .padding(.vertical, compact ? 3 : 6)
      .background(Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
      .overlay(
        RoundedRectangle(cornerRadius: 8)
          .stroke(stroke, lineWidth: 1)
      )
  }

  /// The 16 × 16 order badge (DESIGN.md § 2.4): radius `sm`, filled with
  /// the axis colour, `chipBadge` type. The collapsed line's mini chips
  /// carry a 14 × 14 variant (mockup `.chip.mini .num`).
  private func chipBadge(_ text: String, fill: Color, ink: Color, size: CGFloat = 16) -> some View {
    Text(text)
      .font(f(size: 10, weight: .bold))
      .monospacedDigit()
      .foregroundStyle(ink)
      .frame(width: size, height: size)
      .background(fill, in: RoundedRectangle(cornerRadius: 4))
  }

  /// The chip's trailing × in text-tertiary: removes from the current
  /// selection only.
  private func removeChipButton(_ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: "xmark")
        .font(f(size: 10, weight: .bold))
        .foregroundStyle(.tertiary)
    }
    .buttonStyle(.plain)
  }

  // MARK: - Add chips

  /// The "+ variant" add chip of one model's row: it opens the chip-anchored
  /// popover editor directly, empty — no menu, no stored presets. The editor
  /// is built from the model's families facts, so an unsupported knob is
  /// simply not shown (DESIGN.md § 2.4: the add chip only adds; edit and
  /// delete live in the chip's own popover).
  private func addVariantChip(_ model: String) -> some View {
    Button {
      chipEditor = BenchChipEditorItem(model: model, preset: nil)
    } label: {
      addChipLabel("variant")
    }
    .buttonStyle(.plain)
    .fixedSize()
    .popover(item: chipEditorBinding(preset: nil, model: model), arrowEdge: .bottom) { item in
      chipEditorView(item, model: model)
    }
    .help(
      "Variants attach to this model: each is one measurement point beside "
        + "the Baseline. A knob the model does not carry is never offered."
    )
  }

  /// Adds a selectable model the run does not carry yet. Never disabled:
  /// when every selectable model is already in, the chip keeps its full
  /// strength and its menu says so, so the row's shape never changes.
  private var addModelChip: some View {
    let available = ModelCatalog.sortedByDisplayName(
      ModelCatalog.selectable()
    ).filter { !bench.selectedModels.contains($0) }
    return Menu {
      if available.isEmpty {
        Text("All selectable models are in the run")
      } else {
        ForEach(available, id: \.self) { model in
          Button(ModelCatalog.displayName(for: model)) {
            bench.autoSelected = nil
            bench.selectedModels.insert(model)
          }
        }
      }
    } label: {
      addChipLabel("add model")
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .fixedSize()
    .padding(.leading, 2)
    .help("Adds a selectable model to the run. The chip numbers show the run order.")
  }

  /// The dashed border-subtle stroke of the add chips (DESIGN.md § 2.4).
  /// It overlays the padded label, not the Menu: the borderless menu style
  /// collapsed the label to native control metrics — padding dropped, title
  /// painted in the native ink, 16 pt tall — so the chips moved to
  /// `.menuStyle(.button)` + `.buttonStyle(.plain)`, which paints the label
  /// as SwiftUI and lets the stroke sit on the chip's own shape.
  private var addChipStroke: some View {
    RoundedRectangle(cornerRadius: 8)
      .stroke(
        Color.primary.opacity(0.20),
        style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
  }

  /// The dashed "add" chip label both add chips share (DESIGN.md § 2.4: a
  /// chip of the same size as the selection chips, dashed border-subtle
  /// stroke, text-secondary label, bold). The 16 pt content band matches the
  /// selection chips' badge, so the chip lands on exactly their height; the
  /// stroke itself is `addChipStroke`, overlaid here on the padded chip.
  private func addChipLabel(_ text: String) -> some View {
    HStack(spacing: 4) {
      Image(systemName: "plus")
        .font(f(size: 10, weight: .bold))
      Text(text)
        .font(f(size: 12, weight: .semibold))
        .lineLimit(1)
    }
    .foregroundStyle(.secondary)
    .frame(height: 16)
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .overlay(addChipStroke)
  }

  // MARK: - Price

  /// The price of the selection before it runs: every chip is one
  /// measurement point — each model's Baseline plus its variants — at
  /// 15–20 min each (docs/mockups/benchmark-two-axis.html § Setup). The
  /// hairline above is the mockup's `.cost` top border.
  var costLine: some View {
    let models = bench.plannedModels
    let points = models.reduce(0) { $0 + 1 + variantsOf($1).count }
    return VStack(alignment: .leading, spacing: 10) {
      Rectangle()
        .fill(Color.primary.opacity(0.06))
        .frame(height: 1)
      HStack(spacing: 6) {
        if models.isEmpty {
          Text("No models selected — the run has nothing to measure.")
            .font(f(.caption))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        } else {
          Text(
            "\(models.count) model\(models.count == 1 ? "" : "s") "
              + "· \(points) measurement point\(points == 1 ? "" : "s")"
          )
          .font(f(.caption))
          .foregroundStyle(.secondary)
          .lineLimit(1)
          Text("≈ \(points * minutesPerPointMin)–\(points * minutesPerPointMax) min")
            .font(f(.caption, .semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
          Text("· 15–20 min per point")
            .font(f(.caption))
            .foregroundStyle(.tertiary)
            .lineLimit(1)
        }
      }
    }
  }

  /// "model · config  n/m" for the point in flight, read from
  /// `pointProgress` — the same value the per-model chips' done count uses.
  /// Falls back to the bare model name when no run is in flight.
  func pointProgressText(model: String, detail: String) -> String {
    guard let pp = bench.pointProgress else {
      return "\(ModelCatalog.displayName(for: model)) · \(detail)"
    }
    let name = ModelCatalog.displayName(for: pp.point.model)
    return "\(name) · \(pp.point.config.label)  \(pp.index)/\(pp.total) · \(detail)"
  }

  // MARK: - Collapsed line

  /// The configuration card's read-only one-line form while a run is in
  /// flight (mockup § Run state): section header, the run-wide context,
  /// one mini chip per model of the plan, and Cancel at the trailing edge.
  /// Nothing here edits — the setup rows and pickers return when the run
  /// finishes, fails or is cancelled.
  var collapsedConfigLine: some View {
    HStack(alignment: .center, spacing: 10) {
      // ChipFlow, not a flat HStack: a long model list wraps into as many
      // rows as the width allows instead of overflowing (DESIGN.md § 2.4).
      // The flow takes the whole proposed width, so Cancel keeps the
      // trailing edge like the mockup's flex spacer. The models are the
      // plan the run actually started with — `plannedModels` recomputes
      // mid-run and could reorder against `planCard` below.
      ChipFlow(spacing: 10) {
        Text("BENCHMARK CONFIGURATION")
          .font(f(.caption2, .bold))
          .foregroundStyle(.secondary)
          .lineLimit(1)
        Text("\(bench.longContextK)K ·")
          .font(f(size: 11))
          .foregroundStyle(.tertiary)
          .lineLimit(1)
        ForEach(Array(bench.plan.enumerated()), id: \.element) { idx, model in
          miniModelChip(number: idx + 1, model: model)
        }
      }
      Button {
        bench.cancel()
      } label: {
        Label("Cancel", systemImage: "stop.fill")
      }
      .buttonStyle(.borderedProminent)
      .tint(.red)
      .controlSize(.regular)
      .disabled(bench.isExternal)
    }
  }

  /// One model's read-only chip on the collapsed line: the selection
  /// chip's shape at 8 × 3 pt padding, 11 pt text and a 14 × 14 badge,
  /// no × button. The hint prices the row: Baseline alone, or every
  /// measurement point the run carries for it — the Baseline plus its
  /// variants. Names stay SF Pro — monospace is for numbers only
  /// (DESIGN.md § 1).
  private func miniModelChip(number: Int, model: String) -> some View {
    let points = 1 + variantsOf(model).count
    return chipShell(stroke: .green.opacity(0.5), spacing: 6, compact: true) {
      chipBadge("\(number)", fill: .green, ink: .black, size: 14)
      Text(ModelCatalog.displayName(for: model))
        .font(f(size: 11))
        .lineLimit(1)
        .truncationMode(.middle)
      Text(points > 1 ? "· \(points) configs" : "· Baseline")
        .font(f(size: 11))
        .foregroundStyle(.tertiary)
        .lineLimit(1)
    }
  }
}
