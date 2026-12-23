import Foundation
import SplashControlKit
import Testing

// The presets axis: the label wording a chip and a stamp carry, the loop
// variant read back from an adapter folder, and the per-model gating a
// point's preset resolves through.

private let base = BenchKnobs(SplashConfig())

// MARK: - Per-model effective settings

private let qwen4Model = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"
private let qwen36Model = "mlx-community/Qwen3.6-35B-A3B-4bit"
private let qwen3827Model = "mlx-community/Qwen3.8-27B-4bit"
private let museGlimmerModel = "acme/Muse-Glimmer-7B"

private let plainSettings = BenchModelSettings(
  kvFormat: "int8", disableAne: false, loopAdapterEnabled: false, loopAdapter: nil)

private let t3Folder = "/adapters/qwen4-t3/mlx/default_t3"
@Test("summary: the knobs in the spec's wording, nothing when none are set")
func summaryDerives() {
  #expect(BenchPreset.defaultPreset.summary == "")
  let full = BenchPreset(
    id: "x", name: "Fast", loopAdapterEnabled: false, kvFormat: "int8")
  #expect(full.summary == "loop off · kv int8")
  // A nil knob sets nothing and reads as nothing.
  let sparse = BenchPreset(id: "y", name: "Y", kvFormat: "int8")
  #expect(sparse.summary == "kv int8")
  // The ANE knob reads "ane on" / "ane off".
  #expect(BenchPreset(id: "z", name: "Z", aneEnabled: false).summary == "ane off")
  #expect(BenchPreset(id: "z", name: "Z", aneEnabled: true).summary == "ane on")
  #expect(
    BenchPreset(
      id: "w", name: "W", loopAdapterEnabled: true, kvFormat: "int8",
      aneEnabled: false).summary == "loop on · kv int8 · ane off")
}


@Test("label: the name alone when no knob is set, name plus summary otherwise")
func labelDerives() {
  #expect(BenchPreset.defaultPreset.label == "Default")
  let full = BenchPreset(
    id: "x", name: "Fast", loopAdapterEnabled: true, loopAdapter: "OWNER/REPO:mlx/default_t3")
  #expect(full.label == "Fast · loop on · t3")
}


@Test("loopVariant: the trailing _t<n> of the folder's last path component")
func loopVariantDerives() {
  #expect(BenchPreset.loopVariant("mlx/default_t3") == "t3")
  #expect(BenchPreset.loopVariant("OWNER/REPO:mlx/default_t2") == "t2")
  #expect(BenchPreset.loopVariant("/some/dir/default_t3") == "t3")
  // No variant named: nil, not a guess.
  #expect(BenchPreset.loopVariant(nil) == nil)
  #expect(BenchPreset.loopVariant("mlx/default") == nil)
  #expect(BenchPreset.loopVariant("mlx/txt") == nil)
  #expect(BenchPreset.loopVariant("mlx/t_3") == nil)
}

// MARK: - Per-model gating


@Test("supportedKnobs: Qwen4 carries loop and nvfp4, every model kv")
func supportedKnobsQwen4() {
  let knobs = BenchKnob.supportedKnobs(for: "mlx-community/Looped-Qwen4-35B-A3B-4bit")
  #expect(knobs == [.loop, .kvNvfp4, .kvFormat])
}


@Test("supportedKnobs: Qwen3.8-27B is the only ANE target")
func supportedKnobsAne() {
  let hyphen = BenchKnob.supportedKnobs(for: "mlx-community/Qwen3.8-27B-4bit")
  #expect(hyphen == [.kvFormat, .ane])
  // The space form and any casing read the same.
  #expect(BenchKnob.supportedKnobs(for: "Qwen3.8 27B") == hyphen)
  #expect(BenchKnob.supportedKnobs(for: "qwen3.8-27b") == hyphen)
  // Not the family: a Qwen4 target gains no ANE knob, and a 27B that is not
  // Qwen3.8 gains none either.
  #expect(!BenchKnob.supportedKnobs(for: "mlx-community/Qwen4-35B-A3B").contains(.ane))
  #expect(!BenchKnob.supportedKnobs(for: "mlx-community/Qwen3.8-8B-4bit").contains(.ane))
}


@Test("supportedKnobs: any other model carries only the universal knobs")
func supportedKnobsOther() {
  #expect(BenchKnob.supportedKnobs(for: "Inkling-small") == [.kvFormat])
  #expect(BenchKnob.supportedKnobs(for: "mlx-community/Llama-3.3-70B") == [.kvFormat])
}


@Test("supportedKnobs: Muse Glimmer carries the q4 KV knob")
func supportedKnobsMuse() {
  #expect(BenchKnob.supportedKnobs(for: museGlimmerModel) == [.kvFormat, .kvQ4])
  // A non-Muse target carries none of it.
  #expect(!BenchKnob.supportedKnobs(for: qwen4Model).contains(.kvQ4))
  #expect(!BenchKnob.supportedKnobs(for: qwen3827Model).contains(.kvQ4))
}


