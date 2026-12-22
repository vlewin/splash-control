import AppKit
import Combine
import Foundation
import Security

/// Model-specific settings remembered per model id. Switching models saves
/// the active values into the outgoing profile and loads the incoming one,
/// so a Qwen4-only adapter or store flag never reaches another target.
struct ModelProfile: Codable, Equatable {
  var id: String = "auto"
  var computeMode: String = "balanced"
  var activations: String? = nil
  var verifyRows: String? = nil
  var expertMemory: String? = nil
  var pleMemory: String? = nil
  var sparseKvMemory: String? = nil
  var cachedStates: String? = nil
  /// `--kv-format`; "nvfp4" is Qwen4-only. Per model so a switch cannot carry
  /// it to a target upstream does not support. nil = int8 (server default).
  var kvFormat: String? = nil
  var reasoningEffort: String? = nil
  var languageOnly: Bool = false
  var loopAdapter: String? = nil
  var loopAdapterEnabled: Bool = false
  var loraAdapter: String? = nil

  static func capturing(_ config: SplashConfig) -> ModelProfile {
    ModelProfile(
      id: config.profilesByModel[config.model]?.id ?? "auto",
      computeMode: config.computeMode,
      activations: config.activations,
      verifyRows: config.verifyRows,
      expertMemory: config.expertMemory,
      pleMemory: config.pleMemory,
      sparseKvMemory: config.sparseKvMemory,
      cachedStates: config.cachedStates,
      kvFormat: config.kvFormat,
      reasoningEffort: config.reasoningEffort,
      languageOnly: config.languageOnly,
      loopAdapter: config.loopAdapter,
      loopAdapterEnabled: config.loopAdapterEnabled,
      loraAdapter: config.loraAdapter)
  }

  func apply(to config: inout SplashConfig) {
    config.profilesByModel[config.model] = self
    config.computeMode = computeMode
    config.activations = activations
    config.verifyRows = verifyRows
    config.expertMemory = expertMemory
    config.pleMemory = pleMemory
    config.sparseKvMemory = sparseKvMemory
    config.cachedStates = cachedStates
    config.kvFormat = kvFormat
    config.reasoningEffort = reasoningEffort
    config.languageOnly = languageOnly
    config.loopAdapter = loopAdapter
    config.loopAdapterEnabled = loopAdapterEnabled
    config.loraAdapter = loraAdapter
  }
}

// Tolerant decode, same shape as SplashConfig's: a profile written by an
// older build may lack any of these keys, and a missing key means the
// default, never a decode failure. In an extension so the memberwise init
// (used everywhere profiles are constructed) survives.
extension ModelProfile {
  init(from c: Decoder) throws {
    let k = try c.container(keyedBy: CodingKeys.self)
    id = try k.decodeIfPresent(String.self, forKey: .id) ?? "auto"
    computeMode = try k.decodeIfPresent(String.self, forKey: .computeMode) ?? "balanced"
    activations = try k.decodeIfPresent(String.self, forKey: .activations)
    verifyRows = try k.decodeIfPresent(String.self, forKey: .verifyRows)
    expertMemory = try k.decodeIfPresent(String.self, forKey: .expertMemory)
    pleMemory = try k.decodeIfPresent(String.self, forKey: .pleMemory)
    sparseKvMemory = try k.decodeIfPresent(String.self, forKey: .sparseKvMemory)
    cachedStates = try k.decodeIfPresent(String.self, forKey: .cachedStates)
    kvFormat = try k.decodeIfPresent(String.self, forKey: .kvFormat)
    reasoningEffort = try k.decodeIfPresent(String.self, forKey: .reasoningEffort)
    languageOnly = try k.decodeIfPresent(Bool.self, forKey: .languageOnly) ?? false
    let adapter = try k.decodeIfPresent(String.self, forKey: .loopAdapter)
    loopAdapter = adapter
    // Old profiles stored the folder only; missing switch means "on", the
    // same migration the top-level config uses, so re-applying a profile
    // after an upgrade cannot silently turn the loop off.
    loopAdapterEnabled =
      try k.decodeIfPresent(Bool.self, forKey: .loopAdapterEnabled) ?? (adapter != nil)
    loraAdapter = try k.decodeIfPresent(String.self, forKey: .loraAdapter)
  }
}

