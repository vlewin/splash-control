import Foundation
import Testing

@testable import SplashControl

// The presets axis: the label wording a chip and a stamp carry, the loop
// variant read back from an adapter folder, and the per-model gating a
// point's preset resolves through.

private let base = BenchKnobs(SplashConfig())

// MARK: - Labels

@Test("summary: the knobs in the spec's wording, nothing when none are set")
func summaryDerives() {
  #expect(BenchPreset.defaultPreset.summary == "")
  let full = BenchPreset(
    id: "x", name: "Fast", loopAdapterEnabled: false, lanes: 2, kvFormat: "int8")
  #expect(full.summary == "loop off · 2 lanes · kv int8")
  // A nil knob sets nothing and reads as nothing.
  let sparse = BenchPreset(id: "y", name: "Y", lanes: 4)
  #expect(sparse.summary == "4 lanes")
  // The ANE knob reads "ane on" / "ane off".
  #expect(BenchPreset(id: "z", name: "Z", aneEnabled: false).summary == "ane off")
  #expect(BenchPreset(id: "z", name: "Z", aneEnabled: true).summary == "ane on")
  #expect(
    BenchPreset(
      id: "w", name: "W", loopAdapterEnabled: true, lanes: 2, kvFormat: "int8",
      aneEnabled: false).summary == "loop on · 2 lanes · kv int8 · ane off")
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

@Test("resolvePreset: the Default preset changes nothing and skips nothing")
func resolveDefaultIsNoOp() {
  let r = BenchmarkEngine.resolvePreset(
    .defaultPreset, model: "llama", base: base,
    loopAdapterSupported: false, lanesSupported: false, nvfp4Supported: false,
    aneSupported: false)
  #expect(r.knobs == base)
  #expect(r.skip == nil)
}

@Test("resolvePreset: lanes and kv apply when the binary carries them")
func resolveKnobsApply() {
  let preset = BenchPreset(id: "x", name: "X", lanes: 2, kvFormat: "int8")
  let r = BenchmarkEngine.resolvePreset(
    preset, model: "llama", base: base,
    loopAdapterSupported: false, lanesSupported: true, nvfp4Supported: false,
    aneSupported: false)
  #expect(r.skip == nil)
  #expect(r.knobs.lanes == 2)
  #expect(r.knobs.kvFormat == "int8")
  // A knob the preset leaves unset keeps the current value.
  #expect(r.knobs.loopAdapterEnabled == base.loopAdapterEnabled)
  #expect(r.knobs.disableAne == base.disableAne)
}

@Test("resolvePreset: the ANE knob inverts into --disable-ane, and needs the flag")
func resolveAneApplies() {
  func resolve(_ ane: Bool?, aneSupported: Bool = true) -> (knobs: BenchKnobs, skip: String?) {
    BenchmarkEngine.resolvePreset(
      BenchPreset(id: "x", name: "X", aneEnabled: ane), model: "mlx-community/Qwen3.8-27B-4bit",
      base: base, loopAdapterSupported: false, lanesSupported: false,
      nvfp4Supported: false, aneSupported: aneSupported)
  }
  // "ane on" = the engine decides: no flag; "ane off" = `--disable-ane`.
  #expect(resolve(true).knobs.disableAne == false)
  #expect(resolve(false).knobs.disableAne == true)
  // A binary predating 1.3.0 has no flag to move: the point skips, base kept.
  let skipped = resolve(false, aneSupported: false)
  #expect(skipped.skip != nil)
  #expect(skipped.knobs == base)
}

@Test("resolvePreset: a point that cannot honour its preset is skipped, not measured wrong")
func resolveSkips() {
  func resolve(
    _ preset: BenchPreset, model: String = "llama",
    loop: Bool = true, lanes: Bool = true, nvfp4: Bool = true
  ) -> (knobs: BenchKnobs, skip: String?) {
    BenchmarkEngine.resolvePreset(
      preset, model: model, base: base,
      loopAdapterSupported: loop, lanesSupported: lanes, nvfp4Supported: nvfp4,
      aneSupported: true)
  }
  // Lanes the binary cannot take.
  let lanesPreset = BenchPreset(id: "x", name: "X", lanes: 2)
  #expect(resolve(lanesPreset, lanes: false).skip != nil)
  // Lanes outside the server's 1...8 range.
  #expect(resolve(BenchPreset(id: "x", name: "X", lanes: 9)).skip != nil)
  // nvfp4 KV on a target that is not Qwen4-family, or a binary without it.
  let nvfp4 = BenchPreset(id: "x", name: "X", kvFormat: "nvfp4")
  #expect(resolve(nvfp4).skip != nil)
  #expect(resolve(nvfp4, model: "qwen4-x", nvfp4: false).skip != nil)
  #expect(resolve(nvfp4, model: "qwen4-x").skip == nil)
  // Loop on a target outside the family.
  let loopOn = BenchPreset(id: "x", name: "X", loopAdapterEnabled: true)
  #expect(resolve(loopOn).skip != nil)
  // Loop on the family but with no usable adapter folder.
  #expect(resolve(loopOn, model: "qwen4-x").skip != nil)
  // Loop on a binary without the flag.
  #expect(resolve(loopOn, model: "qwen4-x", loop: false).skip != nil)
  // The skip leaves the base knobs untouched — nothing is half-applied.
  #expect(resolve(loopOn).knobs == base)
}

