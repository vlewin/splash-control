import SplashControlKit

enum PendingRestart {
  struct Change: Equatable {
    let flag: String
    let label: String
    let running: String?
    let saved: String?
  }

  /// Flags the bar never reports. `--port` is the app's own polling target: a
  /// port edit moves every poll to the new port on the next tick, the running
  /// server stops answering, and the bar — which compares only while `.running`
  /// — could never render the change; the Port row's own validation covers
  /// collisions. `--model-dir` is restored by Discard together with the model.
  private static let ignoredFlags: Set<String> = [
    "--model-dir", "--port", "--binary", "--serve-record",
  ]

  private static let labels: [String: String] = [
    "--model": "Model",
    "--max-memory": "Max Memory",
    "--max-context": "Context Window",
    "--kv-format": "KV Cache Precision",
    "--state-format": "Recurrent State Format",
    "--cached-states": "Cached States",
    "--weights": "Weights Format",
    "--loop-adapter": "Loop Adapter",
    "--lora": "LoRA Adapter",
    "--max-concurrent-requests": "Concurrent Requests",
    "--max-cache-disk": "Disk Cache Tier",
    "--allowed-host": "Allowed Hosts",
    "--max-request-size": "Max Request Size",
    "--max-image-pixels": "Max Image Pixels",
    "--no-webui": "Disable Web UI",
    "--language-only": "Language Only",
    "--persistent-cache": "Persist Cache Across Restarts",
    "--cache-dir": "Cache Folder",
    "--idle-release": "Idle Release",
    "--disable-ane": "Disable Neural Engine",
    "--allow-idle-sleep": "Allow Idle Sleep",
    "--served-model-name": "Model Alias",
    "--announce-served-name": "Announce Alias",
    "--default-reasoning-effort": "Reasoning Effort",
    "--strict-thinking": "Strict Thinking",
    "--expert-memory": "Expert RAM",
    "--ple-memory": "PLE RAM",
    "--sparse-kv-memory": "Sparse KV RAM",
    "--verify-rows": "Draft Verification",
    "--activations": "Activations",
    "--ple-file-cache": "PLE File Cache",
    "--gpu-share": "GPU Share",
    "--host": "Listen on",
    "--api-key": "API Key",
  ]

  /// One flag's value in the form Settings shows, so `262144` and `256K`
  /// (or `48G` and `48GB`) compare equal; repeated flags (`--allowed-host`)
  /// keep every value, sorted, instead of only the last.
  static func merged(_ existing: String?, _ pair: (name: String, value: String?)) -> String {
    var value = pair.value ?? "on"
    switch pair.name {
    case "--max-context": value = SplashProcess.normalizedMaxContext(value)
    case "--max-memory": value = SplashConfig.normalizedMaxMemory(value)
    case "--idle-release": value = SplashProcess.normalizedIdleRelease(value)
    default: break
    }
    guard let existing else { return value }
    return (existing.components(separatedBy: ", ") + [value]).sorted().joined(separator: ", ")
  }

  static func changes(saved: [String], running: [String]) -> [Change] {
    let savedPairs = SplashProcess.flagPairs(saved)
    let runningPairs = SplashProcess.flagPairs(running)
    var savedValues: [String: String] = [:]
    var savedNames: [String] = []
    for pair in savedPairs where !ignoredFlags.contains(pair.name) {
      if !savedNames.contains(pair.name) { savedNames.append(pair.name) }
      savedValues[pair.name] = merged(savedValues[pair.name], pair)
    }
    var runningValues: [String: String] = [:]
    var runningNames: [String] = []
    for pair in runningPairs where !ignoredFlags.contains(pair.name) {
      if !runningNames.contains(pair.name) { runningNames.append(pair.name) }
      runningValues[pair.name] = merged(runningValues[pair.name], pair)
    }
    // A running argv that names no model (a `--model-dir`-only serve) has no id
    // to compare against or restore: Discard keeps the saved one, so a Model
    // entry here would be a change the bar could never clear.
    let comparesModel = runningModel(running) != nil

    // Saved argv order first (changed and removed flags), then running-only flags.
    var result: [Change] = []
    for flag in savedNames {
      if flag == "--model" && !comparesModel { continue }
      let saved = savedValues[flag]
      if let running = runningValues[flag] {
        if saved != running {
          result.append(
            Change(flag: flag, label: labels[flag] ?? flag, running: running, saved: saved))
        }
      } else {
        result.append(Change(flag: flag, label: labels[flag] ?? flag, running: nil, saved: saved))
      }
    }
    for flag in runningNames where savedValues[flag] == nil {
      result.append(
        Change(
          flag: flag, label: labels[flag] ?? flag, running: runningValues[flag], saved: nil))
    }
    return result
  }

  /// The model the running server serves, or nil when its command line names
  /// none (a model served from `--model-dir` only). Later duplicates win, like
  /// `flagValue` (argparse takes the last). Pure so the discard path is
  /// assertable without a live process.
  static func runningModel(_ running: [String]) -> String? {
    SplashProcess.flagValue("--model", in: running)
  }

  /// The config that describes the running server, for Discard. The model
  /// identity is kept: a running argv that names no model has no id to restore,
  /// and `changes` reports no Model change for it.
  static func discarded(config: SplashConfig, running: [String]) -> SplashConfig {
    var restored = SplashProcess.configDescribingServer(running, base: config)
    restored.model = config.model
    restored.modelDir = config.modelDir
    return restored
  }

  static func summary(_ changes: [Change]) -> String? {
    guard !changes.isEmpty else { return nil }
    let phrase = changes.count == 1 ? "change needs" : "changes need"
    return "\(changes.count) \(phrase) a restart"
  }
}