/// Persisted user configuration (~/Library/Application Support/SplashControl/splash-control-config.json).
struct SplashConfig: Codable, Equatable {
  var model: String = "mlx-community/Qwen3.8-27B-4bit"
  /// A model directory on disk (`splash serve --model-dir`): a model in the
  /// Hugging Face cache that was never installed through `splash serve`.
  /// nil = resolve `model` from the Hub.
  var modelDir: String? = nil
  var port: Int = 8000  // splash's own default; matches a vanilla `splash serve`
  /// e.g. "28G" — passed to `splash serve --max-memory`; nil = auto. A fresh
  /// install takes the host's recommended tier, like `maxContext`.
  var maxMemory: String? = HardwarePreset.recommended(physicalGiB: HostMemory.physicalGiB).maxMemory
  /// e.g. "100K" — passed to `splash serve --max-context`; nil = auto. A fresh
  /// install takes the host's recommended tier, so the default agrees with the
  /// preset card (issue #8).
  var maxContext: String? = SplashConfig.defaultMaxContext(physicalGiB: HostMemory.physicalGiB)
  /// "int8" or "bf16" — `splash serve --kv-format`; nil = int8 (server default)
  var kvFormat: String? = nil
  /// "fp32" or "bf16" — `splash serve --state-format`; nil = fp32 (server default)
  var stateFormat: String? = nil
  /// "int8" or "exact" — `splash serve --cached-states` (splash 1.7.0+);
  /// nil = int8 (server default).
  var cachedStates: String? = nil
  /// "original" or "auto" — `splash serve --weights` (splash 1.7.4+);
  /// nil = original (server default); "auto" loads BF16/F16 tensors quantized to Q8_0.
  var weights: String? = nil
  /// 1...8 — `splash serve --max-concurrent-requests` (splash 1.7.1+);
  /// nil = 4 (server default).
  var maxConcurrentRequests: Int? = nil
  /// e.g. "5G", "auto", or "0" — `splash serve --max-cache-disk` SSD tier; nil/auto = auto.
  /// A fresh install takes the host's recommended tier.
  var maxCacheDisk: String? =
    HardwarePreset.recommended(physicalGiB: HostMemory.physicalGiB).maxCacheDisk
  /// Keep the SSD tier's conversation prefixes across restarts
  /// (`splash serve --persistent-cache`). Needs a non-zero `maxCacheDisk`.
  /// splash 1.2.0+ only; omitted entirely on an older binary.
  var persistentCache: Bool = false
  /// Where the persistent cache keeps its files (`splash serve --cache-dir`);
  /// nil = the engine's `~/Library/Caches/Splash/prefix-cache`. Passed only
  /// while `persistentCache` is on: the server refuses the flag without it.
  var cacheDir: String? = nil
  /// How long the engine keeps weights resident without a request, e.g. "30m"
  /// or "off" (`splash serve --idle-release`). nil/empty = server default
  /// (10m). The app ships 15m so weights outlive a gap between requests.
  /// splash 1.2.1+ only; omitted entirely on an older binary.
  var idleRelease: String? = "15m"
  /// RAM the engine holds for the routed experts of a MoE model
  /// (`splash serve --expert-memory`, splash 1.4.0+). nil = auto: all experts
  /// where memory holds them, otherwise what the context leaves. "off" loads
  /// every expert.
  var expertMemory: String? = nil
  /// RAM row cache of a Qwen3.8-Flash-Next PLE n-gram table
  /// (`splash serve --ple-memory`, splash 1.4.0+). "off" loads the whole table.
  var pleMemory: String? = nil
  /// RAM cache of the KV blocks a block-sparse model reads back from the SSD
  /// tier (`splash serve --sparse-kv-memory`, splash 1.4.0+).
  var sparseKvMemory: String? = nil
  /// Rows of each draft block the engine verifies (`splash serve --verify-rows`,
  /// splash 1.4.0+). "auto" is faster but a MoE model's output then differs from
  /// run to run; "all" repeats. Closed set, like `reasoningEffort`.
  var verifyRows: String? = nil
  /// Activation precision (`splash serve --activations`, splash 1.6.1+).
  /// nil = auto: INT8 where the GPU multiplies 8-bit twice as fast (M5 and
  /// later), bf16 everywhere else. "bf16" keeps every activation bf16, which is
  /// what a run comparable to 1.6.0 needs. Closed set, like `verifyRows`.
  var activations: String? = nil
  var noWebUI: Bool = false
  /// Skip vision preparation and loading (`splash serve --language-only`)
  var languageOnly: Bool = false
  /// GPU utilisation cap for the engine, 50…100 % (`splash serve --gpu-share`).
  /// 100 is the server default (no pacing) and emits no flag. splash 1.8.1+:
  /// omitted on an older binary, which would exit 2 at startup.
  var gpuShare: Int = 100
  /// Keep the prefill FFN on the GPU (`splash serve --disable-ane`).
  /// splash 1.3.0+ only; omitted entirely on an older binary.
  var disableAne: Bool = false
  /// Let the Mac sleep while requests are running (`splash serve
  /// --allow-idle-sleep`). splash 1.4.0+ only; omitted on an older binary.
  /// Off is the server default: the machine stays awake until the requests end.
  var allowIdleSleep: Bool = false
  /// Free the weights on demand (`splash POST /v1/memory/release`) when macOS
  /// reports memory pressure and no request is running. Off by default.
  var autoPurgeOnPressure: Bool = false
  /// Keep a thinking reply inside its thinking block until the close
  /// (`splash serve --strict-thinking`). Closed set off · on · auto; `auto`
  /// and the value form are splash 1.8.1+. Server-wide, 1.7.8+.
  var strictThinking: String = "off"
  /// Read streamed PLE table scales and biases through the macOS file cache
  /// (`splash serve --ple-file-cache on`). Server-wide, splash 1.8.0+.
  var pleFileCache: Bool = false
  /// Space-separated, maps to repeatable --allowed-host
  var allowedHost: String? = nil
  /// Where `splash serve` binds (`--host`). `loopback` (default) passes no flag;
  /// `lan` binds this Mac's own LAN IPv4 address, looked up when the server
  /// starts; `all` binds 0.0.0.0, every IPv4 interface including VPN and Docker
  /// bridges; `custom` binds `bindHost`. The app's own client and polling always
  /// use 127.0.0.1, whatever this says.
  var bindScope: String = "loopback"
  /// Address for `bindScope == "custom"`; nil otherwise.
  var bindHost: String? = nil
  /// e.g. "128M" — --max-request-size; nil = server default
  var maxRequestSize: String? = nil
  /// e.g. "1048576" — --max-image-pixels; nil = server default
  var maxImagePixels: String? = nil
  /// --api-key; nil = SPLASH_API_KEY env / unset
  var apiKey: String? = nil
  /// Coding benchmark (Harbor) setup: dataset ref, agent harness, and the
  /// jobs directory Harbor writes `<job name>/result.json` into. Empty jobs
  /// dir = the app-managed Application Support path.
  var codingDataset: String = "terminal-bench@2.0"
  var codingAgent: String = "terminus-2"
  /// The Harbor `--effort` value for the coding benchmark; "none" passes no
  /// effort. Validated per agent at spawn, never coerced here.
  var codingEffort: String = "none"
  /// Wipe the SSD prefix cache and restart the server before each run. A warm
  /// prompt cache speeds later runs up, but KV computed without a LoRA adapter
  /// is invalid with one, so runs that use an adapter want a cold start.
  /// Stays on by default (owner decision): every bench run starts from a
  /// clean server with cleared prefix cache, keeping saved runs comparable.
  var codingFreshStart: Bool = true
  var codingJobsDir: String = ""
  /// Tasks per run, passed as `harbor run --n-tasks`. Minimum 1, no ceiling;
  /// a decoded 0 or negative clamps to 1.
  var codingTaskCount: Int = 10
  /// Free-form extra `splash serve` arguments, whitespace-separated
  var extraArgs: String? = nil
  /// Extra environment for `splash serve`, one `KEY=VALUE` per line (issue
  /// #84). A GUI app inherits launchd's environment, never the login shell's,
  /// so `HF_HOME` for a model cache on another volume has to be set here.
  var envVars: String? = nil
  /// Default thinking depth (`splash serve --default-reasoning-effort`);
  /// nil = model template. Closed set from `serve --help`; anything else is
  /// refused by buildLaunchArgs rather than forwarded to crash-loop.
  var reasoningEffort: String? = nil
  /// Folder holding a Looped Qwen4 adapter (`loop_adapter_mlx.json` plus its
  /// `.safetensors`), passed as `splash serve --loop-adapter` (splash 1.7.7+).
  /// nil = serve the model normally. Gated on the binary advertising the flag.
  var loopAdapter: String? = nil
  /// Whether the loop runs at all. Off keeps the folder for later without
  /// passing the flag; a file written before this key existed had its set
  /// folder mean "on", so a missing key inherits that.
  var loopAdapterEnabled: Bool = false
  /// Local PEFT LoRA adapter folder (`splash serve --lora`, splash 1.8.1+):
  /// applied at runtime without touching the model's weights. nil = none.
  /// Stored per model, because an adapter only fits the target it was trained
  /// on. Gated on the binary advertising the flag.
  var loraAdapter: String? = nil
  /// Compute preset written by the Compute tab: `balanced`, `deterministic`,
  /// or `custom` once one of its fields is edited by hand.
  var computeMode: String = "balanced"
  /// All model-specific settings, keyed by model id. Active values live in the
  /// fields above and are captured here on model switch and on save.
  var profilesByModel: [String: ModelProfile] = [:]
  /// Legacy adapter map from the first loop-adapter release; migrated into
  /// `profilesByModel` and kept only so those config files still decode.
  var loopAdaptersByModel: [String: String] = [:]
  /// Model alias (`splash serve --served-model-name`); blank/nil = none.
  /// Defaults to "default" so harness configs survive model switches.
  /// Gated on the binary advertising the flag.
  var servedModelName: String? = "default"
  /// Report the alias first in /v1/models and in response `model` fields
  /// (`splash serve --announce-served-name`). Needs `servedModelName`
  /// (enforced in buildLaunchArgs); defaults on so clients configured from
  /// the alias survive model switches end-to-end. Gated on the binary
  /// advertising the flag.
  var announceServedName: Bool = true
  /// Override for the splash executable (nil = /opt/homebrew/bin/splash or PATH)
  var splashPath: String? = nil
  /// Show current decode tok/s as text next to the menu bar icon
  var showTrayTps: Bool = true
  /// Dashboard zoom in percent (`SplashConfig.dashboardScaleValues`); the tray's
  /// Zoom submenu sets it, the dashboard scales its typography and icons to it.
  var dashboardScale: Int = 100
  /// Fill Screen mode (issue #55): the dashboard window takes the screen's
  /// visible frame and zoom steps change only the type size. A mode, never
  /// a sixth `dashboardScale` step; persists across launches.
  var dashboardFullScreen: Bool = false
  /// Launch the server when the app starts
  var autoStart: Bool = false
  /// Stop a launched server when the app quits (Yes/No confirmed); false = leave it running
  var stopOnQuit: Bool = true
  /// Launch the monitor app itself at macOS login (SMAppService)
  var startOnLogin: Bool = false
  /// App window theme ("auto" | "light" | "dark"); "auto" follows macOS.
  /// Applied via `ThemeChoice.appearanceName`, no server restart needed.
  var theme: String = "auto"
  /// Status poll cadence in seconds (1, 2 or 5)
  var pollIntervalSec: Double = 2
  /// Chart rolling window in minutes (15 / 30 / 60 = 15 min / 30 min / 1 h)
  var windowMinutes: Int = 15

