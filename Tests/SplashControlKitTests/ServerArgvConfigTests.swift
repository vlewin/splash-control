import Foundation
import SplashControlKit
import Testing

@Suite("server argv to config")
struct ServerArgvConfigTests {
  static let listenerArgv = [
    "/usr/local/bin/python3", "-u", "-P", "-m", "server.server",
    "/Users/example/Splash/models/unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M",
    "--model", "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M",
    "--binary", "/opt/homebrew/bin/splash",
    "--port", "9000",
    "--serve-record", "/tmp/serve-9000.json",
    "--host=0.0.0.0",
    "--allowed-host=localhost",
    "--allowed-host=host.docker.internal",
    "--allowed-origin=app://obsidian.md",
    "--max-memory=51539607552",
    "--max-context=262144",
    "--kv-format=nvfp4",
    "--idle-release=1800.0",
    "--served-model-name=default",
    "--announce-served-name",
    "--loop-adapter=/Users/example/loop-adapters/qwen4-t3/mlx/default_t3",
    "--allow-idle-sleep",
  ]

  @Test("the listener's flags become the config")
  func mapsListenerArgv() {
    var base = SplashConfig()
    base.port = 9000
    base.autoStart = true
    let cfg = ServerArguments.configDescribingServer(Self.listenerArgv, base: base, lan: nil)

    #expect(cfg.model == "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M")
    #expect(cfg.maxMemory == "48G")
    #expect(cfg.maxContext == "256K")
    #expect(cfg.kvFormat == "nvfp4")
    #expect(cfg.idleRelease == "30m")
    #expect(cfg.servedModelName == "default")
    #expect(cfg.announceServedName)
    #expect(cfg.loopAdapterEnabled)
    #expect(cfg.loopAdapter?.hasSuffix("default_t3") == true)
    #expect(cfg.allowIdleSleep)
    #expect(cfg.allowedHost == "localhost host.docker.internal")
    #expect(cfg.extraArgs == "--allowed-origin app://obsidian.md")
    // runtime flags are never replayed, app preferences are never touched
    #expect(cfg.port == 9000)
    #expect(cfg.autoStart)
  }

  @Test("a raw token count becomes the config's K form")
  func canonicalContext() {
    let base = SplashConfig()
    func ctx(_ raw: String) -> String? {
      ServerArguments.configDescribingServer(["--max-context", raw], base: base, lan: nil).maxContext
    }
    #expect(ctx("262144") == "256K")
    #expect(ctx(" 524288 ") == "512K")
    // Outside the vocabulary — 1M means 1,000,000 tokens here, not 1024K —
    // and already-suffixed values pass through untouched.
    #expect(ctx("1048576") == "1048576")
    // The server echoes `1M` as 1000000, and that count reads back as `1M`.
    #expect(ctx("1000000") == "1M")
    #expect(ctx("64K") == "64K")
    #expect(ctx("512") == "512")
  }

  @Test("a byte memory limit becomes the config's GiB form")
  func canonicalMaxMemory() {
    let base = SplashConfig()
    func mem(_ raw: String) -> String? {
      ServerArguments.configDescribingServer(["--max-memory", raw], base: base, lan: nil).maxMemory
    }
    #expect(mem("51539607552") == "48G")
    #expect(mem(" 68719476736 ") == "64G")
    // Already in suffix form: untouched.
    #expect(mem("48G") == "48G")
    #expect(mem("auto") == "auto")
  }

  @Test("the server's seconds become the config's duration form")
  func canonicalIdleRelease() {
    let base = SplashConfig()
    func idle(_ raw: String) -> String? {
      ServerArguments.configDescribingServer(["--idle-release", raw], base: base, lan: nil).idleRelease
    }
    #expect(idle("1800.0") == "30m")
    #expect(idle("7200") == "2h")
    #expect(idle("90") == "90s")
    // Not a duration the vocabulary can spell: untouched.
    #expect(idle("off") == "off")
    #expect(idle("abc") == "abc")
  }

  @Test("a flag the server never received resets its field")
  func absentFlagResets() {
    var base = SplashConfig()
    base.kvFormat = "nvfp4"
    base.maxCacheDisk = "32G"
    base.persistentCache = true
    let cfg = ServerArguments.configDescribingServer(["--model", "some/model"], base: base, lan: nil)

    #expect(cfg.model == "some/model")
    #expect(cfg.kvFormat == nil)
    #expect(cfg.maxCacheDisk == nil)
    #expect(!cfg.persistentCache)
    #expect(cfg.extraArgs == nil)
  }

  @Test("unmapped flags are named")
  func namesUnmappedFlags() {
    let args = ["--model", "m", "--port", "9000", "--allowed-origin=app://x", "--fancy"]
    #expect(ServerArguments.unmappedFlagNames(args) == ["--allowed-origin", "--fancy"])
  }

  @Test("gpu share is adopted from the listener argv, and absent means no pacing")
  func gpuShareAdopts() {
    let base = SplashConfig()
    let paced = ServerArguments.configDescribingServer(
      ["--gpu-share", "70", "--model", "m"], base: base, lan: nil)
    let unpaced = ServerArguments.configDescribingServer(["--model", "m"], base: base, lan: nil)
    #expect(paced.gpuShare == 70)
    #expect(unpaced.gpuShare == 100)
  }

