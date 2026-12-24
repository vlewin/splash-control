import Foundation
import SplashControlKit
import Testing

@Test("PendingRestart: identical argv produces no changes")
func pendingRestartIdentical() {
  let args = ["serve", "--model", "a/b", "--port", "8000", "--max-context", "128K"]
  #expect(PendingRestart.changes(saved: args, running: args).isEmpty)
}

@Test("PendingRestart: reports a value change with its Settings label")
func pendingRestartValueChange() {
  let saved = ["serve", "--max-context", "128K"]
  let running = ["serve", "--max-context", "256K"]
  let changes = PendingRestart.changes(saved: saved, running: running)
  #expect(
    changes == [
      .init(flag: "--max-context", label: "Context Window", running: "256K", saved: "128K")
    ])
}

@Test("PendingRestart: reports a boolean toggle as on or absent")
func pendingRestartBooleanToggle() {
  let saved = ["serve", "--language-only"]
  let running = ["serve"]
  #expect(
    PendingRestart.changes(saved: saved, running: running) == [
      .init(flag: "--language-only", label: "Language Only", running: nil, saved: "on")
    ])
  #expect(
    PendingRestart.changes(saved: running, running: saved) == [
      .init(flag: "--language-only", label: "Language Only", running: "on", saved: nil)
    ])
}

@Test("PendingRestart: reports flags present on only one side")
func pendingRestartOneSidedFlag() {
  let saved = ["serve", "--max-memory", "48G"]
  let running = ["serve", "--gpu-share", "80"]
  #expect(
    PendingRestart.changes(saved: saved, running: running) == [
      .init(flag: "--max-memory", label: "Max Memory", running: nil, saved: "48G"),
      .init(flag: "--gpu-share", label: "GPU Share", running: "80", saved: nil),
    ])
}

@Test("PendingRestart: ignores model directory and port, but not the model")
func pendingRestartIgnoresImmediateFlags() {
  let saved = ["serve", "--model-dir", "/old", "--port", "8000"]
  let running = ["serve", "--model-dir", "/new", "--port", "9000"]
  #expect(PendingRestart.changes(saved: saved, running: running).isEmpty)
}

@Test("PendingRestart: a model pick is a Model change that needs a restart")
func pendingRestartModelChange() {
  let saved = ["serve", "--model", "b/new", "--port", "8000"]
  let running = ["serve", "--model", "a/old", "--port", "8000"]
  #expect(
    PendingRestart.changes(saved: saved, running: running) == [
      .init(flag: "--model", label: "Model", running: "a/old", saved: "b/new")
    ])
  #expect(PendingRestart.changes(saved: running, running: running).isEmpty)
}

@Test("PendingRestart: runningModel names the model the running server serves")
func pendingRestartRunningModel() {
  #expect(
    PendingRestart.runningModel(["serve", "--model-dir", "/m", "--model", "b/running"])
      == "b/running")
  #expect(PendingRestart.runningModel(["serve", "--model-dir", "/m"]) == nil)
}

@Test("PendingRestart: follows saved order then running-only flags")
func pendingRestartOrder() {
  let saved = ["serve", "--max-context", "128K", "--language-only"]
  let running = ["serve", "--gpu-share", "80", "--max-context", "256K"]
  #expect(
    PendingRestart.changes(saved: saved, running: running).map(\.flag) == [
      "--max-context", "--language-only", "--gpu-share",
    ])
}

@Test("PendingRestart: summarizes singular and plural change counts")
func pendingRestartSummary() {
  let change = PendingRestart.Change(
    flag: "--max-context", label: "Context Window", running: "256K", saved: "128K")
  #expect(PendingRestart.summary([]) == nil)
  #expect(PendingRestart.summary([change]) == "1 change needs a restart")
  #expect(
    PendingRestart.summary([change, change]) == "2 changes need a restart")
}

@Test("PendingRestart: discard restores server fields but keeps model identity")
func pendingRestartDiscarded() {
  var config = SplashConfig()
  config.model = "a/saved"
  config.modelDir = "/models/saved"
  config.maxContext = "128K"

  let discarded = PendingRestart.discarded(
    config: config,
    running: [
      "serve", "--model", "b/running", "--model-dir", "/models/running", "--max-context", "256K",
    ],
    lan: nil
  )

  #expect(discarded.maxContext == "256K")
  #expect(discarded.model == "a/saved")
  #expect(discarded.modelDir == "/models/saved")
}

