import AppKit
import Combine
import Foundation
import Security
import SplashControlKit

extension SplashConfig {
  /// An OpenAI-compatible bearer token: `sk-` plus 32 base62 characters from
  /// the OS entropy pool (≈190 bits, far beyond what a local token needs), so
  /// two clicks never produce the same key.
  static func newAPIKey() -> String {
    let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
    var bytes = [UInt8](repeating: 0, count: 32)
    guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
      return "sk-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(32)
    }
    return "sk-" + String(bytes.map { alphabet[Int($0) % alphabet.count] })
  }
}

/// Maps the stored `theme` to an `NSAppearance.Name`; nil = follow macOS.
/// The capture-only `debug_theme_override` UserDefaults key (written by
/// tooling, never by the app) wins over the stored choice while it is set.
enum ThemeChoice {
  nonisolated static func appearanceName(config: String, override: String?) -> NSAppearance.Name? {
    switch override ?? config {
    case "light": return .aqua
    case "dark": return .darkAqua
    default: return nil
    }
  }
}

final class ConfigStore: ObservableObject {
  @Published var config: SplashConfig

  /// One-shot flag consumed by the config sink in AppDelegate: the next model
  /// change updates what the app believes is running without restarting the
  /// server, so a Model pick in Settings stays a pending change the restart bar
  /// applies. In-memory only — it is app state, never a saved setting.
  var deferRestart = false

  /// Switches the serving model and its source directory as one change. A
  /// model served from local files keeps its directory; an installed one must
  /// not keep the directory of the model it replaced, or the server reads
  /// those files under the new id.
  func setModel(_ id: String) {
    config.profilesByModel[config.model] = ModelProfile.capturing(config)
    config.model = id
    config.modelDir = ModelCatalog.localDirectory(for: id)
    let profile = config.profilesByModel[id] ?? ModelProfile()
    profile.apply(to: &config)
  }

  static let defaults = SplashConfig.defaults

  static let fileName = "splash-control-config.json"

  /// Pre-rename filename, kept only to migrate the file once.
  private static let legacyFileName = "monitor-config.json"

  static func configDir() -> URL {
    // "SplashControl" (not "Splash"): the splash runtime itself uses Application Support/Splash
    // for its model catalog/runtime files.
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("SplashControl", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  /// SPLASH_CONTROL_CONFIG redirects every read and write to that file
  /// (tests, capture tooling); unset keeps the normal Application Support
  /// path. `env` is a parameter so the resolution is assertable purely.
  static func configURL(env: [String: String] = ProcessInfo.processInfo.environment) -> URL {
    if let override = env["SPLASH_CONTROL_CONFIG"], !override.isEmpty {
      return URL(fileURLWithPath: override)
    }
    return configDir().appendingPathComponent(fileName)
  }

  /// Carry an existing `monitor-config.json` over to the new name, then drop the
  /// leftovers. A rename without this would silently revert every setting to
  /// `defaults` on next launch: the tolerant decoder treats a missing file as an
  /// empty one, and the first `save()` writes defaults over it.
  private static func migrateLegacyConfig() {
    let fm = FileManager.default
    let dir = configDir()
    let legacy = dir.appendingPathComponent(legacyFileName)
    guard fm.fileExists(atPath: legacy.path) else { return }
    let current = dir.appendingPathComponent(fileName)
    if !fm.fileExists(atPath: current.path) {
      try? fm.moveItem(at: legacy, to: current)
    }
    // Stale `.bak-*` siblings from earlier experiments: same settings, older.
    for name in [
      "\(legacyFileName).bak-before-bonsai-persist",
      "\(legacyFileName).bak-pre5g",
    ] {
      try? fm.removeItem(at: dir.appendingPathComponent(name))
    }
  }

  init() {
    Self.migrateLegacyConfig()
    let url = Self.configURL()
    var migrated = false
    if let data = try? Data(contentsOf: url),
      let decoded = try? JSONDecoder().decode(SplashConfig.self, from: data)
    {
      config = decoded
      // Migrate pre-default configs: "what you see in Settings is what runs".
      if config.maxMemory == nil {
        config.maxMemory = Self.defaults.maxMemory
        migrated = true
      }
      if config.maxContext == nil {
        config.maxContext = Self.defaults.maxContext
        migrated = true
      }
      if ![15, 30, 60].contains(config.windowMinutes) {
        config.windowMinutes = 60
        migrated = true
      }
      // A zoom outside the closed set (hand-edited file, a set that changed
      // between versions) snaps to the nearest legal step, so the menu's
      // checkmark always lands on a row that exists.
      if !SplashConfig.dashboardScaleValues.contains(config.dashboardScale) {
        config.dashboardScale = SplashConfig.dashboardScaleValues.min(
          by: { abs($0 - config.dashboardScale) < abs($1 - config.dashboardScale) })!
        migrated = true
      }
      // `--default-reasoning-effort` gained a dedicated control: lift it
      // out of the raw string so the menu shows the truth. Silent like
      // the migrations above; the value stays visible in Settings and
      // the launch preview.
      if config.reasoningEffort == nil {
        let (rest, effort) = SplashConfig.extractReasoningEffort(from: config.extraArgs)
        if let effort {
          config.reasoningEffort = effort
          config.extraArgs = rest
          migrated = true
        }
      }
      // The first loop-adapter release stored adapters in a flat map. Fold it
      // into the per-model profile so those installations keep their folders.
      if !config.loopAdaptersByModel.isEmpty {
        for (model, path) in config.loopAdaptersByModel {
          var profile = config.profilesByModel[model] ?? ModelProfile()
          profile.loopAdapter = path
          config.profilesByModel[model] = profile
        }
        config.loopAdaptersByModel = [:]
        migrated = true
      }
      if config.profilesByModel[config.model] == nil {
        config.profilesByModel[config.model] = ModelProfile.capturing(config)
        migrated = true
      }
    } else {
      config = Self.defaults
    }
    if migrated { save() }
  }

  func save() {
    var snapshot = config
    snapshot.profilesByModel[snapshot.model] = ModelProfile.capturing(snapshot)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let data = try? encoder.encode(snapshot) {
      try? data.write(to: Self.configURL(), options: .atomic)
    }
  }
}