@Test("resolvePreset: loop on a Qwen4 target with a real adapter folder applies")
func resolveLoopHappyPath() throws {
  let dir = FileManager.default.temporaryDirectory
    .appendingPathComponent("bench-preset-test-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  try Data("{}".utf8).write(to: dir.appendingPathComponent("loop_adapter_mlx.json"))
  defer { try? FileManager.default.removeItem(at: dir) }

  let preset = BenchPreset(
    id: "x", name: "X", loopAdapterEnabled: true, loopAdapter: dir.path)
  let r = BenchmarkEngine.resolvePreset(
    preset, model: "looped-qwen4-35b-a3b", base: base,
    loopAdapterSupported: true, lanesSupported: true, nvfp4Supported: false,
    aneSupported: false)
  #expect(r.skip == nil)
  #expect(r.knobs.loopAdapterEnabled == true)
  #expect(r.knobs.loopAdapter == SplashProcess.sanitizedLoopAdapter(dir.path))
}

// MARK: - Per-model knob gates

@Test("supportedKnobs: Qwen4 carries loop and nvfp4, every model lanes and kv")
func supportedKnobsQwen4() {
  let knobs = BenchKnob.supportedKnobs(for: "mlx-community/Looped-Qwen4-35B-A3B-4bit")
  #expect(knobs == [.loop, .kvNvfp4, .kvFormat, .lanes])
}

@Test("supportedKnobs: Qwen3.8-27B is the only ANE target")
func supportedKnobsAne() {
  let hyphen = BenchKnob.supportedKnobs(for: "mlx-community/Qwen3.8-27B-4bit")
  #expect(hyphen == [.kvFormat, .lanes, .ane])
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
  #expect(BenchKnob.supportedKnobs(for: "Inkling-small") == [.kvFormat, .lanes])
  #expect(BenchKnob.supportedKnobs(for: "mlx-community/Llama-3.3-70B") == [.kvFormat, .lanes])
}

@Test("usedKnobs: the preset's set knobs read as gate cases")
func usedKnobsMap() {
  #expect(BenchPreset.defaultPreset.usedKnobs.isEmpty)
  #expect(
    BenchPreset(id: "x", name: "X", kvFormat: "nvfp4").usedKnobs == [.kvFormat, .kvNvfp4])
  #expect(BenchPreset(id: "x", name: "X", lanes: 2).usedKnobs == [.lanes])
  #expect(
    BenchPreset(
      id: "x", name: "X", loopAdapterEnabled: true, aneEnabled: false
    ).usedKnobs == [.loop, .ane])
}

// MARK: - Adapter folder scan

@Test("loopAdaptersIn: the manifest-holding folder is offered, a folder without it is not")
func loopAdaptersScan() throws {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("bench-adapters-test-\(UUID().uuidString)")
  // The shape Settings' download command lands: three levels, manifest at the bottom.
  let variant = root.appendingPathComponent("qwen4-t3/mlx/default_t3")
  try FileManager.default.createDirectory(at: variant, withIntermediateDirectories: true)
  try Data("{}".utf8).write(to: variant.appendingPathComponent("loop_adapter_mlx.json"))
  // A folder without the manifest is not an adapter, however many weights it holds.
  let junk = root.appendingPathComponent("junk")
  try FileManager.default.createDirectory(at: junk, withIntermediateDirectories: true)
  try Data().write(to: junk.appendingPathComponent("model.safetensors"))
  defer { try? FileManager.default.removeItem(at: root) }
  // The scan's paths are the filesystem's own (contentsOfDirectory returns
  // realpath'd entries), so the assertion pins the count and the folder's
  // tail, not the temp dir's /var-vs-/private/var prefix.
  let found = BenchmarkEngine.loopAdaptersIn(root)
  #expect(found.count == 1)
  #expect(found.first?.hasSuffix("qwen4-t3/mlx/default_t3") == true)
}

// MARK: - Per-model effective settings

private let qwen4Model = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"
private let qwen36Model = "mlx-community/Qwen3.6-35B-A3B-4bit"
private let qwen3827Model = "mlx-community/Qwen3.8-27B-4bit"

private let plainSettings = BenchModelSettings(
  kvFormat: "int8", lanes: 4, disableAne: false, loopAdapterEnabled: false, loopAdapter: nil)

private let t3Folder = "/adapters/qwen4-t3/mlx/default_t3"

@Test("BenchModelSettings: the profile wins over the global setting")
func settingsProfileWins() {
  var config = SplashConfig()
  config.kvFormat = "bf16"
  config.maxConcurrentRequests = 2
  var profile = ModelProfile()
  profile.kvFormat = "nvfp4"
  profile.loopAdapterEnabled = true
  profile.loopAdapter = t3Folder
  config.profilesByModel[qwen4Model] = profile
  let s = BenchModelSettings.resolve(model: qwen4Model, config: config)
  #expect(s.kvFormat == "nvfp4")
  #expect(s.lanes == 2)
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

@Test("BenchModelSettings: unset knobs read the server defaults")
func settingsServerDefaults() {
  let s = BenchModelSettings.resolve(model: qwen3827Model, config: SplashConfig())
  #expect(s.kvFormat == "int8")
  #expect(s.lanes == 4)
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
  #expect(BenchPreset(id: "x", name: "X", lanes: 4).isEqualToBaseline(plainSettings))
  #expect(
    BenchPreset(id: "x", name: "X", aneEnabled: false).isEqualToBaseline(
      BenchModelSettings(
        kvFormat: "int8", lanes: 4, disableAne: true, loopAdapterEnabled: false, loopAdapter: nil)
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
    kvFormat: "nvfp4", lanes: 4, disableAne: false, loopAdapterEnabled: false, loopAdapter: nil)
  let v = BenchPreset(id: "v", name: "v", loopAdapterEnabled: true, lanes: 4, kvFormat: "nvfp4")
  let r = v.reduced(against: base)
  #expect(r.kvFormat == nil)
  #expect(r.lanes == nil)
  #expect(r.loopAdapterEnabled == true)
  #expect(r.summary.hasPrefix("loop on"))
}
