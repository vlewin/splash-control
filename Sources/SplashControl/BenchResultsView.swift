import AppKit
import SwiftUI

extension BenchSection {
  var resultsCard: some View {
    VStack(alignment: .leading, spacing: 14) {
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

      // Every planned model, not only the ones with rows: a run in flight
      // has to show what is still to come, not just what exists so far.
      ForEach(bench.plan, id: \.self) { model in
        modelBlock(model, bench.results.filter { $0.model == model })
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

  /// Status pill beside a model's name in the breakdown. `fixedSize()` so it
  /// can never be squeezed into the single-line summary text next to it.
  @ViewBuilder
  private func statusBadge(for model: String) -> some View {
    switch runStatus(for: model) {
    case .completed:
      pill("COMPLETED", .green)
    case .active(let done):
      HStack(spacing: 3) {
        ProgressView()
          .controlSize(.mini)
        Text("RUNNING (\(done)/\(bench.scenarioCount))")
          .lineLimit(1)
      }
      .font(f(size: 9, weight: .bold))
      .foregroundStyle(.blue)
      .padding(.horizontal, 5)
      .padding(.vertical, 1.5)
      .background(Color.blue.opacity(0.12), in: Capsule())
      .fixedSize()
    case .queued:
      pill("QUEUED", .secondary)
    case .none:
      EmptyView()
    }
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
    let ok = rows.filter { $0.metrics.error == nil && $0.metrics.skipped == nil }
    let outTps = ok.compactMap { $0.metrics.outputTps }
    let mean = outTps.isEmpty ? nil : outTps.reduce(0, +) / Double(outTps.count)

    let times = ok.compactMap { $0.metrics.elapsed }
    let total = times.isEmpty ? nil : times.reduce(0, +)

    let mems = ok.compactMap { $0.metrics.memoryGiB }
    let avgMem = mems.isEmpty ? nil : mems.reduce(0, +) / Double(mems.count)
    let peakMem = mems.max()

    let color = modelColor(for: model)

    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Circle()
          .fill(color)
          .frame(width: 8, height: 8)
        Text(ModelCatalog.displayName(for: model))
          .font(f(.subheadline, .semibold))
        statusBadge(for: model)
        if let ane = bench.aneStates[model] {
          Text("ANE \(ane)")
            .font(f(.caption2))
            .foregroundStyle(.tertiary)
        }
        if let mean {
          Text(String(format: "mean %.1f tok/s", mean))
            .font(f(.caption, .medium))
            .foregroundStyle(.primary)
        }
        if let avgMem, let peakMem {
          Text(String(format: "· mem avg %.1fG (peak %.1fG)", avgMem, peakMem))
            .font(f(.caption))
            .foregroundStyle(.secondary)
        }
        if let total {
          Text(String(format: "· total %.1fs", total))
            .font(f(.caption))
            .foregroundStyle(.secondary)
        }
        if let load = rows.first?.loadSeconds {
          Text(String(format: "· load %.1fs", load))
            .font(f(.caption))
            .foregroundStyle(.tertiary)
        }
        if let o = rows.first?.order, o == bench.plan.count - 1 {
          Text("(ran last, hottest)")
            .font(f(.caption2))
            .foregroundStyle(.tertiary)
        }
      }
      if runStatus(for: model) == .queued {
        Text("Waiting for the previous model to finish and unload from memory.")
          .font(f(.caption))
          .foregroundStyle(.tertiary)
          .padding(.vertical, 8)
          .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        grid(model)
      }

      if let activePromptID = expandedPromptByModel[model],
        let result = rows.first(where: { $0.promptID == activePromptID })
      {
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

  private func grid(_ model: String) -> some View {
    let rows = bench.results.filter { $0.model == model }
    return VStack(spacing: 3) {
      HStack(spacing: 0) {
        cell("PROMPT", width: 96, align: .leading, dim: true)
        cell("EFFORT", width: 50, dim: true)
        cell("TOK/S", width: 58, dim: true)
        cell("PREFILL", width: 58, dim: true)
        cell("TTFT", width: 52, dim: true)
        cell("MEM", width: 48, dim: true)
        cell("IN/OUT TOK", width: 76, dim: true)
        cell("THINK", width: 48, dim: true)
        cell("END", width: 46, dim: true)
        cell("CACHE", width: 44, dim: true)
        cell("TIME", width: 46, dim: true)
        cell("", width: 40, dim: true)
      }
      .font(f(size: 9, weight: .bold))
      .foregroundStyle(.tertiary)

      ForEach(rows) { r in
        let isExpanded = expandedPromptByModel[model] == r.promptID
        HStack(spacing: 0) {
          cell(r.promptID, width: 96, align: .leading, dim: false)
          cell(r.effort, width: 50)
          cell(r.metrics.outputTps.map { String(format: "%.1f", $0) } ?? "—", width: 58)
          cell(r.metrics.promptTps.map { String(format: "%.0f", $0) } ?? "—", width: 58)
          cell(r.metrics.ttft.map { String(format: "%.2f", $0) } ?? "—", width: 52)
          cell(r.metrics.memoryGiB.map { String(format: "%.1fG", $0) } ?? "—", width: 48)
          cell(tokens(r), width: 76)
          cell(think(r), width: 48)
          cell(end(r), width: 46)
          cell(r.metrics.cacheN.map(String.init) ?? "—", width: 44)
          cell(r.metrics.elapsed.map { String(format: "%.2fs", $0) } ?? "—", width: 46)
          Button {
            withAnimation(.easeInOut(duration: 0.18)) {
              if isExpanded {
                expandedPromptByModel[model] = nil
              } else {
                expandedPromptByModel[model] = r.promptID
              }
            }
          } label: {
            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
              .font(f(size: 9, weight: .bold))
              .foregroundStyle(isExpanded ? Color.accentColor : Color.secondary)
              .frame(width: 24, height: 18)
              .background(
                isExpanded ? Color.accentColor.opacity(0.12) : Color.clear,
                in: RoundedRectangle(cornerRadius: 4))
          }
          .buttonStyle(.plain)
          .frame(width: 40, alignment: .center)
          .help(
            isExpanded
              ? "Hide prompt & response preview" : "Inspect prompt & response for \(r.promptID)")
        }
        .font(f(.caption2))
        if let msg = r.metrics.error ?? r.metrics.skipped {
          HStack(spacing: 0) {
            cell(msg, width: 624, align: .leading, dim: true)
          }.font(f(.caption2))
        }
      }
    }
  }

  /// Collapsible scenario preview box rendered inline right after the model bench results table.
  private func scenarioPreviewBox(model: String, result: BenchResult) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      previewHeader(model: model, result: result)
      previewBadges(result: result)
      if let prompt = bench.promptText(result.promptID) {
        promptSnippet(prompt: prompt)
      }
      outputSnippet(result: result)
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.03)))
    .overlay(
      RoundedRectangle(cornerRadius: 8)
        .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
    )
  }

