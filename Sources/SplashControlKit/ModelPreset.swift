import Foundation

/// A named expert-memory / loop-adapter combination for one model family.
public struct ModelPreset: Identifiable, Equatable {
  public enum Kind: String, CaseIterable {
    case maxSpeed
    case lowMemory
    case maxQuality
  }

  public let kind: Kind
  public var id: String { kind.rawValue }
  public let title: String
  public let icon: String
  public let spec: String
  public let gain: String
  public let cost: String
  public let measured: Bool
  public let minMaxMemoryGiB: Int
  public let expertMemory: String?
  public let loopAdapterEnabled: Bool

  private static let display: [Kind: (String, String)] = [
    .maxSpeed: ("Max Speed", "bolt.fill"),
    .lowMemory: ("Low Memory", "leaf.fill"),
    .maxQuality: ("Max Quality", "sparkles"),
  ]

  private static func make(
    _ kind: Kind, _ expert: String?, _ loop: Bool, _ minGiB: Int,
    _ measured: Bool, _ spec: String, _ gain: String, _ cost: String
  ) -> ModelPreset {
    let (title, icon) = display[kind]!
    return ModelPreset(
      kind: kind, title: title, icon: icon, spec: spec, gain: gain, cost: cost,
      measured: measured, minMaxMemoryGiB: minGiB, expertMemory: expert,
      loopAdapterEnabled: loop)
  }

  /// SF Symbol for a kind, also drawn (muted) on a card that is unavailable.
  public static func icon(for kind: Kind) -> String { display[kind]!.1 }

  /// GGUF quant tag after the colon in a model id ("org/repo:Q4_K_XL" → "Q4_K_XL").
  public static func quant(for modelId: String) -> String? {
    guard let tag = modelId.split(separator: ":", maxSplits: 1).dropFirst().first, !tag.isEmpty
    else { return nil }
    return String(tag)
  }

  public static func family(for modelId: String) -> String? {
    if modelId.lowercased().contains("flash-next") { return "Qwen3.8 Flash-Next" }
    if SplashConfig.isQwen4Family(modelId) { return "Qwen4-35B-A3B" }
    return nil
  }

  public static func presets(for config: SplashConfig) -> [Kind: ModelPreset] {
    switch family(for: config.model) {
    case "Qwen3.8 Flash-Next":
      return [
        .maxSpeed: make(
          .maxSpeed, nil, false, 48, true, "experts auto (all resident)",
          "fastest decode", "most RAM"),
        .lowMemory: make(
          .lowMemory, "16G", false, 32, false, "--expert-memory 16G",
          "frees ~16 GiB", "slower decode (SSD reads)"),
      ]
    case "Qwen4-35B-A3B":
      var presets: [Kind: ModelPreset] = [
        .maxSpeed: make(
          .maxSpeed, nil, false, 32, false, "experts auto · loop adapter off",
          "fastest decode", "most RAM"),
        .lowMemory: make(
          .lowMemory, "16G", false, 24, false, "--expert-memory 16G · loop off",
          "frees ~8 GiB", "slower decode (SSD reads)"),
      ]
      if hasLoopAdapter(config) {
        presets[.maxQuality] = make(
          .maxQuality, nil, true, 36, false, "experts auto · loop adapter on",
          "looped reasoning", "~3 passes through middle layers")
      }
      return presets
    default:
      return [:]
    }
  }

  public static func unavailableReason(_ kind: Kind, config: SplashConfig) -> String {
    if presets(for: config)[kind] != nil { return "" }
    switch family(for: config.model) {
    case "Qwen3.8 Flash-Next": return "No loop adapter for Qwen3.8 Flash-Next"
    case "Qwen4-35B-A3B": return "Set a loop adapter folder below first"
    default: return "No preset table for this model family"
    }
  }

  public func matches(_ config: SplashConfig) -> Bool {
    Self.normalised(expertMemory) == Self.normalised(config.expertMemory)
      && loopAdapterEnabled == config.loopAdapterEnabled
  }

  public func set(on config: inout SplashConfig) {
    config.expertMemory = expertMemory
    config.loopAdapterEnabled = loopAdapterEnabled
  }

  private static func hasLoopAdapter(_ config: SplashConfig) -> Bool {
    (config.loopAdapter ?? "").trimmingCharacters(in: .whitespacesAndNewlines) != ""
  }

  private static func normalised(_ value: String?) -> String? {
    value == "auto" ? nil : value
  }
}
