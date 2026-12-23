import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

/// Proves the command line `LaunchArguments.buildLaunchArgs` builds is
/// accepted by the *installed* `splash` binary, not just by a hard-coded
/// flag list: every run targets the fake model `test/does-not-exist` with
/// `--offline`, so `splash serve` validates all flags (~0.3 s) and then exits
/// with "cannot resolve test/does-not-exist" before any model or weight is
/// touched. A flag the parser does not know instead yields "unrecognized
/// arguments", which the control test pins. Tests skip when no splash binary
/// is installed. The suite is serialized: the launcher holds a per-port
/// flock, so two concurrent runs on the test port would refuse each other.
private enum RealSplash {
  /// First installed splash binary, same order as `SplashProcess.resolveBinary`.
  static let binary: String? = ["/opt/homebrew/bin/splash", "/usr/local/bin/splash"]
    .first { FileManager.default.isExecutableFile(atPath: $0) }

  /// `serve --help`, read once per test process; the gating source for the
  /// args built here, exactly what `SplashProcess.probeServeFlags` derives.
  static let help: String? = binary.flatMap {
    SplashProcess.capture(binary: $0, args: ["serve", "--help"])
  }

  static var supports: Set<String> { help.map(SplashProcess.longFlags) ?? [] }
  static var supportsNVFP4: Bool { help?.contains("nvfp4") ?? false }
  static var supportsQ4KV: Bool { help?.contains("q4_gs32_zpf16") ?? false }
  static var supportsStrictThinkingModes: Bool { help?.contains("auto|on|off") ?? false }

  /// A model id that exists nowhere: resolution must fail, so nothing loads.
  static let model = "test/does-not-exist"
  static let port = 58231

  /// After this the run is declared a hang. splash validates its arguments in
  /// a fraction of a second, so anything close means the command line or the
  /// binary is broken, not slow.
  static let timeout: TimeInterval = 20
}

/// One `splash serve` run: the combined output, and whether the timeout — not
/// the child — ended the wait.
private struct Verdict {
  var output = ""
  var timedOut = false
}

/// Resumes a continuation exactly once, whichever path gets there first.
private final class OnceResume: @unchecked Sendable {
  private let lock = NSLock()
  private var used = false
  private let resume: (Verdict) -> Void

  init(_ resume: @escaping (Verdict) -> Void) { self.resume = resume }

  func fire(_ verdict: Verdict) {
    lock.lock()
    let first = !used
    used = true
    lock.unlock()
    if first { resume(verdict) }
  }
}

private final class DataBox: @unchecked Sendable {
  var data = Data()
  var text: String { String(data: data, encoding: .utf8) ?? "" }
}

/// Runs `splash serve` with the given args plus `--offline` and returns the
/// combined stdout+stderr. Ends the wait after 20 s and reports the run as
/// timed out, whatever the child is doing. The guard on `--model` makes it
/// impossible for a real model to load. Async and continuation-based: blocking
/// a cooperative-pool thread on the pipes would deadlock the pool itself.
private func verdict(args: [String]) async -> Verdict {
  guard let binary = RealSplash.binary else { return Verdict() }
  guard let modelIndex = args.firstIndex(of: "--model"), modelIndex + 1 < args.count else {
    Issue.record("verdict: args carry no --model value; refusing to run")
    return Verdict()
  }
  guard args[modelIndex + 1] == RealSplash.model else {
    Issue.record("verdict: only the fake model may be launched; refusing to run")
    return Verdict()
  }
  // splash records every start under ~/Library/Application Support/Splash, and
  // no option moves that; a temporary home keeps the user's folder untouched.
  guard let home = try? makeTempDir("home") else {
    Issue.record("verdict: no temporary home; refusing to run")
    return Verdict()
  }
  defer { try? FileManager.default.removeItem(atPath: home) }

  let task = Process()
  task.executableURL = URL(fileURLWithPath: binary)
  var fullArgs = args
  fullArgs += ["--offline"]
  task.arguments = fullArgs
  // Same PATH the launcher gets from a GUI app, so the splash script finds
  // its Python runtime.
  var env = ProcessInfo.processInfo.environment
  let inherited = env["PATH"] ?? ""
  env["PATH"] =
    "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    + (inherited.isEmpty ? "" : ":\(inherited)")
  env["HOME"] = home
  task.environment = env

  let outPipe = Pipe()
  let errPipe = Pipe()
  task.standardOutput = outPipe
  task.standardError = errPipe

  // The exit signal is the termination handler, installed before run():
  // `waitUntilExit()` on a dispatch worker can miss the termination and block
  // forever even though the child is gone.
  let group = DispatchGroup()
  group.enter()
  task.terminationHandler = { _ in group.leave() }

  do {
    try task.run()
  } catch {
    Issue.record("verdict: failed to launch splash: \(error)")
    return Verdict()
  }

  // Both pipes are drained on background queues, so a full pipe buffer can
  // never deadlock the child.
  let outBox = DataBox()
  let errBox = DataBox()

  let result: Verdict = await withCheckedContinuation {
    (continuation: CheckedContinuation<Verdict, Never>) in
    let once = OnceResume { continuation.resume(returning: $0) }
    for (pipe, box) in [(outPipe, outBox), (errPipe, errBox)] {
      group.enter()
      DispatchQueue.global().async {
        box.data = pipe.fileHandleForReading.readDataToEndOfFile()
        group.leave()
      }
    }
    let timer = DispatchWorkItem {
      // The timeout has to be able to end the wait itself: a child ignoring
      // SIGTERM, or a grandchild holding a pipe open, would otherwise hang the
      // suite long past the point where the test knows it is broken.
      if task.isRunning { task.terminate() }
      // No output here: the readers may still be writing it.
      once.fire(Verdict(timedOut: true))
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + RealSplash.timeout, execute: timer)
    group.notify(queue: .global()) {
      timer.cancel()
      once.fire(Verdict(output: outBox.text + errBox.text))
    }
  }
  if result.timedOut {
    Issue.record("verdict: splash serve did not exit within \(Int(RealSplash.timeout)) s")
  }
  return result
}

