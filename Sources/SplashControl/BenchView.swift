import AppKit
import SwiftUI

/// Benchmark controls + results, presented in the Benchmark nested tab.
///
/// Designed conforming to DESIGN.md:
/// - Isolated in its own nested sub-tab so synthetic testing does not collide with rolling history.
/// - Configuration and status housed in styled container cards.
/// - Tabular results aligned with monospaced figures and clear scenario inspection.
struct BenchSection: View {
  @Environment(\.uiScale) private var uiScale
  var f: ScaledFont { ScaledFont(s: uiScale) }
  @ObservedObject var bench: BenchmarkEngine
  /// Track expanded scenario preview per model. Keyed by model ID, value is promptID.
  @State var expandedPromptByModel: [String: String] = [:]

  private let promptOrder = ["instruction", "reasoning", "code_gen", "long_ctx_8k", "vision"]

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      head
      configCard
      if !ModelCatalog.installed().isEmpty || !bench.plan.isEmpty { planCard }
      if !bench.results.isEmpty {
        comparison
        resultsCard
      } else if bench.phase == .idle || bench.phase == .done {
        // `.done` counts: `run()` clears `results` but leaves the phase
        // alone until `execute` sets the first `.loading`, and moving the
        // context picker to an unmeasured size does the same. Neither is
        // "no results" — it is "nothing on screen", and the placeholder
        // is what keeps the page from going blank below.
        emptyState
      }
      if case .failed(let m) = bench.phase {
        note(m, .red)
      }
    }
    // Only the results block swaps, and only between two fixed-size states.
    .animation(.easeInOut(duration: 0.2), value: bench.results.isEmpty)
    // Re-point the ANE picker at the saved value and sync available models each time the tab is opened.
    .onAppear {
      bench.syncAneEnabled()
      bench.syncAvailableModels()
    }
  }

  private var head: some View {
    HStack(alignment: .center, spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text("Model Benchmark Suite")
          .font(f(.title3, .semibold))
          .lineLimit(1)
        Text("Standardized synthetic evaluation across installed models under fixed rule sets.")
          .font(f(.caption))
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
      Spacer(minLength: 12)
      runBadge
    }
  }

  /// The one header control on the right. Always present and always the same
  /// width, so switching context size cannot move anything: a menu when more
  /// than one run is stored, the plain badge otherwise, both drawn from the
  /// same content so the two states differ by a chevron and not by a reflow.
  private var runBadge: some View {
    let busy = bench.phase != .idle && bench.phase != .done
    let content = HStack(spacing: 6) {
      Image(systemName: bench.runs.count > 1 ? "clock.arrow.circlepath" : "clock")
        .font(f(.caption2))
      Text(bench.runs.count > 1 ? bench.selectedRunSummary : bench.lastRunBadgeText)
        .font(f(.caption2))
        .lineLimit(1)
      if bench.runs.count > 1 {
        Image(systemName: "chevron.up.chevron.down")
          .font(f(size: 8))
      }
    }
    .foregroundStyle(.secondary)
    .padding(.horizontal, 10)
    .padding(.vertical, 5)
    .frame(width: 380 * uiScale, alignment: .trailing)
    .background(Color.primary.opacity(0.04), in: Capsule())

    return Group {
      if bench.runs.count > 1 {
        // A Picker here rendered blank when `selectedRunAt` was nil, which
        // is exactly the state an unmeasured context size puts it in.
        Menu {
          ForEach(bench.runs, id: \.finishedAt) { run in
            Button {
              bench.selectRun(at: run.finishedAt)
            } label: {
              if run.finishedAt == bench.selectedRunAt {
                Label(run.humanSummary, systemImage: "checkmark")
              } else {
                Text(run.humanSummary)
              }
            }
          }
          // Destructive, so disabled mid-run: the run in flight has not
          // been archived yet, so `selectedRunAt` still names the run
          // on screen and deleting it would throw away the baseline
          // the numbers are being compared against.
          Divider()
          Button(role: .destructive) {
            bench.deleteCurrentRun()
          } label: {
            Label("Delete Selected Run", systemImage: "trash")
          }
          .disabled(busy || bench.selectedRunAt == nil)
          Button(role: .destructive) {
            bench.clearAllHistory()
          } label: {
            Label("Clear All Stored Runs…", systemImage: "trash.fill")
          }
          .disabled(busy)
        } label: {
          content
        }
        .menuStyle(.borderlessButton)
        .frame(width: 380 * uiScale, alignment: .trailing)
        .help(
          "Stored benchmark runs, one per parameter set. Re-running a set replaces its entry; a run under different settings is kept beside it."
        )
      } else {
        content
      }
    }
  }

  /// Nothing has been measured at the context size the picker is on. Shown
  /// instead of empty charts, so a cleared selection reads as "not measured
  /// yet" rather than as a run that produced nothing.
  private var emptyState: some View {
    VStack(spacing: 10) {
      Image(systemName: "gauge.with.dots.needle.bottom.50percent")
        .font(f(size: 32))
        .foregroundStyle(.tertiary)
      Text("No Benchmark Recorded for \(bench.longContextK)K Context")
        .font(f(.headline))
        .foregroundStyle(.secondary)
      Text(
        "Run Benchmark to measure model throughput, prefill latency and memory under a "
          + "\(bench.longContextK)K context window."
          + (bench.runs.isEmpty
            ? ""
            : " \(bench.runs.count) other parameter set\(bench.runs.count == 1 ? " is" : "s are") "
              + "stored — pick one from the menu above to compare.")
      )
      .font(f(.caption))
      .foregroundStyle(.tertiary)
      .multilineTextAlignment(.center)
    }
    .padding(.vertical, 48)
    .padding(.horizontal, 24)
    // A floor, so clearing the results cannot collapse the window from a full
    // page of cards to a single caption.
    .frame(maxWidth: .infinity, minHeight: 280)
    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    .overlay(
      RoundedRectangle(cornerRadius: 12)
        .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
    )
  }

  private var configCard: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("BENCHMARK CONFIGURATION")
        .font(f(.caption2, .bold))
        .foregroundStyle(.secondary)

      // Three columns, not two spacers. Equal flexible wings around a rigid centre
      // put the picker on the card's true midpoint whatever the buttons'
      // widths are (they differ by ~35 pt, which skewed it), and `.fixedSize()`
      // on the centre makes it non-negotiable in the other direction: as a
      // flexible member between two spacers it was offered 2.67 pt for its
      // label after the rigid 228 pt picker took the rest, and SwiftUI wrapped
      // "Context:" one character per line.
      HStack(spacing: 0) {
        Button {
          pickImage()
        } label: {
          // "(Optional)" moved to the help: the row funds its width for the
          // ANE picker, and the help already opens with "Optional.".
          Label(
            bench.imagePath.map { imageLabel($0) } ?? "Add Image",
            systemImage: "photo")
        }
        .controlSize(.regular)
        .disabled(bench.isExternal || (bench.phase != .idle && bench.phase != .done))
        .help(
          "Optional. Adds a 5th vision prompt, applied to every model. Without it that prompt is skipped."
        )
        .frame(maxWidth: .infinity, alignment: .leading)

        HStack(spacing: 12) {
          HStack(spacing: 8) {
            Text("Context:")
              .font(f(.subheadline))
              .foregroundStyle(.secondary)
              .lineLimit(1)
            FixedSegmented(
              width: 228, titles: BenchRules.LongContext.options.map { "\($0)K" },
              values: BenchRules.LongContext.options,
              selection: Binding(
                get: { bench.longContextK },
                set: { bench.setLongContext($0) })
            )
            .frame(width: 228 * uiScale)
            .disabled(bench.phase != .idle && bench.phase != .done)
            .help("Size of the long-context scenario (KV cache stress test).")
          }
          .fixedSize()
          HStack(spacing: 8) {
            Text("ANE:")
              .font(f(.subheadline))
              .foregroundStyle(.secondary)
              .lineLimit(1)
            FixedSegmented(
              width: 100, titles: ["on", "off"], values: [true, false],
              selection: $bench.aneEnabled
            )
            .frame(width: 100 * uiScale)
            .disabled(bench.phase != .idle && bench.phase != .done)
            .help(
              "Neural Engine prefill split for this run. on = the 1.3.0 default, "
                + "the engine decides; off = force --disable-ane (GPU-only prefill). "
                + "Preselected from your Settings value, which is restored after the run; "
                + "the measured state is stamped on the results instead.")
          }
        }
        .fixedSize()

        Button {
          if bench.phase == .idle || bench.phase == .done {
            bench.run()
          } else {
            bench.cancel()
          }
        } label: {
          if bench.phase == .idle || bench.phase == .done {
            Label("Run Benchmark", systemImage: "play.fill")
          } else {
            Label("Cancel", systemImage: "stop.fill")
          }
        }
        .buttonStyle(.borderedProminent)
        .tint(bench.phase == .idle || bench.phase == .done ? .blue : .red)
        .controlSize(.regular)
        .disabled(
          bench.isExternal
            || ((bench.phase == .idle || bench.phase == .done) && bench.selectedModels.isEmpty)
        )
        .frame(maxWidth: .infinity, alignment: .trailing)
      }

      if bench.isExternal {
        HStack(spacing: 8) {
          Image(systemName: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
          Text(
            "Server not owned by this tray — use Restart Server in the menu bar first to benchmark installed models."
          )
          .font(f(.caption))
          .foregroundStyle(.orange)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
      }

      if bench.phase != .idle && bench.phase != .done {
        HStack(spacing: 10) {
          ProgressView()
            .controlSize(.small)
          statusLine
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
      }
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    .overlay(
      RoundedRectangle(cornerRadius: 12)
        .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
    )
  }

  /// Where one model stands in the sequential run.
  ///
  /// Read from `phase`, which *names* the model in flight, rather than
  /// inferred from row counts. The alternative — "the models with rows so far
  /// number my index in the plan" — holds only while every earlier model
  /// produced at least one row, and it cannot tell loading from running.
  enum ModelRunStatus: Equatable {
    case completed
    case active(done: Int)
    case queued
    /// Nothing is claimed: no run in flight, or this model has no rows yet.
    case none

    var isActive: Bool {
      switch self {
      case .active: return true
      default: return false
      }
    }
  }

  func runStatus(for model: String) -> ModelRunStatus {
    let rows = bench.results.filter { $0.model == model }.count
    if rows >= bench.scenarioCount || (bench.phase == .done && rows > 0) {
      return .completed
    }
    switch bench.phase {
    // Two cases, not one comma-separated case: `where` binds to the last
    // pattern only, so `case .loading(let m,…), .running(let m,…) where m == model`
    // would leave a loading model falling through to `.queued`.
    case .loading(let m, _, _) where m == model:
      return .active(done: rows)
    case .running(let m, _) where m == model:
      return .active(done: rows)
    case .idle, .done, .failed:
      return .none
    default:
      return .queued
    }
  }

  private var planCard: some View {
    let isRunning = bench.phase != .idle && bench.phase != .done
    // One flexible column per ~220 pt of chip: the grid wraps into as many
    // rows as the window needs. A flat HStack of fixedSize buttons was the
    // only child wider than the window, and SwiftUI centred that overflow,
    // clipping every card on both ends.
    let columns = [GridItem(.adaptive(minimum: 220 * uiScale), spacing: 8)]
    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Text("SELECTED MODELS:")
          .font(f(size: 10, weight: .bold))
          .foregroundStyle(.secondary)
        Text(
          isRunning ? "\(bench.plan.count) in run order" : "\(bench.selectedModels.count) selected"
        )
        .font(f(size: 10, design: .monospaced))
        .foregroundStyle(.tertiary)
      }

      if isRunning {
        // One step per model rather than a flat "1 · name  2 · name" line:
        // the run is sequential, so the row should show which model is in
        // flight and not just what the order is. The number carries the
        // order, so no arrows are needed between chips.
        LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
          ForEach(Array(bench.plan.enumerated()), id: \.element) { idx, model in
            let status = runStatus(for: model)
            HStack(spacing: 4) {
              switch status {
              case .completed:
                Image(systemName: "checkmark.circle.fill")
                  .font(f(size: 11))
                  .foregroundStyle(.green)
              case .active:
                ProgressView()
                  .controlSize(.mini)
              case .queued, .none:
                Text("\(idx + 1)")
                  .font(f(size: 10, weight: .bold, design: .monospaced))
                  .foregroundStyle(.tertiary)
              }
              Text(ModelCatalog.displayName(for: model))
                .font(f(size: 11, design: .monospaced))
                .fontWeight(status.isActive ? .bold : .regular)
                .foregroundStyle(
                  status == .completed
                    ? Color.secondary.opacity(0.8)
                    : (status.isActive ? Color.primary : Color.secondary.opacity(0.55))
                )
                .lineLimit(1)
                .truncationMode(.middle)
              if case .active(let done) = status {
                Text("(\(done)/\(bench.scenarioCount))")
                  .font(f(size: 10, design: .monospaced))
                  .foregroundStyle(.blue)
                  .lineLimit(1)
              }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
      } else {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
          ForEach(ModelCatalog.installed(), id: \.self) { model in
            let isSelected = bench.selectedModels.contains(model)
            Button {
              if isSelected {
                bench.selectedModels.remove(model)
              } else {
                bench.selectedModels.insert(model)
              }
            } label: {
              HStack(spacing: 4) {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                  .font(f(size: 11))
                  .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                Text(ModelCatalog.displayName(for: model))
                  .font(f(size: 11, design: .monospaced))
                  .foregroundStyle(isSelected ? Color.primary : Color.secondary.opacity(0.6))
                  .lineLimit(1)
                  .truncationMode(.middle)
              }
              .frame(maxWidth: .infinity, alignment: .leading)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(model)
          }
        }
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Color.primary.opacity(0.02), in: RoundedRectangle(cornerRadius: 8))
  }

  /// Distinct, harmonious Apple HIG palette for multi-model comparison.
  /// Eliminates duplicated bar colors so each model has a consistent color identity.
  func modelColor(for model: String) -> Color {
    let idx = bench.plan.firstIndex(of: model) ?? 0
    let palette: [Color] = [
      Color(red: 0.04, green: 0.52, blue: 1.0),  // macOS System Blue (#0A84FF)
      Color(red: 0.69, green: 0.32, blue: 0.87),  // macOS System Purple (#AF52DE)
      Color(red: 1.00, green: 0.58, blue: 0.00),  // macOS System Orange (#FF9500)
      Color(red: 0.00, green: 0.78, blue: 0.75),  // macOS System Teal (#00C7BE)
      Color(red: 1.00, green: 0.18, blue: 0.33),  // macOS System Pink (#FF2D55)
      Color(red: 0.35, green: 0.34, blue: 0.84),  // macOS System Indigo (#5856D6)
    ]
    return palette[idx % palette.count]
  }

  /// One row per scenario per model, and the side-by-side bars.
  private var comparison: some View {
    // Completed models only. A half-measured model would contribute a mean
    // over 2 of 5 scenarios and be charted against 5-of-5 models as if the
    // numbers were comparable — which is the whole point of the card.
    let models = bench.plan.filter { runStatus(for: $0) == .completed }
    return VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .firstTextBaseline) {
        Text("BENCHMARK COMPARISON")
          .font(f(.caption2, .bold))
          .foregroundStyle(.secondary)
        Spacer()
        HStack(spacing: 12) {
          ForEach(models, id: \.self) { model in
            HStack(spacing: 4) {
              Circle()
                .fill(modelColor(for: model))
                .frame(width: 6, height: 6)
              Text(ModelCatalog.displayName(for: model))
                .font(f(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            }
          }
        }
      }
      .padding(.horizontal, 4)

      // A placeholder, not an empty card: hiding the whole comparison while
      // the first model is in flight makes the page jump the moment it
      // completes.
      if models.isEmpty {
        Text(
          "No model has finished all \(bench.scenarioCount) scenarios yet — bars appear as each one completes."
        )
        .font(f(.caption))
        .foregroundStyle(.tertiary)
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
      } else {
        barChart(
          title: "Throughput (mean output tok/s — higher is better)",
          models: models, higherIsBetter: true
        ) { model in
          let ok = bench.results.filter {
            $0.model == model
              && $0.metrics.error == nil && $0.metrics.skipped == nil
          }
          let tps = ok.compactMap { $0.metrics.outputTps }
          return tps.isEmpty ? nil : tps.reduce(0, +) / Double(tps.count)
        }
        barChart(
          title: "Prefill (mean TTFT in seconds — lower is better)",
          models: models, higherIsBetter: false, unit: "s"
        ) { model in
          let rows = bench.results.filter {
            $0.model == model
              && $0.metrics.error == nil && $0.metrics.skipped == nil
          }
          let ttft = rows.compactMap { $0.metrics.ttft }
          return ttft.isEmpty ? nil : ttft.reduce(0, +) / Double(ttft.count)
        }
        barChart(
          title: "Memory (mean resident in GiB — lower is better)",
          models: models, higherIsBetter: false, unit: " GiB"
        ) { model in
          let ok = bench.results.filter {
            $0.model == model
              && $0.metrics.error == nil && $0.metrics.skipped == nil
          }
          let mems = ok.compactMap { $0.metrics.memoryGiB }
          return mems.isEmpty ? nil : mems.reduce(0, +) / Double(mems.count)
        }
        barChart(
          title: "Load time (seconds — lower is better)",
          models: models, higherIsBetter: false, unit: "s"
        ) { model in
          bench.results.first { $0.model == model && $0.loadSeconds != nil }?.loadSeconds
        }
      }
    }
    .padding(16)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    .overlay(
      RoundedRectangle(cornerRadius: 12)
        .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
    )
  }

  private func barChart(
    title: String, models: [String],
    higherIsBetter: Bool = true,
    unit: String = "",
    value: (String) -> Double?
  ) -> some View {
    let values = models.map { ($0, value($0)) }
    let present = values.compactMap { $0.1 }
    let bestValue = higherIsBetter ? present.max() : present.min()
    let maxMagnitude = present.max() ?? 1.0

    return VStack(alignment: .leading, spacing: 6) {
      Text(title)
        .font(f(.caption2, .semibold))
        .foregroundStyle(.secondary)
      if present.isEmpty || maxMagnitude == 0 {
        Text("no data")
          .font(f(.caption2))
          .foregroundStyle(.tertiary)
      } else {
        ForEach(values, id: \.0) { model, v in
          let isBest = (v != nil && bestValue != nil && abs(v! - bestValue!) < 0.001)
          let frac = (v != nil && maxMagnitude > 0) ? (v! / maxMagnitude) : 0
          let color = modelColor(for: model)

          HStack(spacing: 8) {
            HStack(spacing: 5) {
              Circle()
                .fill(color)
                .frame(width: 6, height: 6)
              Text(ModelCatalog.displayName(for: model))
                .font(f(size: 11))
                .lineLimit(1)
            }
            .frame(width: 175 * uiScale, alignment: .leading)

            GeometryReader { geo in
              RoundedRectangle(cornerRadius: 3)
                .fill(color.opacity(isBest ? 1.0 : 0.72))
                .frame(width: max(3, geo.size.width * frac))
            }
            .frame(height: 12)

            HStack(spacing: 4) {
              Text(v.map { String(format: "%.1f", $0) + unit } ?? "—")
                .font(f(size: 11, design: .monospaced))
                .fontWeight(isBest ? .bold : .regular)
                .foregroundStyle(isBest ? Color.green : Color.primary)
                .lineLimit(1)
              if isBest && present.count > 1 {
                Text("BEST")
                  .font(f(size: 8, weight: .bold))
                  .foregroundStyle(.green)
                  .lineLimit(1)
                  .padding(.horizontal, 3.5)
                  .padding(.vertical, 1)
                  .background(Color.green.opacity(0.14), in: RoundedRectangle(cornerRadius: 3))
              }
            }
            .fixedSize(horizontal: true, vertical: false)
            .frame(width: 108 * uiScale, alignment: .trailing)
          }
        }
      }
    }
  }

  func note(_ m: String, _ c: Color) -> some View {
    Text(m).font(f(.caption)).foregroundStyle(c).fixedSize(horizontal: false, vertical: true)
  }

  private func imageLabel(_ path: String) -> String {
    (path as NSString).lastPathComponent
  }

  private func pickImage() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.png, .jpeg]
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.message = "Optional: an image for the vision benchmark prompt"
    if panel.runModal() == .OK, let url = panel.url {
      bench.imagePath = url.path
    }
  }
}
