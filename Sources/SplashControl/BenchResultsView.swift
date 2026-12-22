import AppKit
import SplashControlKit
import SwiftUI

extension BenchSection {
  /// The stored run the Δ columns measure against, or nil for none. The run
  /// on screen is never its own baseline; a stale pick (its run was deleted)
  /// reads as none rather than a phantom. Not private: BenchResultsGrid.swift
  /// reads it from the other file's extensions.
  var baselineRun: BenchHistory? {
    guard let compareRunAt, compareRunAt != bench.selectedRunAt else { return nil }
    return bench.runs.first { $0.finishedAt == compareRunAt }
  }

  var resultsCard: some View {
    // A multi-config run renders one block per measurement point; a
    // single-config run keeps the per-model blocks, exactly as before.
    let blocks = isMultiConfig ? BenchCompare.pointBlocks(bench.results) : []
    return VStack(alignment: .leading, spacing: 14) {
      // Trailing clear, in the same row as the title: the card is the
      // thing being discarded, so its own header is where the control
      // belongs. Disabled mid-run, when the rows on screen are the run in
      // flight rather than a stored one.
      HStack {
        Text("SCENARIO BREAKDOWN")
          .font(f(.caption2, .bold))
          .foregroundStyle(.secondary)
          .lineLimit(1)
        Spacer(minLength: 12)
        compareMenu
        rerunMenu
        Button {
          bench.deleteCurrentRun()
        } label: {
          Label("Clear", systemImage: "trash")
            .font(f(.caption2))
            .lineLimit(1)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .disabled(bench.phase != .idle && bench.phase != .done)
        .help("Delete the run on screen from the stored archive.")
      }

      if blocks.isEmpty {
        // Every planned model, not only the ones with rows: a run in flight
        // has to show what is still to come, not just what exists so far.
        ForEach(bench.plan, id: \.self) { model in
          modelBlock(model, bench.results.filter { $0.model == model })
        }
      } else {
        // Every held/changed label and Δ column of a model's points measures
        // against that model's first point — the run's "Baseline" for it.
        ForEach(blocks) { block in
          pointBlock(block, baseline: BenchCompare.baselineBlock(for: block, in: blocks))
        }
      }
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.surfaceCard, in: RoundedRectangle(cornerRadius: 12))
    .overlay(
      RoundedRectangle(cornerRadius: 12)
        .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
    )
  }

  /// "Compare against…" — picks the stored run the Δ columns measure against.
  /// The run on screen is excluded; none is the default. A Menu of buttons,
  /// not a Picker: the selection is nullable and DESIGN.md § 2.11.4 forbids
  /// binding a Picker to one. Pinned width so picking or clearing a baseline
  /// cannot move the header around it.
  private var compareMenu: some View {
    let candidates = bench.runs.filter { $0.finishedAt != bench.selectedRunAt }
    return Menu {
      Button {
        compareRunAt = nil
      } label: {
        if baselineRun == nil {
          Label("None", systemImage: "checkmark")
        } else {
          Text("None")
        }
      }
      if !candidates.isEmpty {
        Divider()
      }
      ForEach(candidates, id: \.finishedAt) { run in
        Button {
          compareRunAt = run.finishedAt
        } label: {
          if baselineRun?.finishedAt == run.finishedAt {
            Label(run.humanSummary, systemImage: "checkmark")
          } else {
            Text(run.humanSummary)
          }
        }
      }
    } label: {
      HStack(spacing: 4) {
        Image(systemName: "arrow.left.arrow.right")
          .font(f(size: 9))
        Text(baselineRun?.humanSummary ?? "Compare against…")
          .font(f(.caption2))
          .lineLimit(1)
          .truncationMode(.middle)
        Image(systemName: "chevron.up.chevron.down")
          .font(f(size: 8))
      }
      .foregroundStyle(.secondary)
    }
    .menuStyle(.borderlessButton)
    .frame(width: 220 * uiScale, alignment: .leading)
    .help(
      "Compare the rows on screen against a stored run: Δ columns appear "
        + "beside DECODE, TTFT, PREFILL and PEAK MEM, coloured by direction."
    )
  }

  /// The stored run on screen — what "Re-run with…" pre-fills from. Nil when
  /// nothing is selected.
  private var shownRun: BenchHistory? {
    guard let at = bench.selectedRunAt else { return nil }
    return bench.runs.first { $0.finishedAt == at }
  }

  /// "Re-run with…" — pre-fills the setup from the stored run on screen: its
  /// models and preset set as chips for a multi-preset run, the run-wide
  /// pickers otherwise. Pre-fills only — no run starts until the user presses
  /// Run Benchmark (docs/mockups/benchmark-two-axis.html, "Iterate — re-run
  /// with one knob moved").
  private var rerunMenu: some View {
    let busy = bench.phase != .idle && bench.phase != .done
    return Menu {
      Button {
        if let run = shownRun {
          applyRerun(from: run)
        }
      } label: {
        Label("Re-run with this setup", systemImage: "arrow.counterclockwise")
      }
    } label: {
      HStack(spacing: 4) {
        Image(systemName: "arrow.counterclockwise")
          .font(f(size: 9))
        Text("Re-run with…")
          .font(f(.caption2))
          .lineLimit(1)
        Image(systemName: "chevron.up.chevron.down")
          .font(f(size: 8))
      }
      .foregroundStyle(.secondary)
    }
    .menuStyle(.borderlessButton)
    .fixedSize()
    .disabled(busy || shownRun == nil)
    .help(
      "Pre-fills the setup with this run's models and config set. Nothing runs "
        + "until you press Run Benchmark."
    )
  }

  /// Pre-fills the setup from a stored run. The run-wide pickers are assigned
  /// from the run's own recorded values (the `setLongContext` sink would also
  /// swap the run on screen, which a pre-fill must not do); two or more
  /// presets become chips, so Run takes the models × presets path.
  private func applyRerun(from run: BenchHistory) {
    let setup = BenchmarkEngine.rerunSetup(from: run, presetsAvailable: bench.presets)
    bench.selectedModels = Set(setup.models)
    bench.longContextK = run.longContextK
    bench.aneEnabled = run.params?.aneEnabled ?? bench.aneEnabled
    addedConfigs = setup.presets.count > 1 ? setup.presets : []
  }

  /// Status pill beside a model's name in the breakdown. `fixedSize()` so it
  /// can never be squeezed into the single-line summary text next to it.
  @ViewBuilder
  private func statusBadge(for model: String) -> some View {
    switch runStatus(for: model) {
    case .completed:
      pill("COMPLETED", .green)
    case .active(let done):
      activePill(done: done, total: bench.scenarioCount)
    case .queued:
      pill("QUEUED", .secondary)
    case .none:
      EmptyView()
    }
  }

  /// The RUNNING pill, shared by the per-model and the per-point block
  /// headers so both read identically; only the denominator differs.
  private func activePill(done: Int, total: Int) -> some View {
    HStack(spacing: 3) {
      ProgressView()
        .controlSize(.mini)
      Text("RUNNING (\(done)/\(total))")
        .lineLimit(1)
    }
    .font(f(size: 9, weight: .bold))
    .foregroundStyle(.blue)
    .padding(.horizontal, 5)
    .padding(.vertical, 1.5)
    .background(Color.blue.opacity(0.12), in: Capsule())
    .fixedSize()
  }

  private func pill(_ text: String, _ color: Color) -> some View {
    Text(text)
      .font(f(size: 9, weight: .bold))
      .foregroundStyle(color)
      .lineLimit(1)
      .padding(.horizontal, 5)
      .padding(.vertical, 1.5)
      .background(color.opacity(0.12), in: Capsule())
      .fixedSize()
  }

  private func modelBlock(_ model: String, _ rows: [BenchResult]) -> some View {
    let color = modelColor(for: model)

    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Circle()
          .fill(color)
          .frame(width: 8, height: 8)
        Text(ModelCatalog.displayName(for: model))
          .font(f(.subheadline, .semibold))
          .lineLimit(1)
          .truncationMode(.middle)
        statusBadge(for: model)
        // A single-config run holds one config run-wide: the chip names it
        // the way a measurement point's does, so every block header shows
        // its config (docs/mockups/benchmark-two-axis.html, "Use case A").
        configChip(held: "Baseline · \(bench.longContextK)K", changed: nil)
        // ANE only applies where the knob exists — the label would be a
        // claim the model does not carry anywhere else.
        if let ane = bench.aneStates[model],
          BenchKnob.supportedKnobs(for: model).contains(.ane)
        {
          Text("ANE \(ane)")
            .font(f(.caption2))
            .foregroundStyle(.tertiary)
        }
        blockMean(rows)
        if let o = rows.first?.order, o == bench.plan.count - 1 {
          Text("(ran last, hottest)")
            .font(f(.caption2))
            .foregroundStyle(.tertiary)
        }
      }
      blockMeta(rows)
      if runStatus(for: model) == .queued {
        Text("Waiting for the previous model to finish and unload from memory.")
          .font(f(.caption))
          .foregroundStyle(.tertiary)
          .padding(.vertical, 8)
          .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        grid(rows, expansionKey: model)
      }

      if let activePromptID = expandedPromptByModel[model],
        let result = rows.first(where: { $0.promptID == activePromptID })
      {
        scenarioDetailRow(result)
          .transition(.opacity)
        scenarioPreviewBox(model: model, result: result)
          .transition(.opacity.combined(with: .move(edge: .top)))
      }
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
    .overlay(
      RoundedRectangle(cornerRadius: 8)
        .stroke(Color.primary.opacity(0.04), lineWidth: 0.5)
    )
  }

