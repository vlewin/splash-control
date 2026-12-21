import Foundation
import Testing

@testable import SplashControl

// LoRAAdapters contract: the static harness catalog, family mapping from
// served ids, adapter folder inspection, and the status decision behind the
// LoRA row (mockup states 1–5). Filesystem checks use throwaway temp dirs;
// nothing touches the real ~/lora.

/// A throwaway adapter folder. `config` nil writes no adapter_config.json;
/// otherwise it is the JSON body. `safetensors` controls whether
/// adapter_model.safetensors is present.
private func adapterFolder(config: [String: Any]?, safetensors: Bool = true) throws -> String {
  let dir = FileManager.default.temporaryDirectory
    .appendingPathComponent("lora-adapters-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  if let config {
    let data = try JSONSerialization.data(withJSONObject: config)
    try data.write(to: dir.appendingPathComponent("adapter_config.json"))
  }
  if safetensors {
    try Data("{}".utf8).write(to: dir.appendingPathComponent("adapter_model.safetensors"))
  }
  return dir.path
}

/// The common case: a folder whose config names `base`.
private func adapterFolder(base: String) throws -> String {
  try adapterFolder(config: ["base_model_name_or_path": base])
}

@Test func catalogCountsPerFamily() {
  #expect(LoRAAdapters.catalog.count == 3)
  #expect(LoRAAdapters.catalog["Qwen4-35B-A3B"]?.count == 8)
  #expect(LoRAAdapters.catalog["Qwen3.8-27B"]?.count == 5)
  #expect(LoRAAdapters.catalog["Inkling-2-Mini"]?.count == 7)
}

@Test func downloadCommandUsesHarnessOrgAndLoraFolder() {
  let entry = LoRAAdapters.Entry(
    harness: "pi", repo: "Qwen4-35B-A3B-pi-adapted", folder: "qwen4-pi")
  #expect(
    LoRAAdapters.downloadCommand(entry)
      == "hf download harness-hub/Qwen4-35B-A3B-pi-adapted adapter_config.json adapter_model.safetensors --local-dir ~/lora/qwen4-pi"
  )
}

@Test func catalogFamilyMapsServedIds() {
  #expect(
    LoRAAdapters.catalogFamily(forModel: "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M") == "Qwen4-35B-A3B")
  #expect(LoRAAdapters.catalogFamily(forModel: "mlx-community/Qwen3.8-27B-4bit") == "Qwen3.8-27B")
  #expect(
    LoRAAdapters.catalogFamily(forModel: "acme/Inkling-2-Mini-GGUF:Q4_K_M") == "Inkling-2-Mini")
}

// "Qwen3.8-Flash-Next" shares the "Qwen3.8-" prefix but not the family key;
// it must not be pulled into the Qwen3.8-27B catalog.
@Test func catalogFamilySkipsUncataloguedFamilies() {
  #expect(
    LoRAAdapters.catalogFamily(
      forModel: "ISTA-DASLab/Qwen3.8-Flash-Next-GSQ-RCO-GGUF:Q2_0") == nil)
  #expect(LoRAAdapters.catalogFamily(forModel: "acme/Muse-Glimmer-7B") == nil)
}

@Test func baseModelReadsAndExpandsConfig() throws {
  let plain = try adapterFolder(base: "Qwen/Qwen4-35B-A3B")
  let tilde = try adapterFolder(base: "~/models/Qwen4-35B-A3B")
  defer {
    try? FileManager.default.removeItem(atPath: plain)
    try? FileManager.default.removeItem(atPath: tilde)
  }
  #expect(LoRAAdapters.baseModel(ofAdapter: plain) == "Qwen/Qwen4-35B-A3B")
  #expect(
    LoRAAdapters.baseModel(ofAdapter: tilde) == NSHomeDirectory() + "/models/Qwen4-35B-A3B")
}

@Test func baseModelNilWithoutConfigOrKey() throws {
  let noConfig = try adapterFolder(config: nil)
  let noKey = try adapterFolder(config: [:])
  defer {
    try? FileManager.default.removeItem(atPath: noConfig)
    try? FileManager.default.removeItem(atPath: noKey)
  }
  #expect(LoRAAdapters.baseModel(ofAdapter: noConfig) == nil)
  #expect(LoRAAdapters.baseModel(ofAdapter: noKey) == nil)
}

@Test func isInstalledNeedsBothFiles() throws {
  let both = try adapterFolder(base: "Qwen/Qwen4-35B-A3B")
  let configOnly = try adapterFolder(config: ["base_model_name_or_path": "Qwen/Qwen4-35B-A3B"], safetensors: false)
  let gone = FileManager.default.temporaryDirectory.path + "/lora-gone-\(UUID().uuidString)"
  defer {
    try? FileManager.default.removeItem(atPath: both)
    try? FileManager.default.removeItem(atPath: configOnly)
  }
  #expect(LoRAAdapters.isInstalled(both))
  #expect(!LoRAAdapters.isInstalled(configOnly))
  #expect(!LoRAAdapters.isInstalled(gone))
}

@Test func statusNoneForEmptyAdapter() {
  let model = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"
  #expect(LoRAAdapters.status(adapterDir: nil, modelId: model) == .none)
  #expect(LoRAAdapters.status(adapterDir: "", modelId: model) == .none)
  #expect(LoRAAdapters.status(adapterDir: "   ", modelId: model) == .none)
}