  init() {}

  /// Closed value set for `--default-reasoning-effort`, from `serve --help`.
  /// Ordered for the Settings menu; membership decides what buildLaunchArgs
  /// forwards and what the extraArgs migration accepts.
  static let reasoningEffortValues = ["none", "minimal", "low", "medium", "high", "xhigh", "max"]

  /// Upstream 1.7.7 accepts `off` as an alias of `none`. Normalise it here so
  /// the stored value and the emitted flag stay canonical: an older binary
  /// still in the supported range rejects `off` outright.
  /// The looped variant exists only over a Qwen4-35B-A3B target. The family
  /// check is a substring heuristic on the model id; it gates one section of
  /// the Model tab, so a mis-gate hides a control rather than passing a flag
  /// the target would refuse.
  nonisolated static func isQwen4Family(_ modelId: String) -> Bool {
    modelId.lowercased().contains("qwen4")
  }

  nonisolated static func canonicalReasoningEffort(_ raw: String) -> String? {
    if raw == "off" { return "none" }
    return reasoningEffortValues.contains(raw) ? raw : nil
  }

  /// Whether `--persistent-cache` has a tier to write to. Splash's default
  /// `--max-cache-disk` is `auto` (nil here, up to 32G), so Auto is a live tier
  /// and only an explicit `0` turns it off — the same rule the server applies.
  /// A blank value is a half-typed custom size, not a tier.
  nonisolated static func diskTierIsOn(_ value: String?) -> Bool {
    guard let value else { return true }
    let raw = value.trimmingCharacters(in: .whitespaces).lowercased()
    guard !raw.isEmpty else { return false }
    return raw != "0" && raw != "off"
  }

