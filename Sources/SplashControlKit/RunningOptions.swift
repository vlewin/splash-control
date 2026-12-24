import Foundation

/// The options the **running** server was started with, read off its own
/// command line — the Metrics tab's third line (DESIGN.md § 2.4 "Metrics
/// header") and the labels of its option-change markers. Display strings only:
/// a saved config value that is not running yet never reaches here.
public struct RunningOptions: Equatable {
  /// Model's last path component, or "" when the command line names none.
  public let model: String
  /// Adapter's last path component, "None" without one.
  public let adapter: String
  public let thinking: String
  public let kvCache: String
  public let context: String
  public let parallel: String
  /// Bare share (`"100"`, `"95"`); the chip appends `%`.
  public let gpu: String

  /// nil when there is no command line at all: no server, so nothing runs.
  public init?(args: [String]?) {
    guard let args else { return nil }
    func value(_ name: String) -> String? {
      ServerArguments.flagValue(name, in: args)
    }
    func lastComponent(_ raw: String?) -> String? {
      guard let raw, !raw.isEmpty else { return nil }
      return (raw as NSString).lastPathComponent
    }

    // A launched argv says `--max-context 256K`, an adopted one echoes what the
    // server got (`262144`); normalizing both to the config's vocabulary makes
    // the two readings of one server equal.
    model = lastComponent(value("--model")) ?? ""
    adapter =
      value("--lora").map { lastComponent(($0 as NSString).standardizingPath) ?? "None" } ?? "None"
    thinking = value("--default-reasoning-effort")?.capitalized ?? "Server default"
    kvCache = value("--kv-format")?.uppercased() ?? "Default"
    context = value("--max-context").map(ServerArguments.normalizedMaxContext) ?? "Default"
    parallel = value("--max-concurrent-requests") ?? "Default"
    gpu = value("--gpu-share") ?? "100"
  }
}

extension RunningOptions {

  /// Adapter, Thinking, KV cache, Context, Parallel, GPU, Power — the § 2.4
  /// "Metrics header" order. The model is the header's own subtitle, not a
  /// chip. GPU shows below 100 %, Heat (after Power) only when elevated.
  public func chips(powerName: String?, thermal: String?) -> [HeaderChip] {
    var chips: [HeaderChip] = [
      HeaderChip(label: "Adapter", value: adapter, isMuted: adapter == "None"),
      HeaderChip(label: "Thinking", value: thinking),
      HeaderChip(label: "KV cache", value: kvCache),
      HeaderChip(label: "Context", value: context),
      HeaderChip(label: "Parallel", value: parallel),
    ]
    if let share = Int(gpu), share < 100 {
      chips.append(HeaderChip(label: "GPU", value: "\(share)%"))
    }
    if let powerName, !powerName.isEmpty {
      chips.append(HeaderChip(label: "Power", value: powerName))
    }
    if let thermal {
      switch thermal.lowercased() {
      case "fair", "serious", "critical":
        chips.append(
          HeaderChip(label: "Heat", value: thermal.capitalized, needsAttention: true))
      default:
        break
      }
    }
    return chips
  }

  /// What moved between two runs, for a chart marker: nil when nothing did,
  /// the one pair when only one option changed, and the first two pairs plus a
  /// `+N` overflow beyond that. Order: Model, Adapter, Thinking, KV cache,
  /// Context, Parallel, GPU.
  nonisolated public static func changeLabel(from: RunningOptions, to: RunningOptions) -> String? {
    func pair(_ label: String, _ before: String, _ after: String) -> String? {
      before == after ? nil : "\(label) \(before) → \(after)"
    }
    var changed: [String] = []
    for entry in [
      ("Model", from.model, to.model), ("Adapter", from.adapter, to.adapter),
      ("Thinking", from.thinking, to.thinking), ("KV cache", from.kvCache, to.kvCache),
      ("Context", from.context, to.context), ("Parallel", from.parallel, to.parallel),
      ("GPU", from.gpu, to.gpu),
    ] {
      if let text = pair(entry.0, entry.1, entry.2) { changed.append(text) }
    }
    guard let first = changed.first else { return nil }
    if changed.count == 1 { return first }
    let head = [first, changed[1]].joined(separator: " · ")
    return changed.count > 2 ? "\(head) · +\(changed.count - 2)" : head
  }
}
