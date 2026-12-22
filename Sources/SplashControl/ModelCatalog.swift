import CoreServices
import Foundation
import os

/// The models this machine can serve, discovered from the filesystem rather
/// than hardcoded — the list goes stale the moment a third model exists, which
/// is exactly what happened when Prism ML Ternary-Bonsai-2 was installed.
///
/// `splash` itself offers no listing command: `splash --help` exposes only
/// `serve` plus the agent connectors, `install/models.py` has just
/// `prepare`/`verify`/`link`, and the official catalogue
/// (`incoai/splash-6aac69afeba907af0511ec14`) lists only the two `incoai`
/// packages — it would never surface an upstream model like Bonsai.
enum ModelCatalog {

  /// `splash serve` writes one selection symlink per model under
  /// `~/Library/Application Support/Splash/models/<owner>/<repo>[:VARIANT]`,
  /// which is the exact shape `--model` accepts. The dot-prefixed siblings
  /// (`.install.lock`, `.metadata`, `.resolved`) are bookkeeping, not models,
  /// as are the undotted `packs/` (a native conversion cache) and `dflash2/`
  /// (the draft vocabulary blob).
  /// Path casing matches `install/paths.py:DATA`; the volume is
  /// case-insensitive, so either spelling resolves.
  static var modelsRoot: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Splash", isDirectory: true)
      .appendingPathComponent("models", isDirectory: true)
  }

  /// A model the Hugging Face cache holds that Splash can serve but was never
  /// installed through `splash serve`: the plain `hub/<owner>/<repo>` layout
  /// MLX tools write, with `config.json` and its safetensors at the root.
  /// `--model` alone would re-download it from the Hub; `--model-dir` is what
  /// makes the server read these files.
  struct LocalModel {
    let id: String
    let directory: URL
  }

  /// Set from Settings → CLI env lines. A GUI app inherits launchd's, never
  /// the login shell's, so a `HF_HUB_CACHE` reaches `splash serve` through
  /// `SplashProcess` but not this process; without the mirror the pickers
  /// scan the default cache while the server serves from another volume
  /// (issue #84). Nil restores the inherited/default lookup below.
  nonisolated(unsafe) static var hubRootOverride: URL? {
    didSet {
      guard oldValue != hubRootOverride else { return }
      local.withLock { $0 = LocalCache(models: nil, at: .distantPast, scanning: false) }
    }
  }

  /// Where the Hugging Face cache lives, as `huggingface_hub` resolves it.
  static var hubRoot: URL {
    if let override = hubRootOverride { return override }
    if let cache = ProcessInfo.processInfo.environment["HF_HUB_CACHE"], !cache.isEmpty {
      return URL(fileURLWithPath: cache)
    }
    return FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".cache/huggingface/hub", isDirectory: true)
  }

  /// Models in `hubRoot` that the engine accepts. The scan runs off the main
  /// thread: one `model-check` subprocess per candidate is about a second for
  /// a full cache, and a menu that opens must not wait on it. Callers get the
  /// last scan, and a refresh starts when it is older than the ttl. AppDelegate
  /// warms it at launch, before any menu opens.
  static func localModels() -> [LocalModel] {
    let cached = local.withLock { $0 }
    if Date().timeIntervalSince(cached.at) >= ttl { refreshLocal() }
    return cached.models ?? []
  }

  /// Scans the cache once, if no scan is already running.
  static func refreshLocal() {
    if local.withLock({ $0.scanning }) { return }
    local.withLock { $0.scanning = true }
    Task.detached(priority: .utility) {
      let root = hubRoot
      let models = scanLocal()
      SplashLog.shared.log(
        "local_models_scanned path=\(root.path) servable=\(models.count)")
      local.withLock { $0 = LocalCache(models: models, at: Date(), scanning: false) }
      await MainActor.run {
        NotificationCenter.default.post(name: ModelCatalog.localModelsDidChange, object: nil)
      }
    }
  }

  /// The directory `--model-dir` takes for a listed model, nil for an
  /// installed one.
  static func localDirectory(for id: String) -> String? {
    localModels().first { $0.id == id }?.directory.path
  }

  /// Installed model IDs, sorted, from an in-memory cache invalidated by an
  /// FSEvents watch on `modelsRoot`.
  ///
  /// The cache replaces a directory scan on every menu open. The scan is only
  /// ~0.03 ms, but it runs on the main thread while an AppKit menu tracks, and
  /// every `stat` is a disk round trip that can queue behind Metal cache paging.
  /// Watching means the menu opens from memory and a newly installed model still
  /// appears with no refresh step and nothing to announce.
  ///
  /// A model appears here once its first `splash serve` has prepared it.
  /// `configured` is unioned in by callers so an ID that is set but not yet
  /// installed still renders instead of leaving a picker with no selection.
  static func installed() -> [String] {
    let hit = cache.withLock { $0 }
    if let ids = hit.ids, Date().timeIntervalSince(hit.at) < ttl { return ids }
    let ids = scan()
    cache.withLock { $0 = Cache(ids: ids, at: Date()) }
    return ids
  }

  /// Posted after the background Hub-cache scan finishes. Views that seeded
  /// their list before it ran adopt the models it found.
  static let localModelsDidChange = Notification.Name("ModelCatalog.localModelsDidChange")

  /// Every model a picker may offer: prepared models plus validated MLX
  /// folders in the Hub cache. One list, so the Live menu, the bench and the
  /// run plan cannot disagree about what is selectable.
  static func selectable() -> [String] {
    (installed() + localModels().map(\.id)).sorted()
  }

  /// Model ids ordered by the label a picker shows, never by raw id: sorting
  /// by id groups every `mlx-community/...` row before `ornith-ai/...` and
  /// hides the displayed order from the user.
  static func sortedByDisplayName(_ ids: [String]) -> [String] {
    ids.sorted {
      displayName(for: $0).localizedStandardCompare(displayName(for: $1))
        == .orderedAscending
    }
  }

  /// Options for a model picker: selectable models ordered by display name,
  /// with the configured id unioned in when it is not installed — a picker
  /// must never render empty (DESIGN.md § 2.11.4). `ids` is injectable so the
  /// union is testable without the Hub cache.
  static func menuOptions(selected: String, ids: [String] = selectable())
    -> [(label: String, value: String)]
  {
    var models = sortedByDisplayName(ids)
    if !models.contains(selected) { models.insert(selected, at: 0) }
    return models.map { (label: displayName(for: $0), value: $0) }
  }

  /// Backstop so a stale list is impossible even where the watch cannot run
  /// (no models directory yet, watch creation refused).
  nonisolated static let ttl: TimeInterval = 5

  private struct Cache {
    var ids: [String]?
    var at: Date
  }

  private struct LocalCache {
    var models: [LocalModel]?
    var at: Date
    var scanning: Bool
  }

  /// Async-safe: the FSEvents callback runs on its own queue, not the main one.
  private static let cache = OSAllocatedUnfairLock<Cache>(
    initialState: Cache(ids: nil, at: .distantPast))

  private static let local = OSAllocatedUnfairLock<LocalCache>(
    initialState: LocalCache(models: nil, at: .distantPast, scanning: false))

  /// A candidate's verdict, keyed by its config file: an architecture only
  /// changes when the config does, so a scan that runs every few seconds never
  /// re-runs the engine over the same 20 KB file.
  private static let verdicts = OSAllocatedUnfairLock<[String: Bool]>(initialState: [:])

  /// The live streams. Held for the process lifetime; a stream that nothing
  /// retains is stopped and released immediately.
  nonisolated(unsafe) private static var streams: [FSEventStreamRef] = []

  private static func scan() -> [String] {
    let fm = FileManager.default
    guard
      let owners = try? fm.contentsOfDirectory(
        at: modelsRoot, includingPropertiesForKeys: nil
      )
    else { return [] }
    var ids: [String] = []
    for owner in owners {
      guard owner.lastPathComponent.hasPrefix(".") == false,
        let models = try? fm.contentsOfDirectory(
          at: owner, includingPropertiesForKeys: nil)
      else { continue }
      for model in models where !model.lastPathComponent.hasPrefix(".") {
        // `packs/` and `dflash2/` are engine bookkeeping too, and both read as
        // an owner. A prepared model is the one marker the server writes:
        // `model.json`, which only a resolved target holds.
        guard fm.fileExists(atPath: model.appendingPathComponent("model.json").path)
        else { continue }
        ids.append("\(owner.lastPathComponent)/\(model.lastPathComponent)")
      }
    }
    return ids.sorted()
  }

  private static func scanLocal() -> [LocalModel] {
    let fm = FileManager.default
    let installed = installed()
    guard
      let owners = try? fm.contentsOfDirectory(at: hubRoot, includingPropertiesForKeys: nil)
    else { return [] }
    var found: [LocalModel] = []
    for owner in owners where !owner.lastPathComponent.hasPrefix(".") {
      guard let repos = try? fm.contentsOfDirectory(at: owner, includingPropertiesForKeys: nil)
      else { continue }
      for repo in repos where !repo.lastPathComponent.hasPrefix(".") {
        // `models--<owner>--<repo>` is the cache's own layout, which a Hub
        // install reaches through `--model`; the plain directories beside it
        // are what an MLX tool downloaded.
        if owner.lastPathComponent.hasPrefix("models--") { continue }
        let id = "\(owner.lastPathComponent)/\(repo.lastPathComponent)"
        guard !installed.contains(id), isModelDirectory(repo), isSupported(repo) else { continue }
        found.append(LocalModel(id: id, directory: repo))
      }
    }
    return found.sorted { $0.id < $1.id }
  }

  /// A model directory as Splash's own local preparation reads one: a
  /// `config.json` and a safetensors checkpoint at its root.
  private static func isModelDirectory(_ directory: URL) -> Bool {
    let fm = FileManager.default
    guard fm.fileExists(atPath: directory.appendingPathComponent("config.json").path),
      let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
    else { return false }
    return files.contains { $0.lastPathComponent.hasSuffix(".safetensors") }
  }

  /// The engine's own answer to "can this be served", cached per config file.
  private static func isSupported(_ directory: URL) -> Bool {
    let config = directory.appendingPathComponent("config.json")
    guard let attributes = try? FileManager.default.attributesOfItem(atPath: config.path),
      let mtime = attributes[.modificationDate] as? Date
    else { return false }
    let key = "\(config.path) \(mtime.timeIntervalSince1970)"
    if let known = verdicts.withLock({ $0[key] }) { return known }
    // No engine found: list the candidate rather than hiding it. `splash serve`
    // refuses an unsupported architecture itself, and the console shows why.
    guard let engine = engineBinary else { return true }
    let task = Process()
    task.executableURL = engine
    task.arguments = ["model-check", "mlx-affine", "none", config.path]
    let out = Pipe()
    task.standardOutput = out
    task.standardError = FileHandle.nullDevice
    do { try task.run() } catch { return true }
    task.waitUntilExit()
    // model-check prints {"family":"…"} when the architecture is one the
    // engine loads, and nothing on stdout when it refuses.
    let report = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    let ok = report.contains("\"family\"")
    verdicts.withLock { $0[key] = ok }
    return ok
  }

  /// The engine beside the Homebrew launcher (`install/paths.py:BINARY`). A
  /// source build has no such path, and there every candidate is listed: the
  /// server's own refusal is the check.
  private static let engineBinary: URL? = {
    for path in [
      "/opt/homebrew/opt/splash/libexec/engine/splash",
      "/usr/local/opt/splash/libexec/engine/splash",
    ]
    where FileManager.default.isExecutableFile(atPath: path) {
      return URL(fileURLWithPath: path)
    }
    return nil
  }()

  // MARK: - Filesystem watch

  /// Starts a recursive watch on `modelsRoot`. Idempotent: a second call while
  /// a stream is live does nothing.
  ///
  /// `FSEventStream`, not `DispatchSource.makeFileSystemObjectSource`: a
  /// dispatch source on a directory reports changes to its *immediate* entries
  /// only, and a model is installed as `<modelsRoot>/<owner>/<repo>` — two
  /// levels down — so a non-recursive watch would never fire.
  @discardableResult
  static func startWatching() -> Bool {
    let root = modelsRoot
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir),
      isDir.boolValue
    else {
      SplashLog.shared.log("model_watch_skipped reason=missing_dir path=\(root.path)")
      return false
    }
    guard streams.isEmpty else { return true }
    // One event kind is enough: the cache is refreshed as a whole, so there is
    // nothing to distinguish. No context pointer — the callback reaches the
    // cache statically, which is also why no retain cycle is possible here.
    let callback: FSEventStreamCallback = { _, _, _, _, _, _ in
      ModelCatalog.cache.withLock { $0.ids = nil }
    }
    guard
      let stream = FSEventStreamCreate(
        kCFAllocatorDefault,
        callback,
        nil,
        [root.path] as CFArray,
        FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
        // Coalesce the burst of writes a model install produces into one
        // rescan instead of one per file.
        0.5,
        FSEventStreamCreateFlags(
          kFSEventStreamCreateFlagUseCFTypes
            | kFSEventStreamCreateFlagFileEvents)
      )
    else {
      SplashLog.shared.log("model_watch_failed reason=create")
      return false
    }
    // A dispatch queue, not the main run loop: the callback only drops a
    // cached list, so it must never contend with menu tracking.
    FSEventStreamSetDispatchQueue(stream, DispatchQueue.global(qos: .utility))
    guard FSEventStreamStart(stream) else {
      SplashLog.shared.log("model_watch_failed reason=start")
      return false
    }
    streams.append(stream)
    SplashLog.shared.log("model_watch_started path=\(root.path) models=\(scan().count)")
    return true
  }

  /// Menu/Picker label for a model ID: drop the owner, drop a packaging
  /// suffix the two official releases and Prism's GGUF repo both carry, and
  /// surface a GGUF variant separately since it selects a different file.
  ///
  ///     mlx-community/Qwen3.8-27B-4bit           -> "Qwen 3.8 27B 4bit"
  ///     prism-ml/Ternary-Bonsai-2-27B-gguf:PQ2_0  -> "Ternary Bonsai 2 27B · PQ2_0"
  ///
  /// Deliberately derived, not a lookup table: a table is what silently
  /// titled an unrecognised model "Qwen 3.6 35B A3B".
  static func displayName(for id: String) -> String {
    var name = id.split(separator: "/").last.map(String.init) ?? id
    var variant: String?
    if let colon = name.firstIndex(of: ":") {
      variant = String(name[name.index(after: colon)...])
      name = String(name[..<colon])
    }
    for suffix in ["-gguf", "-mlx", "-Splash"] where name.hasSuffix(suffix) {
      name = String(name.dropLast(suffix.count))
      break
    }
    let label = name.replacingOccurrences(of: "-", with: " ")
    return variant.map { "\(label) · \($0)" } ?? label
  }
}