  /// splash's `--max-memory` takes bytes or a 1024-based suffix; the config's
  /// vocabulary is `48G` (G = GiB). An adopted byte count becomes its GiB form
  /// so the slider, presets and stats all read one unit.
  nonisolated static func normalizedMaxMemory(_ raw: String) -> String {
    let value = raw.trimmingCharacters(in: .whitespaces)
    guard let bytes = Int(value), bytes >= 1024 else { return raw }
    return "\(Int((Double(bytes) / 1_073_741_824).rounded()))G"
  }

  /// Closed value set for `--verify-rows`, from `serve --help`.
  static let verifyRowsValues = ["auto", "all"]

  /// Closed value set for `--activations`, from `serve --help`.
  static let activationsValues = ["auto", "bf16"]

  /// Closed value set for `--weights` (splash 1.7.4+), from `serve --help`.
  static let weightsValues = ["original", "auto"]

  /// Closed value set for `--cached-states` (splash 1.7.0+), from `serve --help`.
  static let cachedStatesValues = ["int8", "exact"]

  /// Closed value set for `--strict-thinking` (splash 1.8.1+), from `serve --help`.
  static let strictThinkingValues = ["off", "on", "auto"]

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

  /// Closed set for `bindScope`, from `serve --help`'s `--host` forms.
  static let bindScopeValues = ["loopback", "lan", "all", "custom"]

