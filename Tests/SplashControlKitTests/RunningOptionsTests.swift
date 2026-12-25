import Foundation
import SplashControlKit
import Testing

@Suite("Running options")
struct RunningOptionsTests {
  /// The flags a launched server carries, in the tray's own spelling. A `nil`
  /// parameter leaves the flag out, which is how a server runs without it.
  static func launchedArgs(
    model: String = "/Volumes/Models/Qwen4-35B-A3B-GGUF:UD-Q4_K_M", adapter: String? = nil,
    thinking: String? = nil, kvFormat: String? = nil, context: String? = "256K",
    parallel: String? = "3", gpuShare: String? = "95"
  ) -> [String] {
    var args = ["serve", "--model", model]
    if let adapter { args += ["--lora", adapter] }
    if let thinking { args += ["--default-reasoning-effort", thinking] }
    if let kvFormat { args += ["--kv-format", kvFormat] }
    if let context { args += ["--max-context", context] }
    if let parallel { args += ["--max-concurrent-requests", parallel] }
    if let gpuShare { args += ["--gpu-share", gpuShare] }
    return args
  }

  @Test("a launched and an adopted command line for one server are equal")
  func launchedAndAdoptedAgree() {
    // The launcher spells the context as `256K`; the adopted argv is the
    // server's own, which echoes the token count it resolved.
    let launched = RunningOptions(
      args: RunningOptionsTests.launchedArgs(adapter: "/opt/adapters/qwen4-pi"))
    let adopted = RunningOptions(
      args: [
        "python3", "-m", "server.server", "--model",
        "/Volumes/Models/Qwen4-35B-A3B-GGUF:UD-Q4_K_M", "--lora", "/opt/adapters/qwen4-pi/",
        "--max-context", "262144", "--max-concurrent-requests", "3", "--gpu-share", "95",
      ])
    #expect(launched == adopted)
    #expect(launched?.context == "256K")
  }

  @Test("no command line means no options")
  func nilArgs() {
    #expect(RunningOptions(args: nil) == nil)
    #expect(RunningOptions(args: []) != nil)
  }

  @Test("every flag absent reads its default")
  func defaults() {
    let options = RunningOptions(args: ["serve", "--model", "qwen4"])
    #expect(options?.model == "qwen4")
    #expect(options?.adapter == "None")
    #expect(options?.thinking == "Server default")
    #expect(options?.kvCache == "Default")
    #expect(options?.context == "Default")
    #expect(options?.parallel == "Default")
    #expect(options?.gpu == "100")
  }

  @Test("an adapter's trailing slash is not a different adapter")
  func adapterTrailingSlash() {
    let plain = RunningOptions(args: RunningOptionsTests.launchedArgs(adapter: "/opt/a/pi"))
    let slashed = RunningOptions(args: RunningOptionsTests.launchedArgs(adapter: "/opt/a/pi/"))
    #expect(plain?.adapter == "pi")
    #expect(plain == slashed)
  }

  @Test("the chips run in the § 2.4 order, GPU hidden at 100, no Heat chip")
  func chipOrder() {
    let options = RunningOptions(
      args: RunningOptionsTests.launchedArgs(
        adapter: "/opt/adapters/qwen4-pi", kvFormat: "nvfp4", gpuShare: "95"))
    #expect(
      options!.chips(powerName: "Auto") == [
        HeaderChip(label: "Adapter", value: "qwen4-pi"),
        HeaderChip(label: "Thinking", value: "Server default"),
        HeaderChip(label: "KV cache", value: "NVFP4"),
        HeaderChip(label: "Context", value: "256K"),
        HeaderChip(label: "Parallel", value: "3"),
        HeaderChip(label: "GPU", value: "95%"),
        HeaderChip(label: "Power", value: "Auto"),
      ])

    // 100 % is the absence of a pacing setting, and the Metrics header never
    // carries a Heat chip (the Heat tile shows it).
    let full = RunningOptions(args: RunningOptionsTests.launchedArgs(gpuShare: "100"))
    let chips = full!.chips(powerName: nil)
    #expect(!chips.contains { $0.label == "GPU" })
    #expect(!chips.contains { $0.label == "Heat" })
  }

  @Test("the GPU chip shows the live /status share, else the running argument")
  func chipLiveGpu() {
    // Started unpaced (100), paced live to 60: the chip shows the live one.
    let unpaced = RunningOptions(args: RunningOptionsTests.launchedArgs(gpuShare: "100"))
    #expect(
      unpaced!.chips(powerName: nil, gpuPercent: 60).last
        == HeaderChip(label: "GPU", value: "60%"))
    // No live reading: the argument stands in.
    let paced = RunningOptions(args: RunningOptionsTests.launchedArgs(gpuShare: "95"))
    #expect(
      paced!.chips(powerName: nil, gpuPercent: nil).contains(
        HeaderChip(label: "GPU", value: "95%")))
    // Live at 100 hides the chip even under a paced argument — the live share
    // is what runs.
    let lifted = RunningOptions(args: RunningOptionsTests.launchedArgs(gpuShare: "95"))
    #expect(!lifted!.chips(powerName: nil, gpuPercent: 100).contains { $0.label == "GPU" })
  }

  @Test("a changed option draws its pair; more changes list two and count the rest")
  func changeLabels() {
    let before = RunningOptions(args: RunningOptionsTests.launchedArgs())
    #expect(RunningOptions.changeLabel(from: before!, to: before!) == nil)

    let adapter = RunningOptions(args: RunningOptionsTests.launchedArgs(adapter: "/opt/a/pi"))
    #expect(RunningOptions.changeLabel(from: before!, to: adapter!) == "Adapter None → pi")

    let two = RunningOptions(
      args: RunningOptionsTests.launchedArgs(adapter: "/opt/a/pi", parallel: "4"))
    #expect(
      RunningOptions.changeLabel(from: before!, to: two!) == "Adapter None → pi · Parallel 3 → 4")

    let six = RunningOptions(
      args: RunningOptionsTests.launchedArgs(
        model: "/Volumes/Models/Other-30B", adapter: "/opt/a/pi", thinking: "high",
        kvFormat: "nvfp4", parallel: "4", gpuShare: "50"))
    #expect(
      RunningOptions.changeLabel(from: before!, to: six!)
        == "Model Qwen4-35B-A3B-GGUF:UD-Q4_K_M → Other-30B · Adapter None → pi · +4")
  }
}