  private func previewHeader(model: String, result: BenchResult) -> some View {
    HStack(spacing: 8) {
      Image(systemName: "text.magnifyingglass")
        .font(f(.caption, .semibold))
        .foregroundStyle(.secondary)
      Text("SCENARIO PREVIEW · \(result.promptID)")
        .font(f(.caption, .bold))
        .foregroundStyle(.primary)
      Text("(\(result.effort) effort)")
        .font(f(.caption2))
        .foregroundStyle(.secondary)
      Spacer()
      Button {
        withAnimation(.easeInOut(duration: 0.18)) {
          expandedPromptByModel[model] = nil
        }
      } label: {
        Image(systemName: "xmark.circle.fill")
          .font(f(.caption))
          .foregroundStyle(.secondary)
      }
      .buttonStyle(.plain)
      .help("Close preview")
    }
  }

  @ViewBuilder
  private func previewBadges(result: BenchResult) -> some View {
    HStack(spacing: 6) {
      if let tps = result.metrics.outputTps {
        metricBadge(title: "OUTPUT", value: String(format: "%.1f tok/s", tps), color: .green)
      }
      if let ttft = result.metrics.ttft {
        metricBadge(title: "TTFT", value: String(format: "%.2fs", ttft), color: .blue)
      }
      if let mem = result.metrics.memoryGiB {
        metricBadge(title: "MEM", value: String(format: "%.1f GiB", mem), color: .orange)
      }
      if let elapsed = result.metrics.elapsed {
        metricBadge(title: "TIME", value: String(format: "%.2fs", elapsed), color: .secondary)
      }
      if let pTok = result.metrics.promptTokens, let cTok = result.metrics.completionTokens {
        metricBadge(title: "TOKENS", value: "\(pTok) in / \(cTok) out", color: .purple)
      }
      if let reason = result.metrics.finishReason {
        metricBadge(
          title: "FINISH", value: reason == "length" ? "truncated" : reason,
          color: reason == "length" ? .orange : .secondary)
      }
    }
  }

