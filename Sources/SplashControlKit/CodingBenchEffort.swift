import Foundation

/// Harbor per-agent `--effort` policy: menu values, default, and argv shape.
public enum CodingBenchEffort {
  /// Harbor 0.28.0 menus. Agents missing here take no --effort (omitted).
  private static let optionsByAgent: [String: [String]] = [
    "terminus-2": ["none", "minimal", "low", "medium", "high", "xhigh", "max", "default"],
    "claude-code": ["low", "medium", "high", "xhigh", "max"],
    "codex": ["none", "minimal", "low", "medium", "high", "xhigh", "max"],
    "mini-swe-agent": ["none", "minimal", "low", "medium", "high", "xhigh", "max"],
    // OpenCode 2.x model variant (`provider/model#high`); sends reasoning_effort.
    "opencode-v2": ["low", "medium", "high"],
    "pi": ["off", "minimal", "low", "medium", "high", "xhigh", "max"],
  ]

  /// Menu values per agent; nil means the agent takes no --effort (omitted).
  public static func options(for agent: String) -> [String]? { optionsByAgent[agent] }

  /// Default menu value per agent; nil when --effort is omitted.
  public static func defaultOption(for agent: String) -> String? { optionsByAgent[agent]?.first }

  /// Valid stored value wins; otherwise the agent's default; nil means omit --effort.
  public static func resolve(_ effort: String, for agent: String) -> String? {
    guard let options = optionsByAgent[agent] else { return nil }
    return options.contains(effort) ? effort : options.first
  }

  /// ["--effort", value], or [] when omitted.
  public static func arguments(_ effort: String, for agent: String) -> [String] {
    guard let value = resolve(effort, for: agent) else { return [] }
    return ["--effort", value]
  }
}