  @Test("expert file cache is adopted from the listener argv, and absent means off")
  func expertFileCacheAdopts() {
    let base = SplashConfig()
    let on = ServerArguments.configDescribingServer(
      ["--expert-file-cache", "on", "--model", "m"], base: base, lan: nil)
    let off = ServerArguments.configDescribingServer(["--model", "m"], base: base, lan: nil)
    #expect(on.expertFileCache)
    #expect(!off.expertFileCache)
    // A known config flag, so it never leaks into extraArgs.
    #expect(on.extraArgs == nil)
  }

  @Test("a file cache flag is on only when its value is on")
  func fileCacheValueReadback() {
    let base = SplashConfig()
    func ple(_ args: [String]) -> Bool {
      ServerArguments.configDescribingServer(args + ["--model", "m"], base: base, lan: nil)
        .pleFileCache
    }
    func expert(_ args: [String]) -> Bool {
      ServerArguments.configDescribingServer(args + ["--model", "m"], base: base, lan: nil)
        .expertFileCache
    }
    #expect(ple(["--ple-file-cache", "on"]))
    #expect(!ple(["--ple-file-cache", "off"]))
    // PLE also accepts `auto`; anything that is not `on` reads back off.
    #expect(!ple(["--ple-file-cache", "auto"]))
    #expect(ple(["--ple-file-cache=on"]))
    #expect(!ple(["--ple-file-cache=off"]))
    #expect(!ple([]))
    #expect(expert(["--expert-file-cache", "on"]))
    #expect(!expert(["--expert-file-cache", "off"]))
    #expect(expert(["--expert-file-cache=on"]))
    #expect(!expert(["--expert-file-cache=off"]))
    #expect(!expert([]))
  }

  @Test("a --host matching this Mac's LAN address binds as lan, not custom")
  func lanHostAdoptsAsLan() {
    let base = SplashConfig()
    let lan = ServerArguments.configDescribingServer(
      ["--host", "192.0.2.10", "--model", "m"], base: base, lan: "192.0.2.10")
    #expect(lan.bindScope == "lan")
    #expect(lan.bindHost == nil)
    let unknown = ServerArguments.configDescribingServer(
      ["--host", "192.0.2.10", "--model", "m"], base: base, lan: nil)
    #expect(unknown.bindScope == "custom")
    #expect(unknown.bindHost == "192.0.2.10")
  }

  @Test("an unverified extra flag is dropped with its value")
  func dropsUnverifiedExtraArgs() {
    let tokens = ["--allowed-origin", "app://obsidian.md", "--keep=true", "positional"]
    let kept = LaunchArguments.verifiedExtraArgs(tokens, supports: ["--keep"], log: { _ in })
    #expect(kept == ["--keep=true", "positional"])
  }
  @Test("a failed capability probe keeps extra args untouched")
  func failedProbeKeepsExtraArgs() {
    let tokens = ["--allowed-origin", "app://obsidian.md"]
    #expect(LaunchArguments.verifiedExtraArgs(tokens, supports: [], log: { _ in }) == tokens)
  }
  @Test("an unsupported extra flag is dropped and its line reaches the log")
  func dropsUnverifiedExtraArgsAndLogs() {
    var logged: [String] = []
    let tokens = ["--allowed-origin", "app://obsidian.md", "--keep=true", "positional"]
    let kept = LaunchArguments.verifiedExtraArgs(
      tokens, supports: ["--keep"], log: { logged.append($0) })
    // Same drop as the no-log path, and the line names the flag that went.
    #expect(kept == ["--keep=true", "positional"])
    #expect(logged == ["extra_args_dropped unverified=--allowed-origin reason=not in --help"])
  }

  /// `splash serve` keeps `--lora` and `--language-only` to itself; the served
  /// directory's model.json is the only trace of the adapter.
  @Test("an adopted server keeps its LoRA adapter")
  func adoptedServerKeepsAdapter() throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("splash-manifest-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let args = ["python3", "-m", "server.server", dir.path, "--model", "m"]
    func adopted(_ manifest: String, languageOnly: Bool = false) throws -> SplashConfig {
      try Data(manifest.utf8).write(to: dir.appendingPathComponent("model.json"))
      var base = SplashConfig()
      base.loraAdapter = "/old/adapter"
      base.languageOnly = languageOnly
      let flags = ServerArguments.launcherFlags(servedBy: args, savedLanguageOnly: languageOnly)
      return ServerArguments.configDescribingServer(args + flags, base: base, lan: nil)
    }

    let lora =
      #"{"vision_format":"gguf","files":{"lora/adapter_config.json":{"path":"/a/my lora/adapter_config.json"}}}"#
    #expect(try adopted(lora).loraAdapter == "/a/my lora")
    #expect(try adopted(lora, languageOnly: true).languageOnly == false)

    let plain = #"{"vision_format":"none","files":{}}"#
    #expect(try adopted(plain).loraAdapter == nil)
    #expect(try adopted(plain).languageOnly == false)
    #expect(try adopted(plain, languageOnly: true).languageOnly)
    #expect(ServerArguments.launcherFlags(servedBy: ["splash"], savedLanguageOnly: true).isEmpty)
  }
}
