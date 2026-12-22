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

// The Adapter menu only offers folders that actually hold a PEFT adapter:
// direct subfolders of the root containing adapter_config.json.
@Test func adapterFoldersListsOnlyAdapterConfigFolders() throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent("lora-folders-\(UUID().uuidString)")
  try fm.createDirectory(at: root, withIntermediateDirectories: true)
  let withAdapter = root.appendingPathComponent("adapter-a")
  let withoutAdapter = root.appendingPathComponent("adapter-b")
  try fm.createDirectory(at: withAdapter, withIntermediateDirectories: true)
  try fm.createDirectory(at: withoutAdapter, withIntermediateDirectories: true)
  try Data("{}".utf8).write(to: withAdapter.appendingPathComponent("adapter_config.json"))
  // A plain file beside the folders is not a candidate.
  try Data("x".utf8).write(to: root.appendingPathComponent("plain-file"))
  defer { try? fm.removeItem(at: root) }
  #expect(LoRAAdapters.adapterFolders(in: root.path) == [withAdapter.path])
}

@Test func adapterFoldersMissingRootIsEmpty() {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("lora-folders-nope-\(UUID().uuidString)")
  #expect(LoRAAdapters.adapterFolders(in: root.path) == [])
}

// MARK: - Adapter menu options

/// Temp root holding one Qwen4-family adapter folder (`qwen4-pi`) plus its path.
private func qwen4AdapterRoot() throws -> (root: URL, adapter: String) {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("lora-menu-\(UUID().uuidString)")
  let adapter = root.appendingPathComponent("qwen4-pi")
  try FileManager.default.createDirectory(at: adapter, withIntermediateDirectories: true)
  try Data(#"{"base_model_name_or_path":"Qwen/Qwen4-35B-A3B"}"#.utf8)
    .write(to: adapter.appendingPathComponent("adapter_config.json"))
  return (root, adapter.path)
}

@Test func menuOptionsThreeStates() throws {
  let (root, adapter) = try qwen4AdapterRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let model = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"
  let choose = ("Choose folder…", LoRAAdapters.chooseSentinel)
  // None selected.
  let none = LoRAAdapters.menuOptions(
    stored: nil, modelId: model, markMissing: true, root: root.path)
  #expect(none.map(\.label) == ["None", "qwen4-pi", choose.0])
  #expect(none.map(\.value) == ["", adapter, choose.1])
  // Selected in the list: no duplicate.
  let inList = LoRAAdapters.menuOptions(
    stored: adapter, modelId: model, markMissing: true, root: root.path)
  #expect(inList.map(\.label) == ["None", "qwen4-pi", choose.0])
  #expect(inList.map(\.value) == ["", adapter, choose.1])
  // Selected not in the list: appended (never a blank menu), missing marked
  // only when the caller asks for it.
  let gone = root.path + "/gone-folder"
  let missing = LoRAAdapters.menuOptions(
    stored: gone, modelId: model, markMissing: true, root: root.path)
  #expect(missing.map(\.label) == ["None", "qwen4-pi", "gone-folder (missing)", choose.0])
  #expect(missing.map(\.value) == ["", adapter, gone, choose.1])
  let unmarked = LoRAAdapters.menuOptions(
    stored: gone, modelId: model, markMissing: false, root: root.path)
  #expect(unmarked.map(\.label) == ["None", "qwen4-pi", "gone-folder", choose.0])
}

// A stored folder in tilde form equal to an installed adapter is listed once,
// and its value stays the stored spelling so the selection still matches.
@Test func menuOptionsTildeStoredDeduplicates() throws {
  let home = FileManager.default.temporaryDirectory
    .appendingPathComponent("lora-menu-home-\(UUID().uuidString)")
  let root = home.appendingPathComponent("lora")
  let adapter = root.appendingPathComponent("qwen4-pi")
  try FileManager.default.createDirectory(at: adapter, withIntermediateDirectories: true)
  try Data(#"{"base_model_name_or_path":"Qwen/Qwen4-35B-A3B"}"#.utf8)
    .write(to: adapter.appendingPathComponent("adapter_config.json"))
  defer { try? FileManager.default.removeItem(at: home) }
  let tilde = "~/lora/qwen4-pi"
  let options = LoRAAdapters.menuOptions(
    stored: tilde, modelId: "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M", markMissing: true,
    root: root.path, home: home.path)
  #expect(options.map(\.label) == ["None", "qwen4-pi", "Choose folder…"])
  #expect(options.map(\.value) == ["", tilde, LoRAAdapters.chooseSentinel])
}