@Test("PendingRestart: repeated running-only flags merge into one change")
func pendingRestartRunningOnlyRepeated() {
  let changes = PendingRestart.changes(
    saved: ["serve"], running: ["serve", "--allowed-host", "b", "--allowed-host", "a"])
  #expect(
    changes == [
      .init(flag: "--allowed-host", label: "Allowed Hosts", running: "a, b", saved: nil)
    ])
}

@Test("PendingRestart: 262144 and 256K are the same value")
func pendingRestartNormalized() {
  #expect(
    PendingRestart.changes(
      saved: ["--max-context", "256K", "--max-memory", "48G"],
      running: ["--max-context", "262144", "--max-memory", "48G"]
    ).isEmpty)
}

@Test("PendingRestart: a flag spelling out the server default is no change")
func pendingRestartServerDefaults() {
  let defaults = [
    ("--expert-file-cache", "off"),
    ("--ple-file-cache", "auto"),
    ("--gpu-share", "100"),
  ]
  for (flag, value) in defaults {
    let explicit = ["serve", flag, value]
    #expect(PendingRestart.changes(saved: ["serve"], running: explicit).isEmpty)
    #expect(PendingRestart.changes(saved: explicit, running: ["serve"]).isEmpty)
  }
}

@Test("PendingRestart: a value that is not the default is still a change")
func pendingRestartNonDefaultIsAChange() {
  // PLE's default is `auto`, so `off` is a real value on both sides.
  #expect(
    PendingRestart.changes(
      saved: ["serve", "--ple-file-cache", "on"],
      running: ["serve", "--ple-file-cache", "off"]
    ) == [
      .init(flag: "--ple-file-cache", label: "PLE File Cache", running: "off", saved: "on")
    ])
  // Expert file cache defaults to `off`, so a running `off` reads as no flag.
  #expect(
    PendingRestart.changes(
      saved: ["serve", "--expert-file-cache", "on"],
      running: ["serve", "--expert-file-cache", "off"]
    ) == [
      .init(flag: "--expert-file-cache", label: "Expert File Cache", running: nil, saved: "on")
    ])
  #expect(
    PendingRestart.changes(saved: ["serve", "--ple-file-cache", "off"], running: ["serve"])
      == [
        .init(flag: "--ple-file-cache", label: "PLE File Cache", running: nil, saved: "off")
      ])
}

@Test("PendingRestart: the server's 1000000 echo is the saved 1M")
func pendingRestartMaxContextMillion() {
  #expect(
    PendingRestart.changes(saved: ["--max-context", "1M"], running: ["--max-context=1000000"])
      .isEmpty)
}

@Test("PendingRestart: repeated flags compare every value")
func pendingRestartRepeatedFlags() {
  let c = PendingRestart.changes(
    saved: ["--allowed-host", "a", "--allowed-host", "b"],
    running: ["--allowed-host", "a", "--allowed-host", "c"])
  #expect(c.map(\.label) == ["Allowed Hosts"])
  #expect(c.first?.running == "a, c")
}

@Test("PendingRestart: runningModel takes the last --model, like flagValue")
func pendingRestartRunningModelLastWins() {
  let running = ["serve", "--model", "a/one", "--max-context", "8K", "--model", "b/two"]
  #expect(PendingRestart.runningModel(running) == "b/two")
  #expect(
    PendingRestart.runningModel(running) == ServerArguments.flagValue("--model", in: running))
}


@Test("PendingRestart: a model-dir-only running argv has no Model change to discard")
func pendingRestartModelDirOnlyRunning() {
  var config = SplashConfig()
  config.model = "a/saved"
  let running = ["serve", "--model-dir", "/models/running"]
  #expect(
    PendingRestart.changes(saved: ["serve", "--model", "a/saved"], running: running).isEmpty)

  // Discard cannot name a running model, so it keeps the saved id — and the
  // Model change must not survive it.
  let discarded = PendingRestart.discarded(config: config, running: running, lan: nil)
  #expect(discarded.model == "a/saved")
  let after = PendingRestart.changes(
    saved: LaunchArguments.buildLaunchArgs(discarded, lan: nil, log: { _ in }), running: running)
  #expect(!after.contains { $0.flag == "--model" })
}