  /// One measurement point of a multi-config run: the model's rows under one
  /// preset, headed by the model's name with the held/changed chip against
  /// the model's baseline point. Single-preset runs never reach here — they
  /// render per model, exactly as before.
  private func pointBlock(
    _ block: BenchCompare.PointBlock, baseline: BenchCompare.PointBlock?
  ) -> some View {
    let color = modelColor(for: block.model)
    let expansionKey = "point-\(block.order)"
    // The model's first point is its Baseline: it leads the held list and
    // carries no in-run Δ — the model's later points diff against it.
    let isBaselinePoint = baseline?.order == block.order

    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Circle()
          .fill(color)
          .frame(width: 8, height: 8)
        // The name alone — the chip carries the config, so the header never
        // names the same knobs twice (docs/mockups/benchmark-two-axis.html,
        // "Use case B" model heads).
        Text(ModelCatalog.displayName(for: block.model))
          .font(f(.subheadline, .semibold))
          .lineLimit(1)
          .truncationMode(.middle)
        pointStatusBadge(block)
        heldChangedChip(block, baseline: baseline, isBaselinePoint: isBaselinePoint)
        // The point's own ANE verdict: a model-keyed entry would be the run's
        // last ANE point, not this block's preset. Hidden where the model
        // carries no ANE knob — the label would be a claim it does not carry.
        if let ane = bench.aneStates[
          BenchmarkEngine.aneStateKey(model: block.model, preset: block.config?.preset)
        ], BenchKnob.supportedKnobs(for: block.model).contains(.ane) {
          Text("ANE \(ane)")
            .font(f(.caption2))
            .foregroundStyle(.tertiary)
        }
        blockMean(block.rows)
        if bench.results.last?.order == block.order {
          Text("(ran last, hottest)")
            .font(f(.caption2))
            .foregroundStyle(.tertiary)
        }
      }
      blockMeta(block.rows)
      grid(block.rows, expansionKey: expansionKey)