/// The exact command line for a config on the fake model and test port.
private func launchArgs(_ mutate: (inout SplashConfig) -> Void) -> [String] {
  var cfg = SplashConfig()
  cfg.model = RealSplash.model
  cfg.port = RealSplash.port
  mutate(&cfg)
  return SplashProcess.buildLaunchArgs(
    cfg, supports: RealSplash.supports, supportsNVFP4: RealSplash.supportsNVFP4,
    supportsQ4KV: RealSplash.supportsQ4KV,
    supportsStrictThinkingModes: RealSplash.supportsStrictThinkingModes)
}

/// A fresh temp folder for a test; removed when the test ends.
private func makeTempDir(_ name: String) throws -> String {
  let url = FileManager.default.temporaryDirectory
    .appendingPathComponent("splash-flags-\(name)-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return url.path
}

@Suite("Real splash flags against the installed binary", .serialized)
struct RealSplashFlagsTests {

  @Test("default config: installed splash accepts the minimal command line",
        .enabled(if: RealSplash.binary != nil))
  func defaultConfig() async {
    let result = await verdict(args: launchArgs { _ in })
    #expect(result.output.contains("cannot resolve \(RealSplash.model)"),
            "output: \(result.output.suffix(400))")
  }

  @Test("every option on: the installed splash accepts the full command line",
        .enabled(if: RealSplash.binary != nil))
  func allOptionsOn() async throws {
    // Left out deliberately: --kv-format nvfp4 (Qwen4-35B-A3B-only, and the
    // fake model is not of that family), --loop-adapter (needs a folder with
    // a loop_adapter_mlx.json manifest), --lora (needs a real PEFT adapter
    // folder) and --model-dir (needs a real GGUF/MLX model at its root; with
    // it the model id is only a label, so there is no "cannot resolve" step
    // to wait for). Each is gated on the binary advertising it, and none
    // changes what parse_args proves about the rest of the line.
    let cacheDir = try makeTempDir("cache")
    defer {
      try? FileManager.default.removeItem(atPath: cacheDir)
    }
    let args = launchArgs { cfg in
      cfg.maxMemory = "8G"
      cfg.maxContext = "32K"
      cfg.kvFormat = "bf16"
      cfg.stateFormat = "bf16"
      cfg.cachedStates = "exact"
      cfg.weights = "auto"
      cfg.maxConcurrentRequests = 8
      cfg.maxCacheDisk = "5G"
      cfg.persistentCache = true
      cfg.cacheDir = cacheDir
      cfg.idleRelease = "30m"
      cfg.expertMemory = "4G"
      cfg.pleMemory = "2G"
      cfg.sparseKvMemory = "1G"
      cfg.verifyRows = "all"
      cfg.activations = "bf16"
      cfg.noWebUI = true
      cfg.languageOnly = true
      cfg.gpuShare = 50
      cfg.disableAne = true
      cfg.allowIdleSleep = true
      cfg.servedModelName = "test-alias"
      cfg.announceServedName = true
      cfg.reasoningEffort = "high"
      cfg.strictThinking = "on"
      cfg.pleFileCache = true
      cfg.expertFileCache = true
      cfg.allowedHost = "192.0.2.10 198.51.100.10"
      // "custom" scope on the loopback address, not "all": the run binds
      // the test port before the model check, and 0.0.0.0 would expose it on
      // every interface. macOS only assigns 127.0.0.1 by default.
      cfg.bindScope = "custom"
      cfg.bindHost = "127.0.0.1"
      cfg.maxRequestSize = "128M"
      cfg.maxImagePixels = "1048576"
    }
    let result = await verdict(args: args)
    #expect(result.output.contains("cannot resolve \(RealSplash.model)"),
            "output: \(result.output.suffix(400))")

    // Every flag this config earns must really be on the command line — a
    // silently gated flag fails here — unless the binary does not advertise it.
    let expected: [String] = [
      "--max-memory", "--max-context", "--kv-format", "--state-format",
      "--cached-states", "--weights", "--max-concurrent-requests", "--max-cache-disk",
      "--persistent-cache", "--cache-dir", "--idle-release", "--expert-memory", "--ple-memory",
      "--sparse-kv-memory", "--verify-rows", "--activations", "--no-webui", "--language-only",
      "--gpu-share", "--disable-ane", "--allow-idle-sleep", "--served-model-name",
      "--announce-served-name", "--default-reasoning-effort", "--strict-thinking",
      "--ple-file-cache", "--expert-file-cache", "--allowed-host", "--host", "--max-request-size",
      "--max-image-pixels",
    ]
    for flag in expected {
      if RealSplash.supports.contains(flag) {
        #expect(args.contains(flag), "\(flag) is advertised but missing from the args")
      }
    }
  }

  // One run per index instead of one run per value: run i gives every option
  // `list[i % list.count]`, so with as many runs as the longest list has
  // values, each offered value reaches splash at least once. --kv-format nvfp4 is not offered here
  // (Qwen4-35B-A3B-only); Settings offers int8 and bf16. --state-format has no
  // closed list in SplashConfig; these mirror SettingsView's Recurrent State
  // Format row.
  @Test("every value Settings offers reaches the installed splash",
        .enabled(if: RealSplash.binary != nil))
  func offeredValues() async {
    let kvFormats = ["int8", "bf16"]
    let stateFormats = ["fp32", "bf16"]
    let runs = [
      SplashConfig.cachedStatesValues, SplashConfig.weightsValues, SplashConfig.verifyRowsValues,
      SplashConfig.activationsValues, SplashConfig.reasoningEffortValues,
      SplashConfig.strictThinkingValues, kvFormats, stateFormats,
    ].map(\.count).max() ?? 0
    for i in 0..<runs {
      func value<T>(_ list: [T]) -> T { list[i % list.count] }
      let args = launchArgs { cfg in
        cfg.cachedStates = value(SplashConfig.cachedStatesValues)
        cfg.weights = value(SplashConfig.weightsValues)
        cfg.verifyRows = value(SplashConfig.verifyRowsValues)
        cfg.activations = value(SplashConfig.activationsValues)
        cfg.reasoningEffort = value(SplashConfig.reasoningEffortValues)
        cfg.strictThinking = value(SplashConfig.strictThinkingValues)
        cfg.kvFormat = value(kvFormats)
        cfg.stateFormat = value(stateFormats)
      }
      let result = await verdict(args: args)
      #expect(result.output.contains("cannot resolve \(RealSplash.model)"),
              "run \(i) args: \(args.joined(separator: " "))\noutput: \(result.output.suffix(400))")
    }
  }

  @Test("control: an unknown flag fails the check, proving it can",
        .enabled(if: RealSplash.binary != nil))
  func controlRejectsUnknownFlag() async {
    var args = launchArgs { _ in }
    args += ["--no-such-flag"]
    let result = await verdict(args: args)
    #expect(!result.output.contains("cannot resolve \(RealSplash.model)"))
    #expect(result.output.contains("unrecognized arguments"),
            "output: \(result.output.suffix(400))")
  }

  // The other half of the control: a flag the parser knows but a value it
  // does not must fail too, so "cannot resolve" is not reached by accident.
  @Test("control: a value the flag does not offer fails the check",
        .enabled(if: RealSplash.binary != nil))
  func controlRejectsBadValue() async {
    var args = launchArgs { _ in }
    args += ["--weights", "no-such-value"]
    let result = await verdict(args: args)
    #expect(!result.output.contains("cannot resolve \(RealSplash.model)"))
    #expect(result.output.contains("invalid choice"), "output: \(result.output.suffix(400))")
  }
}