  /// Closed value set for `theme` (Settings → App): the Theme segments and
  /// the tolerant decode both read this.
  static let themeValues = ["auto", "light", "dark"]

  /// Closed range for `--gpu-share`, from `serve --help`. A value outside it is
  /// an exit-2 startup failure, so a hand-edited config is clamped, never passed.
  static let gpuShareRange = 50...100

  nonisolated static func clampedGpuShare(_ percent: Int) -> Int {
    min(max(percent, gpuShareRange.lowerBound), gpuShareRange.upperBound)
  }

  /// Bounds for `--max-concurrent-requests` (splash 1.7.1+), from `serve --help`.
  static let maxConcurrentRequestsRange = 1...8

  /// What the engine uses when `--max-concurrent-requests` is unset.
  static let defaultConcurrentRequests = 4

  /// Closed value set for `dashboardScale`, in percent. Ordered for the menu.
  static let dashboardScaleValues = [100, 125, 150, 175, 200]

  /// The factor `dashboardScale` stands for. A stored value outside the
  /// closed set (a hand-edited file, a future set change) reads as 1.0; the
  /// ConfigStore migration rewrites it to the nearest legal step.
  var dashboardScaleFactor: Double {
    Self.dashboardScaleValues.contains(dashboardScale) ? Double(dashboardScale) / 100 : 1
  }

  /// The context windows a picker can offer. Every host gets every row:
  /// issue #102 replaced the issue #8 64 GiB gate with a warning (see
  /// `contextHostWarning`). It stays opt-in: the recommended tier is never
  /// above 128K.
  static func contextChoices(physicalGiB: Double?) -> [String] {
    ["32K", "64K", "128K", "256K", "512K", "1M"]
  }