@Test("usedKnobs: the preset's set knobs read as gate cases")
func usedKnobsMap() {
  #expect(BenchPreset.defaultPreset.usedKnobs.isEmpty)
  #expect(
    BenchPreset(id: "x", name: "X", kvFormat: "nvfp4").usedKnobs == [.kvFormat, .kvNvfp4])
  #expect(
    BenchPreset(id: "x", name: "X", kvFormat: "q4_gs32_zpf16").usedKnobs == [.kvFormat, .kvQ4])
  #expect(
    BenchPreset(
      id: "x", name: "X", loopAdapterEnabled: true, aneEnabled: false
    ).usedKnobs == [.loop, .ane])
}

// MARK: - Adapter folder scan


@Test("BenchModelSettings: the profile wins over the global setting")
func settingsProfileWins() {
  var config = SplashConfig()
  config.kvFormat = "bf16"
  var profile = ModelProfile()
  profile.kvFormat = "nvfp4"
  profile.loopAdapterEnabled = true
  profile.loopAdapter = t3Folder
  config.profilesByModel[qwen4Model] = profile
  let s = BenchModelSettings.resolve(model: qwen4Model, config: config)
  #expect(s.kvFormat == "nvfp4")
  #expect(s.loopAdapterEnabled)
  #expect(s.loopAdapter == t3Folder)
}


@Test("BenchModelSettings: a global nvfp4 never leaks to a model that does not carry it")
func settingsNoNvfp4Leak() {
  var config = SplashConfig()
  config.kvFormat = "nvfp4"
  // No profile: the global value stands where the model carries the knob.
  #expect(BenchModelSettings.resolve(model: qwen4Model, config: config).kvFormat == "nvfp4")
  // Elsewhere it drops to the server default instead of leaking.
  #expect(BenchModelSettings.resolve(model: qwen36Model, config: config).kvFormat == "int8")
  #expect(BenchModelSettings.resolve(model: qwen3827Model, config: config).kvFormat == "int8")
  // A supported global value still reads through.
  config.kvFormat = "bf16"
  #expect(BenchModelSettings.resolve(model: qwen36Model, config: config).kvFormat == "bf16")
}


@Test("BenchModelSettings: a global q4 never leaks to a model that does not carry it")
func settingsNoQ4Leak() {
  var config = SplashConfig()
  config.kvFormat = "q4_gs32_zpf16"
  // The Muse target carries it, so its own row reads q4.
  #expect(BenchModelSettings.resolve(model: museGlimmerModel, config: config).kvFormat == "q4_gs32_zpf16")
  // Elsewhere it drops to the server default instead of leaking.
  #expect(BenchModelSettings.resolve(model: qwen4Model, config: config).kvFormat == "int8")
  #expect(BenchModelSettings.resolve(model: qwen3827Model, config: config).kvFormat == "int8")
}


@Test("BenchModelSettings: unset knobs read the server defaults")
func settingsServerDefaults() {
  let s = BenchModelSettings.resolve(model: qwen3827Model, config: SplashConfig())
  #expect(s.kvFormat == "int8")
  #expect(s.disableAne == false)
  #expect(s.loopAdapterEnabled == false)
  // The loop state of a model outside the family is not its to carry.
  var config = SplashConfig()
  config.loopAdapterEnabled = true
  config.loopAdapter = t3Folder
  #expect(!BenchModelSettings.resolve(model: qwen36Model, config: config).loopAdapterEnabled)
}


@Test("isEqualToBaseline: every set knob already at the model's value")
func isEqualToBaselineDerives() {
  #expect(BenchPreset(id: "x", name: "X", kvFormat: "int8").isEqualToBaseline(plainSettings))
  #expect(
    BenchPreset(id: "x", name: "X", aneEnabled: false).isEqualToBaseline(
      BenchModelSettings(
        kvFormat: "int8", disableAne: true, loopAdapterEnabled: false, loopAdapter: nil)
    ))
  // One knob moved: the item still changes something.
  #expect(!BenchPreset(id: "x", name: "X", kvFormat: "bf16").isEqualToBaseline(plainSettings))
  #expect(
    !BenchPreset(id: "x", name: "X", loopAdapterEnabled: true, loopAdapter: t3Folder)
      .isEqualToBaseline(plainSettings))
  // The empty preset equals any baseline: it changes nothing.
  #expect(BenchPreset.defaultPreset.isEqualToBaseline(plainSettings))
}


@Test("reduced: knobs equal to the Baseline drop out of a variant")
func presetReducedAgainstBaseline() {
  let base = BenchModelSettings(
    kvFormat: "nvfp4", disableAne: false, loopAdapterEnabled: false, loopAdapter: nil)
  let v = BenchPreset(id: "v", name: "v", loopAdapterEnabled: true, kvFormat: "nvfp4")
  let r = v.reduced(against: base)
  #expect(r.kvFormat == nil)
  #expect(r.loopAdapterEnabled == true)
  #expect(r.summary.hasPrefix("loop on"))
}