  private func promptSnippet(prompt: String) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack {
        Text("PROMPT (\(prompt.count) chars)")
          .font(f(size: 9, weight: .bold))
          .foregroundStyle(.secondary)
        Spacer()
        Button {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(prompt, forType: .string)
        } label: {
          Label("Copy", systemImage: "doc.on.doc")
            .font(f(size: 10))
        }
        .buttonStyle(.link)
      }
      Text(prompt.count > 3_000 ? String(prompt.prefix(3_000)) + " … [truncated preview]" : prompt)
        .font(f(size: 11, design: .monospaced))
        .foregroundStyle(.primary)
        .textSelection(.enabled)
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.04)))
    }
  }

  private func outputSnippet(result: BenchResult) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack {
        Text("MODEL OUTPUT")
          .font(f(size: 9, weight: .bold))
          .foregroundStyle(.secondary)
        if let think = result.metrics.reasoningTokens, think > 0 {
          Text("(\(think) reasoning tokens)")
            .font(f(size: 9))
            .foregroundStyle(.secondary)
        }
        Spacer()
        if let out = result.output, !out.isEmpty {
          Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(out, forType: .string)
          } label: {
            Label("Copy", systemImage: "doc.on.doc")
              .font(f(size: 10))
          }
          .buttonStyle(.link)
        }
      }
      let textToDisplay =
        result.output.flatMap { $0.isEmpty ? nil : $0 }
        ?? result.metrics.error
        ?? result.metrics.skipped
        ?? "(no output recorded)"
      Text(textToDisplay)
        .font(f(size: 11, design: .monospaced))
        .foregroundStyle(.primary)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.04)))
    }
  }

  private func metricBadge(title: String, value: String, color: Color) -> some View {
    HStack(spacing: 3) {
      Text(title)
        .font(f(size: 8, weight: .bold))
        .foregroundStyle(.secondary)
      Text(value)
        .font(f(size: 9, weight: .semibold, design: .monospaced))
        .foregroundStyle(color)
    }
    .padding(.horizontal, 6)
    .padding(.vertical, 2)
    .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
  }

  @ViewBuilder
  var statusLine: some View {
    switch bench.phase {
    case .idle:
      EmptyView()
    case .loading(let m, let i, let n):
      Text("Loading \(i)/\(n) · \(ModelCatalog.displayName(for: m))…")
        .font(f(.caption)).foregroundStyle(.secondary)
    case .running(let m, let p):
      Text("\(ModelCatalog.displayName(for: m)) · Scenario: \(p)…")
        .font(f(.caption)).foregroundStyle(.secondary)
    case .done:
      Text("Completed").font(f(.caption)).foregroundStyle(.green)
    case .failed(let m):
      note(m, .red)
    }
  }

  private func tokens(_ r: BenchResult) -> String {
    guard let i = r.metrics.promptTokens, let o = r.metrics.completionTokens else { return "—" }
    return "\(i)/\(o)"
  }

  private func think(_ r: BenchResult) -> String {
    guard let out = r.metrics.completionTokens, let t = r.metrics.reasoningTokens else {
      return "—"
    }
    return "\(t) (\(max(0, out - t)))"
  }

  private func end(_ r: BenchResult) -> String {
    if r.metrics.contentChars == 0 { return "empty" }
    guard let reason = r.metrics.finishReason else { return "—" }
    return reason == "length" ? "truncated" : reason
  }

  private func cell(
    _ t: String, width: CGFloat, align: Alignment = .trailing,
    dim: Bool = false
  ) -> some View {
    Text(t)
      .font(f(size: 10, design: .monospaced))
      .foregroundStyle(dim ? Color.secondary : Color.primary)
      .frame(width: width, alignment: align)
      .lineLimit(1)
  }
}
