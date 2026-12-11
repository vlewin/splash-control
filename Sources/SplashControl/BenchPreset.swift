import Foundation

// MARK: - Preset

// The CONFIGS axis's cell: a **named preset of server settings** (the spec is
// docs/mockups/benchmark-two-axis.html — a config is a preset like "loop on ·
// t3", not a pair of picker values). Context size stays a run-wide picker,
// deliberately not a knob here: a measurement point varies the model and the
// preset, nothing else. ANE is a knob like the rest (splash 1.8.0:
// `--disable-ane` only affects Qwen3.8-27B — dense FFN, no-op elsewhere).
//
// "t3" in the spec's "loop on · t3" is not a setting of its own: Looped-
// Qwen4-35B-A3B ships each loop variant in a folder of its own
// (`mlx/default_t2`, `mlx/default_t3` — `splash serve --help`), and the
// variant runs the model's middle layers two or three times a token. The
// folder the preset points at carries the variant; `loopVariant` reads it
// back for the label.

/// A named preset of server settings — one cell of the models × configs grid.
/// A nil knob leaves that setting as it is; `Default` sets none.
struct BenchPreset: Codable, Hashable, Identifiable {
  /// Stable identity: the fixed id of `Default`, a minted UUID for user
  /// presets. The archive keys runs and rows on it, so renaming a preset
  /// never rewrites history.
  var id: String
  var name: String
  /// nil = leave the loop state as the model's current settings.
  var loopAdapterEnabled: Bool? = nil
  /// The adapter folder the loop runs from; nil = the current folder. The
  /// folder names the variant ("default_t3" → "t3").
  var loopAdapter: String? = nil
  /// `--max-concurrent-requests` (1...8); nil = leave as current.
  var lanes: Int? = nil
  /// `--kv-format`; nil = leave as current.
  var kvFormat: String? = nil
  /// ANE intent: `true` = engine decides (no `--disable-ane`), `false` =
  /// `--disable-ane`; nil = leave as current. Only Qwen3.8-27B is affected
  /// (splash 1.8.0 — dense FFN; a no-op elsewhere).
  var aneEnabled: Bool? = nil

  /// The one preset every run may use: no overrides, the settings as they
  /// are. Built in, never stored, never deletable. Every model's Baseline
  /// point measures this — the settings as the run found them.
  static let defaultPreset = BenchPreset(id: "default", name: "Default")

  /// The knobs this preset sets, in the spec's wording ("loop on · t3",
  /// "2 lanes", "kv int8", "ane off"), or "" when it sets none.
  var summary: String {
    var parts: [String] = []
    if let loopAdapterEnabled {
      parts.append(Self.loopWord(enabled: loopAdapterEnabled, adapter: loopAdapter))
    }
    if let lanes { parts.append("\(lanes) lanes") }
    if let kvFormat { parts.append("kv \(kvFormat)") }
    if let aneEnabled { parts.append(aneEnabled ? "ane on" : "ane off") }
    return parts.joined(separator: " · ")
  }

  /// The knob cases this preset sets, as `BenchKnob.supportedKnobs` names
  /// them — the gate the run's point builder filters variants through.
  /// `nvfp4` KV is the `kvNvfp4` gate **and** the plain `kvFormat` gate:
  /// it is a `--kv-format` value too, just one only Qwen4 carries.
  var usedKnobs: Set<BenchKnob> {
    var used: Set<BenchKnob> = []
    if loopAdapterEnabled != nil { used.insert(.loop) }
    if let kvFormat {
      used.insert(.kvFormat)
      if kvFormat == "nvfp4" { used.insert(.kvNvfp4) }
    }
    if lanes != nil { used.insert(.lanes) }
    if aneEnabled != nil { used.insert(.ane) }
    return used
  }

  /// The chip / header label: the name, plus the knobs when it sets any.
  var label: String { summary.isEmpty ? name : "\(name) · \(summary)" }

