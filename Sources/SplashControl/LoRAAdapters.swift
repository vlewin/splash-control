import Foundation

/// Static catalog of the published harness-hub PEFT LoRA adapters, keyed by
/// base-model family id. Ships in the app — no network calls; upkeep is
/// manual. GGUF-format LoRA repos are excluded: the server needs a PEFT
/// folder (adapter_config.json + adapter_model.safetensors).
enum LoRAAdapters {
  /// One published adapter: the harness label, the hub repo name (the
  /// `harness-hub/` org is added where it is needed), and the ~/lora
  /// subfolder its download command installs into.
  struct Entry: Equatable {
    let harness: String
    let repo: String
    let folder: String
  }

  /// The LoRA row's verdict on a saved adapter folder against the served
  /// model: no adapter, a quant variant of the adapter's base, a fine-tune
  /// of it, a different base, a folder that is gone, or not enough data.
  enum Status: Equatable {
    case none
    case matches(base: String)
    case fineTune(base: String)
    case mismatch(base: String)
    case missing
    case unknown
  }

  nonisolated static let catalog: [String: [Entry]] = [
    "Qwen4-35B-A3B": [
      Entry(harness: "pi", repo: "Qwen4-35B-A3B-pi-adapted", folder: "qwen4-pi"),
      Entry(
        harness: "pi · xhigh preview", repo: "Qwen4-35B-A3B-pi-adapted-xhigh-preview",
        folder: "qwen4-pi-xhigh"),
      Entry(
        harness: "opencode · xhigh preview",
        repo: "Qwen4-35B-A3B-opencode-adapted-xhigh-preview", folder: "qwen4-opencode"),
      Entry(
        harness: "hermes · xhigh preview",
        repo: "Qwen4-35B-A3B-hermes-adapted-xhigh-preview", folder: "qwen4-hermes"),
      Entry(
        harness: "codex · xhigh preview",
        repo: "Qwen4-35B-A3B-codex-adapted-xhigh-preview", folder: "qwen4-codex"),
      Entry(
        harness: "dsh · xhigh preview",
        repo: "Qwen4-35B-A3B-dsh-adapted-xhigh-preview", folder: "qwen4-dsh"),
      Entry(
        harness: "omp · xhigh preview",
        repo: "Qwen4-35B-A3B-omp-adapted-xhigh-preview", folder: "qwen4-omp"),
      Entry(
        harness: "fast-agent ptc", repo: "Qwen4-35B-A3B-fast-agent-ptc-adapted",
        folder: "qwen4-fast-agent-ptc"),
    ],
    "Qwen3.8-27B": [
      Entry(harness: "pi", repo: "Qwen3.8-27B-pi-adapted", folder: "qwen38-pi"),
      Entry(harness: "think-pi", repo: "Qwen3.8-27B-think-pi-adapted", folder: "qwen38-think-pi"),
      Entry(harness: "opencode", repo: "Qwen3.8-27B-opencode-adapted", folder: "qwen38-opencode"),
      Entry(harness: "hermes", repo: "Qwen3.8-27B-hermes-adapted", folder: "qwen38-hermes"),
      Entry(harness: "super-adapter", repo: "Qwen3.8-27B-super-adapter", folder: "qwen38-super"),
    ],
    "Inkling-2-Mini": [
      Entry(harness: "pi", repo: "Inkling-2-Mini-pi-adapted", folder: "inkling-pi"),
      Entry(
        harness: "pi preview", repo: "Inkling-2-Mini-pi-adapted-preview",
        folder: "inkling-pi-preview"),
      Entry(
        harness: "opencode", repo: "Inkling-2-Mini-opencode-adapted", folder: "inkling-opencode"),
      Entry(harness: "hermes", repo: "Inkling-2-Mini-hermes-adapted", folder: "inkling-hermes"),
      Entry(harness: "codex", repo: "Inkling-2-Mini-codex-adapted", folder: "inkling-codex"),
      Entry(harness: "dsh", repo: "Inkling-2-Mini-dsh-adapted", folder: "inkling-dsh"),
      Entry(harness: "omp", repo: "Inkling-2-Mini-omp-adapted", folder: "inkling-omp"),
    ],
  ]

  /// The terminal command that installs one catalog entry. The app never runs
  /// it — the user copies it; installs happen in their own terminal.
  nonisolated static func downloadCommand(_ e: Entry) -> String {
    "hf download harness-hub/\(e.repo) adapter_config.json adapter_model.safetensors --local-dir ~/lora/\(e.folder)"
  }

  /// The catalog family a served model id belongs to, by case-insensitive
  /// substring match ("unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M" →
  /// "Qwen4-35B-A3B"). nil for families without catalog entries —
  /// "Qwen3.8-Flash-Next" must not match "Qwen3.8-27B".
  nonisolated static func catalogFamily(forModel id: String) -> String? {
    let lowered = id.lowercased()
    // Sorted keys keep the answer deterministic if an id ever held two keys.
    return catalog.keys.sorted().first { lowered.contains($0.lowercased()) }
  }

