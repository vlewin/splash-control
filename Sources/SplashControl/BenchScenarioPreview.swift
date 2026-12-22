import AppKit
import SplashControlKit
import SwiftUI

// The collapsible scenario preview — prompt, badges, model output — split out
// of BenchResultsView.swift so each view file stays near the ~600-line ceiling
// (AGENTS.md § 10: one concern per file).

extension BenchSection {
  /// Collapsible scenario preview box rendered inline right after the model bench results table.
  /// Not private: BenchResultsView.swift calls it from the other file's
  /// extensions (its helpers stay private to this one).
  func scenarioPreviewBox(model: String, result: BenchResult) -> some View {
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
}