  /// The loop knob's wording: "loop on" with the folder's variant attached
  /// ("loop on · t3"), or "loop off".
  nonisolated static func loopWord(enabled: Bool, adapter: String?) -> String {
    var word = enabled ? "loop on" : "loop off"
    if enabled, let variant = loopVariant(adapter) { word += " · \(variant)" }
    return word
  }

  /// The loop variant an adapter folder names: the trailing "_t<n>" of its
  /// last path component — Looped-Qwen4-35B-A3B ships `mlx/default_t2` and
  /// `mlx/default_t3`, as a local folder or a Hub ref
  /// (`OWNER/REPO:mlx/default_t2`). Nil when the folder names no variant.
  nonisolated static func loopVariant(_ adapter: String?) -> String? {
    guard let adapter else { return nil }
    let tail =
      adapter
      .split(whereSeparator: { $0 == "/" || $0 == ":" })
      .last
      .map(String.init) ?? ""
    guard let mark = tail.range(of: "_t", options: .backwards) else { return nil }
    let digits = tail[mark.upperBound...]
    guard !digits.isEmpty, digits.allSatisfy(\.isNumber) else { return nil }
    return "t\(digits)"
  }
}

// MARK: - Knobs

/// One setting a preset can vary, named for the model-side gate that
/// decides whether a given model supports it.
enum BenchKnob {
  /// `--loop-adapter` (splash 1.7.7+): only a Looped-Qwen4 target.
  case loop
  /// `--kv-format nvfp4` (splash 1.8.0): only a Qwen4-family target.
  case kvNvfp4
  /// `--kv-format` int8/bf16: every model.
  case kvFormat
  /// `--max-concurrent-requests` 1...8 (splash 1.7.1+): every model.
  case lanes
  /// `--disable-ane`: only Qwen3.8-27B — its dense FFN; a no-op elsewhere
  /// (splash 1.8.0).
  case ane

  /// The knobs `model` supports. The splash 1.8.0 facts: `--disable-ane`
  /// only affects Qwen3.8-27B (dense FFN; no-op elsewhere); `--loop-adapter`
  /// and kv `nvfp4` only Qwen4 35B A3B; kv int8/bf16 and lanes 1...8 all
  /// models. The family gates are the app's own —
  /// `SplashConfig.isQwen4Family` for the loop/nvfp4 rows, the substring
  /// check below for the ANE one.
  nonisolated static func supportedKnobs(for model: String) -> Set<BenchKnob> {
    var knobs: Set<BenchKnob> = [.kvFormat, .lanes]
    if SplashConfig.isQwen4Family(model) {
      knobs.formUnion([.loop, .kvNvfp4])
    }
    if isQwen3827B(model) { knobs.insert(.ane) }
    return knobs
  }

  /// The Qwen3.8-27B check the ANE gate uses: substring match on the model
  /// id, hyphen or space, case-insensitive — the same heuristic shape as
  /// `SplashConfig.isQwen4Family`, so a mis-gate drops a variant rather
  /// than passing a flag the target would refuse.
  nonisolated static func isQwen3827B(_ model: String) -> Bool {
    let m = model.lowercased()
    return m.contains("qwen3.8-27b") || m.contains("qwen3.8 27b")
  }
}

// MARK: - Per-model effective settings

/// What a model actually runs with, resolved knob by knob: its per-model
/// profile first (what a model switch applies), else the global setting
/// where the model supports the knob, else the server default. The Baseline
/// chip's summary and the editor's "baseline (<value>)" rows both read from
/// here, so neither can claim a knob the model does not carry — a global
/// `nvfp4` (Qwen4-only) reads as the server default on every other target.
struct BenchModelSettings: Equatable {
  /// `--kv-format`; never nil — the server default is int8.
  var kvFormat: String
  /// `--max-concurrent-requests`; never nil — the server default is 4.
  var lanes: Int
  /// `--disable-ane` as it stands (server-wide, never captured per model).
  var disableAne: Bool
  var loopAdapterEnabled: Bool
  var loopAdapter: String?