@Test func statusMissingWhenFolderGone() {
  let gone = FileManager.default.temporaryDirectory.path + "/lora-gone-\(UUID().uuidString)"
  #expect(
    LoRAAdapters.status(adapterDir: gone, modelId: "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M")
      == .missing)
}

@Test func statusUnknownWithoutReadableBaseOrFamily() throws {
  let noConfig = try adapterFolder(config: nil)
  let noKey = try adapterFolder(config: [:])
  let mystery = try adapterFolder(base: "acme/Mystery-7B")
  let qwen = try adapterFolder(base: "Qwen/Qwen4-35B-A3B")
  defer {
    for dir in [noConfig, noKey, mystery, qwen] { try? FileManager.default.removeItem(atPath: dir) }
  }
  // No readable base: unknown, whatever the model.
  #expect(
    LoRAAdapters.status(adapterDir: noConfig, modelId: "unsloth/Qwen4-35B-A3B-GGUF") == .unknown)
  #expect(
    LoRAAdapters.status(adapterDir: noKey, modelId: "unsloth/Qwen4-35B-A3B-GGUF") == .unknown)
  // Neither side's family is known: unknown, not mismatch.
  #expect(LoRAAdapters.status(adapterDir: mystery, modelId: "acme/Mystery-7B") == .unknown)
  // Known base family, unknown model family: still unknown, not mismatch.
  #expect(LoRAAdapters.status(adapterDir: qwen, modelId: "acme/Mystery-7B") == .unknown)
}

// Mockup state 1: the served id is a quant variant of the adapter's base.
@Test func statusMatchesQuantVariantOfBase() throws {
  let dir = try adapterFolder(base: "Qwen/Qwen4-35B-A3B")
  defer { try? FileManager.default.removeItem(atPath: dir) }
  #expect(
    LoRAAdapters.status(adapterDir: dir, modelId: "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M")
      == .matches(base: "Qwen/Qwen4-35B-A3B"))
}

// Mockup state 2: the served model is a fine-tune of the adapter's base —
// its repo name carries the base name but does not start with it.
@Test func statusFineTuneForDerivedModel() throws {
  let dir = try adapterFolder(base: "Qwen/Qwen4-35B-A3B")
  defer { try? FileManager.default.removeItem(atPath: dir) }
  #expect(
    LoRAAdapters.status(
      adapterDir: dir, modelId: "example/Swift-Qwen4-35B-A3B-GGUF:Q4_K_XL")
      == .fineTune(base: "Qwen/Qwen4-35B-A3B"))
}

// Mockup state 4: a hand-picked folder whose base is another family.
@Test func statusMismatchAcrossFamilies() throws {
  let dir = try adapterFolder(base: "Qwen/Qwen3.8-27B")
  defer { try? FileManager.default.removeItem(atPath: dir) }
  #expect(
    LoRAAdapters.status(adapterDir: dir, modelId: "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M")
      == .mismatch(base: "Qwen/Qwen3.8-27B"))
}

@Test func localAdaptersFiltersByBaseFamily() throws {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("lora-root-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  let qwen4 = root.appendingPathComponent("qwen4-pi")
  let qwen38 = root.appendingPathComponent("qwen38-pi")
  let inkling = root.appendingPathComponent("inkling-pi")
  let mystery = root.appendingPathComponent("mystery")
  let bases = [qwen4: "Qwen/Qwen4-35B-A3B", qwen38: "Qwen/Qwen3.8-27B", inkling: "Inkling-2-Mini", mystery: "acme/Mystery-7B"]
  for (dir, base) in bases {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try Data(#"{"base_model_name_or_path":"\#(base)"}"#.utf8)
      .write(to: dir.appendingPathComponent("adapter_config.json"))
  }
  defer { try? FileManager.default.removeItem(at: root) }
  // Only the Qwen4 folder survives for a Qwen4 model; the uncatalogued one
  // never does.
  #expect(
    LoRAAdapters.localAdapters(
      forModel: "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M", root: root.path) == [qwen4.path])
  // Unknown model family → every folder, sorted by name.
  #expect(
    LoRAAdapters.localAdapters(forModel: "acme/Mystery-7B", root: root.path)
      == [inkling.path, mystery.path, qwen38.path, qwen4.path])
}

// Mockup state 6: saved vs running adapter diverge while the server runs.
// Pure path comparison — folders never need to exist.
@Test func restartNeededNoneForNoAdapterEitherSide() {
  #expect(!LoRAAdapters.restartNeeded(saved: nil, running: nil, known: true))
  #expect(!LoRAAdapters.restartNeeded(saved: "", running: "  ", known: true))
}

@Test func restartNeededWhenOnlyOneSideHasAdapter() {
  let saved = "~/lora/qwen4-pi"
  #expect(LoRAAdapters.restartNeeded(saved: saved, running: nil, known: true))
  #expect(LoRAAdapters.restartNeeded(saved: nil, running: saved, known: true))
}

@Test func restartNeededEqualPathsDifferentSpellings() {
  let saved = "~/lora/qwen4-pi"
  let expanded = NSHomeDirectory() + "/lora/qwen4-pi"
  #expect(!LoRAAdapters.restartNeeded(saved: saved, running: expanded, known: true))
  #expect(!LoRAAdapters.restartNeeded(saved: expanded, running: saved, known: true))
}

@Test func restartNeededUnknownArgsNeverClaimsRestart() {
  #expect(!LoRAAdapters.restartNeeded(saved: "~/lora/qwen4-pi", running: nil, known: false))
  #expect(!LoRAAdapters.restartNeeded(saved: nil, running: "~/lora/qwen4-pi", known: false))
}