  /// The adapter's `base_model_name_or_path` (tilde-expanded), or nil when
  /// the folder holds no readable config or the key is missing.
  nonisolated static func baseModel(ofAdapter dir: String) -> String? {
    let expanded = (dir as NSString).expandingTildeInPath
    let url = URL(fileURLWithPath: expanded).appendingPathComponent("adapter_config.json")
    guard let data = try? Data(contentsOf: url),
      let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      let base = json["base_model_name_or_path"] as? String
    else { return nil }
    return (base as NSString).expandingTildeInPath
  }

  /// True when the folder holds both files splash's `--lora` needs.
  nonisolated static func isInstalled(_ dir: String) -> Bool {
    let expanded = (dir as NSString).expandingTildeInPath
    let fm = FileManager.default
    return ["adapter_config.json", "adapter_model.safetensors"].allSatisfy {
      fm.fileExists(atPath: (expanded as NSString).appendingPathComponent($0))
    }
  }

  /// The LoRA row's verdict for a saved adapter folder against the served
  /// model. Family comes from the same substring heuristic the model list
  /// uses; the engine's start-up shape check stays the backstop.
  nonisolated static func status(adapterDir: String?, modelId: String) -> Status {
    let raw = (adapterDir ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !raw.isEmpty else { return .none }
    let expanded = (raw as NSString).expandingTildeInPath
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDirectory),
      isDirectory.boolValue
    else { return .missing }
    guard let base = baseModel(ofAdapter: expanded) else { return .unknown }
    guard let baseFamily = catalogFamily(forModel: base),
      let modelFamily = catalogFamily(forModel: modelId)
    else { return .unknown }
    guard baseFamily == modelFamily else { return .mismatch(base: base) }
    // Same family: a quant variant of the base (the model's repo name starts
    // with it, "Qwen4-35B-A3B-GGUF") applies as-is; anything else is a
    // fine-tune of it and only warns (mockup states 1–2).
    let modelRepo = repoName(ofModelId: modelId).lowercased()
    let baseRepo = repoName(ofModelId: base).lowercased()
    return modelRepo.hasPrefix(baseRepo) ? .matches(base: base) : .fineTune(base: base)
  }

  /// True when the saved adapter folder differs from the one the running
  /// server was started with — the caption must say a restart applies the
  /// change (mockup state 6). `known` false (no command line yet) answers
  /// false: never claim a restart from an empty argv. nil/blank means "none";
  /// paths are tilde-expanded and standardized so "~/lora/x" equals
  /// its expanded home path.
  nonisolated static func restartNeeded(saved: String?, running: String?, known: Bool) -> Bool {
    guard known else { return false }
    return normalizedAdapterPath(saved) != normalizedAdapterPath(running)
  }

  /// nil/blank normalizes to nil ("none"); otherwise tilde-expanded and
  /// standardized (standardizingPath leaves unreadable paths as they are).
  private nonisolated static func normalizedAdapterPath(_ raw: String?) -> String? {
    let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let expanded = (trimmed as NSString).expandingTildeInPath
    return (expanded as NSString).standardizingPath
  }

  /// Folders directly under `root` that hold an adapter_config.json, sorted.
  nonisolated static func adapterFolders(in root: String = "~/lora") -> [String] {
    let expanded = (root as NSString).expandingTildeInPath
    let fm = FileManager.default
    var isDirectory: ObjCBool = false
    guard fm.fileExists(atPath: expanded, isDirectory: &isDirectory), isDirectory.boolValue
    else { return [] }
    let names = (try? fm.contentsOfDirectory(atPath: expanded)) ?? []
    return
      names
      .filter { name in
        var dir: ObjCBool = false
        let path = (expanded as NSString).appendingPathComponent(name)
        return fm.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
          && fm.fileExists(
            atPath: (path as NSString).appendingPathComponent("adapter_config.json"))
      }
      .sorted()
      .map { (expanded as NSString).appendingPathComponent($0) }
  }

  /// Adapter folders under `root` whose base belongs to the served model's
  /// family; every folder while the model's own family is unknown.
  nonisolated static func localAdapters(forModel id: String, root: String = "~/lora") -> [String] {
    let folders = adapterFolders(in: root)
    guard let family = catalogFamily(forModel: id) else { return folders }
    return folders.filter { folder in
      guard let base = baseModel(ofAdapter: folder) else { return false }
      return catalogFamily(forModel: base) == family
    }
  }

  /// The repo portion of a model id: last path component, quant tag dropped
  /// ("unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M" → "Qwen4-35B-A3B-GGUF").
  private nonisolated static func repoName(ofModelId id: String) -> String {
    let repo = (id as NSString).lastPathComponent
    guard let colon = repo.firstIndex(of: ":") else { return repo }
    return String(repo[..<colon])
  }
}