  /// The server's own defaults: Config.swift documents `nil = int8` for
  /// `--kv-format` and `nil = 4` for `--max-concurrent-requests`, and
  /// ARCHITECTURE.md § 4.6 pins the lanes default at 4 (splash 1.7.1+).
  nonisolated static let serverDefaultKVFormat = "int8"
  nonisolated static let serverDefaultLanes = 4

  nonisolated static func resolve(model: String, config: SplashConfig) -> BenchModelSettings {
    let supported = BenchKnob.supportedKnobs(for: model)
    let profile = config.profilesByModel[model]
    // The profile is what `setModel` applies, so it wins when present; the
    // loop state of a model outside the family is not its to carry.
    var kv = profile?.kvFormat ?? config.kvFormat
    var loopOn = false
    var adapter: String?
    if let profile {
      loopOn = profile.loopAdapterEnabled
      adapter = profile.loopAdapter
    } else if supported.contains(.loop) {
      loopOn = config.loopAdapterEnabled
      adapter = config.loopAdapter
    }
    // A knob the model does not carry never leaks in: nvfp4 belongs to Qwen4
    // alone, so a global nvfp4 reads as the server default everywhere else.
    if kv == "nvfp4" && !supported.contains(.kvNvfp4) { kv = nil }
    return BenchModelSettings(
      kvFormat: kv ?? serverDefaultKVFormat,
      lanes: config.maxConcurrentRequests ?? serverDefaultLanes,
      disableAne: config.disableAne,
      loopAdapterEnabled: loopOn, loopAdapter: adapter)
  }
}

extension BenchPreset {
  /// True when every knob this preset sets already holds the model's baseline
  /// value — offering it would measure the Baseline a second time.
  nonisolated func isEqualToBaseline(_ s: BenchModelSettings) -> Bool {
    if let kvFormat, kvFormat != s.kvFormat { return false }
    if let lanes, lanes != s.lanes { return false }
    if let loopAdapterEnabled {
      if loopAdapterEnabled != s.loopAdapterEnabled { return false }
      if loopAdapterEnabled, (loopAdapter ?? s.loopAdapter) != s.loopAdapter { return false }
    }
    if let aneEnabled, (aneEnabled == false) != s.disableAne { return false }
    return true
  }

  /// This preset with every knob that already equals the model's Baseline
  /// dropped, so labels and the run name only what actually changes.
  nonisolated func reduced(against s: BenchModelSettings) -> BenchPreset {
    var r = self
    if r.kvFormat == s.kvFormat { r.kvFormat = nil }
    if r.lanes == s.lanes { r.lanes = nil }
    if let on = r.loopAdapterEnabled, on == s.loopAdapterEnabled,
      !on || (r.loopAdapter ?? s.loopAdapter) == s.loopAdapter
    {
      r.loopAdapterEnabled = nil
      r.loopAdapter = nil
    }
    if let ane = r.aneEnabled, (ane == false) == s.disableAne { r.aneEnabled = nil }
    return r
  }
}

/// The settings the preset axis writes, as they stand in the app config.
/// Three live in the per-model profile (`kvFormat`, `loopAdapter`,
/// `loopAdapterEnabled` — a model switch captures and applies them); lanes
/// (`--max-concurrent-requests`) and `disableAne` (`--disable-ane`) are
/// server-wide. The bench snapshots these at run start, writes per-point
/// overrides, and puts them all back when the run ends or is cancelled.
struct BenchKnobs: Equatable {
  var kvFormat: String?
  var loopAdapter: String?
  var loopAdapterEnabled: Bool
  /// `--max-concurrent-requests`; nil = the server default.
  var lanes: Int?
  /// `--disable-ane`; server-wide spawn argument.
  var disableAne: Bool

  init(_ config: SplashConfig) {
    kvFormat = config.kvFormat
    loopAdapter = config.loopAdapter
    loopAdapterEnabled = config.loopAdapterEnabled
    lanes = config.maxConcurrentRequests
    disableAne = config.disableAne
  }
}