  /// Issue #102: a window above 128K on a host under 64 GiB may spill or fail
  /// to load. nil = no warning (unknown host, unparseable value, or it fits).
  static func contextHostWarning(_ maxContext: String?, physicalGiB: Double?) -> String? {
    guard let physicalGiB, physicalGiB < 64, let maxContext else { return nil }
    let value = maxContext.trimmingCharacters(in: .whitespaces).lowercased()
    let tokens: Double
    if value.hasSuffix("k") {
      guard let n = Double(value.dropLast()) else { return nil }
      tokens = n * 1024
    } else if value.hasSuffix("m") {
      guard let n = Double(value.dropLast()) else { return nil }
      tokens = n * 1_000_000
    } else {
      guard let n = Double(value) else { return nil }
      tokens = n
    }
    if tokens > 131072 {
      return "Above 128K needs 64 GiB+; this \(Int(physicalGiB)) GiB Mac may "
        + "spill to SSD or fail to load"
    }
    return nil
  }

  /// A fresh install's context window: the recommended preset's tier, so a
  /// small Mac is not handed a window its own preset card says it cannot
  /// afford (issue #8).
  static func defaultMaxContext(physicalGiB: Double?) -> String {
    HardwarePreset.recommended(physicalGiB: physicalGiB).maxContext
  }