      if let activePromptID = expandedPromptByModel[expansionKey],
        let result = block.rows.first(where: { $0.promptID == activePromptID })
      {
        scenarioDetailRow(result)
          .transition(.opacity)
        scenarioPreviewBox(model: expansionKey, result: result)
          .transition(.opacity.combined(with: .move(edge: .top)))
      }
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
    .overlay(
      RoundedRectangle(cornerRadius: 8)
        .stroke(Color.primary.opacity(0.04), lineWidth: 0.5)
    )
  }

  /// The first line's figures a block's header carries after its status: the
  /// mean decode tok/s. The memory/total/load figures moved to the second
  /// line (`blockMeta`) so the header never wraps the model name. Shared by
  /// the per-model and the per-point headers so both read identically.
  @ViewBuilder
  private func blockMean(_ rows: [BenchResult]) -> some View {
    let ok = rows.filter { $0.metrics.error == nil && $0.metrics.skipped == nil }
    let outTps = ok.compactMap { $0.metrics.outputTps }
    let mean = outTps.isEmpty ? nil : outTps.reduce(0, +) / Double(outTps.count)

    if let mean {
      Text(String(format: "mean %.1f tok/s", mean))
        .font(f(.caption, .medium))
        .foregroundStyle(.primary)
    }
  }

  /// The second line of a block's header: memory avg/peak, total wall time
  /// and load, in caption tertiary — the figures that used to crowd the
  /// model name onto a wrapping first line. Shared by the per-model and the
  /// per-point headers so both read identically.
  @ViewBuilder
  private func blockMeta(_ rows: [BenchResult]) -> some View {
    if let text = blockMetaText(rows) {
      Text(text)
        .font(f(.caption))
        .foregroundStyle(.tertiary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  /// The figures `blockMeta` renders, one " · "-joined line; nil when the
  /// block has nothing measured to report.
  private func blockMetaText(_ rows: [BenchResult]) -> String? {
    let ok = rows.filter { $0.metrics.error == nil && $0.metrics.skipped == nil }

    let times = ok.compactMap { $0.metrics.elapsed }
    let total = times.isEmpty ? nil : times.reduce(0, +)

    let mems = ok.compactMap { $0.metrics.memoryGiB }
    let avgMem = mems.isEmpty ? nil : mems.reduce(0, +) / Double(mems.count)
    let peakMem = mems.max()

    var parts: [String] = []
    if let avgMem, let peakMem {
      parts.append(String(format: "mem avg %.1fG (peak %.1fG)", avgMem, peakMem))
    }
    if let total {
      parts.append(String(format: "total %.1fs", total))
    }
    if let load = rows.first?.loadSeconds {
      parts.append(String(format: "load %.1fs", load))
    }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  /// The "held: … / changed: …" chip a block header carries — attribution
  /// made visible: what stayed, what this point moved. The run-wide context
  /// is held by every point; the model's first point leads the list with
  /// "Baseline". The preset's knobs split against the baseline point's
  /// preset; a stamp that predates the preset axis reads as its own label.
  private func heldChangedChip(
    _ block: BenchCompare.PointBlock, baseline: BenchCompare.PointBlock?,
    isBaselinePoint: Bool
  ) -> some View {
    let baselinePreset = baseline?.config?.preset
    let knobLabels = block.config?.preset.flatMap { preset in
      baselinePreset.map { BenchCompare.configChangeLabels(base: $0, to: preset) }
    }
    let held: [String]
    let changed: String?
    if let knobLabels {
      held =
        (isBaselinePoint ? ["Baseline"] : []) + ["\(bench.longContextK)K"]
        + (knobLabels.held.isEmpty ? [] : [knobLabels.held])
      changed = isBaselinePoint ? nil : (knobLabels.changed.isEmpty ? nil : knobLabels.changed)
    } else if let config = block.config {
      held = [config.configLabel]
      changed = nil
    } else {
      held = []
      changed = nil
    }
    return Group {
      if !held.isEmpty || changed != nil {
        configChip(held: held.joined(separator: " · "), changed: changed)
      }
    }
  }

  /// The config chip of a block header: "held: …" in tertiary, the optional
  /// "· changed: …" in warning semibold — DESIGN.md § 2.4: changed values
  /// inside a chip use warning semibold; held values text-tertiary.
  private func configChip(held: String, changed: String?) -> some View {
    HStack(spacing: 4) {
      Text("held: \(held)")
        .foregroundStyle(.tertiary)
      if let changed {
        Text("· changed: \(changed)")
          .foregroundStyle(.orange)
          .fontWeight(.semibold)
      }
    }
    .font(f(.caption2))
    .lineLimit(1)
    .padding(.horizontal, 6)
    .padding(.vertical, 2)
    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 4))
  }

  /// Where one measurement-point block stands. A block exists only once its
  /// point has rows: in flight, complete — the run is done, or every scenario
  /// the point's own config issued has a row — or, cancelled mid-point,
  /// partial with no badge, the same honesty the per-model status gives.
  private func pointStatus(
    _ block: BenchCompare.PointBlock, expected: [String]
  ) -> ModelRunStatus {
    if let pp = bench.pointProgress, pp.index - 1 == block.order {
      return .active(done: block.rows.count)
    }
    if bench.phase == .done { return .completed }
    let measured = Set(block.rows.map(\.promptID))
    if !expected.isEmpty, expected.allSatisfy({ measured.contains($0) }) {
      return .completed
    }
    return .none
  }

  @ViewBuilder
  private func pointStatusBadge(_ block: BenchCompare.PointBlock) -> some View {
    // Every point issues the run's prompt set — the context size is a
    // run-wide picker, not a per-point knob.
    let expected = BenchCompare.pointScenarioIDs(
      runScenarioIDs: bench.runScenarioIDs, longContextK: bench.longContextK)
    switch pointStatus(block, expected: expected) {
    case .completed:
      pill("COMPLETED", .green)
    case .active(let done):
      activePill(done: done, total: expected.count)
    default:
      EmptyView()
    }
  }

  @ViewBuilder
  var statusLine: some View {
    switch bench.phase {
    case .idle:
      EmptyView()
    case .loading(let m, _, _):
      // The point's position is already in the progress text; no count here.
      Text(pointProgressText(model: m, detail: "loading…"))
        .font(f(.caption)).foregroundStyle(.secondary)
    case .running(let m, let p):
      Text(pointProgressText(model: m, detail: "scenario \(p)…"))
        .font(f(.caption)).foregroundStyle(.secondary)
    case .done:
      Text("Completed").font(f(.caption)).foregroundStyle(.green)
    case .failed(let m):
      note(m, .red)
    }
  }

}
