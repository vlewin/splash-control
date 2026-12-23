import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

// The presets axis: the label wording a chip and a stamp carry, the loop
// variant read back from an adapter folder, and the per-model gating a
// point's preset resolves through.

private let base = BenchKnobs(SplashConfig())
@Test("resolvePreset: the Default preset changes nothing and skips nothing")
func resolveDefaultIsNoOp() {
  let r = BenchmarkEngine.resolvePreset(
    .defaultPreset, model: "llama", base: base,
    loopAdapterSupported: false, nvfp4Supported: false, q4KVSupported: false,
    aneSupported: false)
  #expect(r.knobs == base)
  #expect(r.skip == nil)
}


@Test("resolvePreset: kv applies, unset knobs keep the current value")
func resolveKnobsApply() {
  let preset = BenchPreset(id: "x", name: "X", kvFormat: "int8")
  let r = BenchmarkEngine.resolvePreset(
    preset, model: "llama", base: base,
    loopAdapterSupported: false, nvfp4Supported: false, q4KVSupported: false,
    aneSupported: false)
  #expect(r.skip == nil)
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
      base: base, loopAdapterSupported: false,
      nvfp4Supported: false, q4KVSupported: false, aneSupported: aneSupported)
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
    loop: Bool = true, nvfp4: Bool = true, q4: Bool = false
  ) -> (knobs: BenchKnobs, skip: String?) {
    BenchmarkEngine.resolvePreset(
      preset, model: model, base: base,
      loopAdapterSupported: loop, nvfp4Supported: nvfp4, q4KVSupported: q4,
      aneSupported: true)
  }
  // nvfp4 KV on a target that is not Qwen4-family, or a binary without it.
  let nvfp4 = BenchPreset(id: "x", name: "X", kvFormat: "nvfp4")
  #expect(resolve(nvfp4).skip != nil)
  #expect(resolve(nvfp4, model: "qwen4-x", nvfp4: false).skip != nil)
  #expect(resolve(nvfp4, model: "qwen4-x").skip == nil)
  // q4 KV on a target that is not Muse Glimmer, or a binary without it.
  let q4 = BenchPreset(id: "x", name: "X", kvFormat: "q4_gs32_zpf16")
  #expect(resolve(q4).skip != nil)
  #expect(resolve(q4, model: "muse-glimmer-x", q4: false).skip != nil)
  #expect(resolve(q4, model: "muse-glimmer-x", q4: true).skip == nil)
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
    loopAdapterSupported: true, nvfp4Supported: false, q4KVSupported: false,
    aneSupported: false)
  #expect(r.skip == nil)
  #expect(r.knobs.loopAdapterEnabled == true)
  #expect(r.knobs.loopAdapter == LaunchArguments.sanitizedLoopAdapter(dir.path))
}

// MARK: - Per-model knob gates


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