  /// Pull a `--default-reasoning-effort <value>` pair out of a raw extraArgs
  /// string (both `--flag value` and `--flag=value` forms; last valid wins).
  /// Pure so the migration is assertable without a live server. Unknown
  /// values stay put — the server rejects them today, and the migration must
  /// not change what a running install passes.
  nonisolated static func extractReasoningEffort(from extra: String?) -> (
    rest: String?, effort: String?
  ) {
    guard let extra, !extra.isEmpty else { return (extra, nil) }
    var tokens = extra.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).map(
      String.init)
    var effort: String? = nil
    var i = tokens.startIndex
    while i < tokens.endIndex {
      let t = tokens[i]
      var value: String? = nil
      var width = 0
      if t == "--default-reasoning-effort", tokens.index(after: i) < tokens.endIndex {
        value = tokens[tokens.index(after: i)]
        width = 2
      } else if t.hasPrefix("--default-reasoning-effort=") {
        value = String(t.dropFirst("--default-reasoning-effort=".count))
        width = 1
      }
      if let value, let canonical = SplashConfig.canonicalReasoningEffort(value) {
        effort = canonical
        tokens.removeSubrange(i..<(tokens.index(i, offsetBy: width)))
      } else {
        i = tokens.index(after: i)
      }
    }
    let rest = tokens.joined(separator: " ")
    return (rest.isEmpty ? nil : rest, effort)
  }

  private enum CodingKeys: String, CodingKey {
    case model, modelDir, port, maxMemory, maxContext, kvFormat, stateFormat, cachedStates, weights,
      maxConcurrentRequests, maxCacheDisk, noWebUI,
      languageOnly,
      disableAne, allowIdleSleep, autoPurgeOnPressure, gpuShare, strictThinking, pleFileCache,
      allowedHost, bindScope, bindHost,
      maxRequestSize, maxImagePixels, apiKey, extraArgs, envVars, splashPath,
      codingDataset, codingAgent, codingEffort, codingFreshStart, codingJobsDir,
      codingTaskCount,
      servedModelName, announceServedName, reasoningEffort, loopAdapter, loopAdapterEnabled,
      loraAdapter,
      loopAdaptersByModel,
      computeMode, profilesByModel,
      showTrayTps, dashboardScale, dashboardFullScreen, autoStart, stopOnQuit, startOnLogin, theme,
      pollIntervalSec,
      windowMinutes,
      persistentCache, cacheDir, idleRelease,
      expertMemory, pleMemory, sparseKvMemory, verifyRows, activations
  }

  /// Tolerant decode: every field falls back to the default when the key is
  /// absent, so files written by older app versions never fail to load.
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let d = ConfigStore.defaults
    model = try c.decodeIfPresent(String.self, forKey: .model) ?? d.model
    modelDir = try c.decodeIfPresent(String.self, forKey: .modelDir) ?? d.modelDir
    port = try c.decodeIfPresent(Int.self, forKey: .port) ?? d.port
    maxMemory =
      try c.decodeIfPresent(String.self, forKey: .maxMemory).map(Self.normalizedMaxMemory)
      ?? d.maxMemory
    maxContext = try c.decodeIfPresent(String.self, forKey: .maxContext) ?? d.maxContext
    kvFormat = try c.decodeIfPresent(String.self, forKey: .kvFormat) ?? d.kvFormat
    stateFormat = try c.decodeIfPresent(String.self, forKey: .stateFormat) ?? d.stateFormat
    cachedStates = try c.decodeIfPresent(String.self, forKey: .cachedStates) ?? d.cachedStates
    weights = try c.decodeIfPresent(String.self, forKey: .weights) ?? d.weights
    maxConcurrentRequests =
      try c.decodeIfPresent(Int.self, forKey: .maxConcurrentRequests) ?? d.maxConcurrentRequests
    // No fallback to the default: nil (auto) is encoded as an absent key, so a
    // saved auto tier must not turn into the fresh-install tier on decode.
    maxCacheDisk = try c.decodeIfPresent(String.self, forKey: .maxCacheDisk)
    persistentCache =
      try c.decodeIfPresent(Bool.self, forKey: .persistentCache) ?? d.persistentCache
    cacheDir = try c.decodeIfPresent(String.self, forKey: .cacheDir) ?? d.cacheDir
    idleRelease = try c.decodeIfPresent(String.self, forKey: .idleRelease) ?? d.idleRelease
    expertMemory = try c.decodeIfPresent(String.self, forKey: .expertMemory) ?? d.expertMemory
    pleMemory = try c.decodeIfPresent(String.self, forKey: .pleMemory) ?? d.pleMemory
    sparseKvMemory =
      try c.decodeIfPresent(String.self, forKey: .sparseKvMemory) ?? d.sparseKvMemory
    verifyRows = try c.decodeIfPresent(String.self, forKey: .verifyRows) ?? d.verifyRows
    activations = try c.decodeIfPresent(String.self, forKey: .activations) ?? d.activations
    noWebUI = try c.decodeIfPresent(Bool.self, forKey: .noWebUI) ?? d.noWebUI
    languageOnly = try c.decodeIfPresent(Bool.self, forKey: .languageOnly) ?? d.languageOnly
    gpuShare = SplashConfig.clampedGpuShare(
      try c.decodeIfPresent(Int.self, forKey: .gpuShare) ?? d.gpuShare)
    disableAne = try c.decodeIfPresent(Bool.self, forKey: .disableAne) ?? d.disableAne
    allowIdleSleep = try c.decodeIfPresent(Bool.self, forKey: .allowIdleSleep) ?? d.allowIdleSleep
    autoPurgeOnPressure =
      try c.decodeIfPresent(Bool.self, forKey: .autoPurgeOnPressure) ?? d.autoPurgeOnPressure
    // 1.8.1 widened the flag to auto|on|off. Files written before this change
    // stored a Bool; map it rather than resetting the user's choice.
    if let legacy = try? c.decodeIfPresent(Bool.self, forKey: .strictThinking) {
      strictThinking = legacy ? "on" : "off"
    } else if let mode = try? c.decodeIfPresent(String.self, forKey: .strictThinking),
      SplashConfig.strictThinkingValues.contains(mode)
    {
      strictThinking = mode
    } else {
      strictThinking = d.strictThinking
    }
    pleFileCache = try c.decodeIfPresent(Bool.self, forKey: .pleFileCache) ?? d.pleFileCache
    allowedHost = try c.decodeIfPresent(String.self, forKey: .allowedHost) ?? d.allowedHost
    // An unknown scope must never mean "exposed": a typo would put an
    // unauthenticated server on the LAN.
    let scope = try c.decodeIfPresent(String.self, forKey: .bindScope) ?? d.bindScope
    bindScope = SplashConfig.bindScopeValues.contains(scope) ? scope : "loopback"
    bindHost = try c.decodeIfPresent(String.self, forKey: .bindHost) ?? d.bindHost
    maxRequestSize = try c.decodeIfPresent(String.self, forKey: .maxRequestSize) ?? d.maxRequestSize
    maxImagePixels = try c.decodeIfPresent(String.self, forKey: .maxImagePixels) ?? d.maxImagePixels
    apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? d.apiKey
    codingDataset = try c.decodeIfPresent(String.self, forKey: .codingDataset) ?? d.codingDataset
    codingAgent = try c.decodeIfPresent(String.self, forKey: .codingAgent) ?? d.codingAgent
    codingEffort = try c.decodeIfPresent(String.self, forKey: .codingEffort) ?? d.codingEffort
    codingFreshStart =
      try c.decodeIfPresent(Bool.self, forKey: .codingFreshStart) ?? d.codingFreshStart
    codingJobsDir = try c.decodeIfPresent(String.self, forKey: .codingJobsDir) ?? d.codingJobsDir
    codingTaskCount = max(
      try c.decodeIfPresent(Int.self, forKey: .codingTaskCount) ?? d.codingTaskCount, 1)
    extraArgs = try c.decodeIfPresent(String.self, forKey: .extraArgs) ?? d.extraArgs
    envVars = try c.decodeIfPresent(String.self, forKey: .envVars) ?? d.envVars
    servedModelName =
      try c.decodeIfPresent(String.self, forKey: .servedModelName) ?? d.servedModelName
    announceServedName =
      try c.decodeIfPresent(Bool.self, forKey: .announceServedName) ?? d.announceServedName
    reasoningEffort =
      try c.decodeIfPresent(String.self, forKey: .reasoningEffort) ?? d.reasoningEffort
    let adapter = try c.decodeIfPresent(String.self, forKey: .loopAdapter)
    loopAdapter = adapter ?? d.loopAdapter
    loopAdapterEnabled =
      try c.decodeIfPresent(Bool.self, forKey: .loopAdapterEnabled) ?? (adapter != nil)
    loraAdapter = try c.decodeIfPresent(String.self, forKey: .loraAdapter) ?? d.loraAdapter
    loopAdaptersByModel =
      try c.decodeIfPresent([String: String].self, forKey: .loopAdaptersByModel)
      ?? d.loopAdaptersByModel
    computeMode = try c.decodeIfPresent(String.self, forKey: .computeMode) ?? d.computeMode
    profilesByModel =
      try c.decodeIfPresent([String: ModelProfile].self, forKey: .profilesByModel)
      ?? d.profilesByModel
    splashPath = try c.decodeIfPresent(String.self, forKey: .splashPath) ?? d.splashPath
    showTrayTps = try c.decodeIfPresent(Bool.self, forKey: .showTrayTps) ?? d.showTrayTps
    dashboardScale = try c.decodeIfPresent(Int.self, forKey: .dashboardScale) ?? d.dashboardScale
    dashboardFullScreen =
      try c.decodeIfPresent(Bool.self, forKey: .dashboardFullScreen) ?? d.dashboardFullScreen
    autoStart = try c.decodeIfPresent(Bool.self, forKey: .autoStart) ?? d.autoStart
    stopOnQuit = try c.decodeIfPresent(Bool.self, forKey: .stopOnQuit) ?? d.stopOnQuit
    startOnLogin = try c.decodeIfPresent(Bool.self, forKey: .startOnLogin) ?? d.startOnLogin
    // Same guard as bindScope: an out-of-set value would leave the Theme
    // segments showing nothing selected, so fall back to the default.
    let themeValue = try c.decodeIfPresent(String.self, forKey: .theme) ?? d.theme
    theme = SplashConfig.themeValues.contains(themeValue) ? themeValue : "auto"
    pollIntervalSec =
      try c.decodeIfPresent(Double.self, forKey: .pollIntervalSec) ?? d.pollIntervalSec
    windowMinutes = try c.decodeIfPresent(Int.self, forKey: .windowMinutes) ?? d.windowMinutes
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

  static let defaults = SplashConfig()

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

/// Unified memory in GiB, read from `ProcessInfo`. `nil` when the host cannot
/// be read: callers take the smallest documented tier, never a guess at a
/// large one — the same fallback `HardwarePreset.recommended` applies.
enum HostMemory {
  static var physicalGiB: Double? {
    let gib = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
    return gib > 0 ? gib : nil
  }
}
