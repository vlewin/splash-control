import Darwin
import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

/// The two MCP tools and the switch that owns the listener: `status` answers
/// with the serving model, `list_models` with the installed ids, and the
/// controller the Settings switch drives makes the port listen and stop.
@MainActor
@Suite("MCPTools", .serialized)
struct MCPToolsTests {
  // MARK: - The tools.

  @Test("status answers with the serving model and the ready flag")
  func statusServing() {
    let result = MCPTools.statusResult(model: "incoai/Qwen3", ready: true, state: "running")
    #expect(result["serving"] as? String == "incoai/Qwen3")
    #expect(result["ready"] as? Bool == true)
    #expect(result["state"] as? String == "running")
  }

  @Test("a server that is not up answers nulls, never zeros")
  func statusStopped() {
    let stopped = MCPTools.statusResult(model: nil, ready: nil, state: "stopped")
    #expect(stopped["serving"] is NSNull)
    #expect(stopped["ready"] is NSNull)
    #expect(stopped["state"] as? String == "stopped")

    let starting = MCPTools.statusResult(model: "m", ready: false, state: "starting")
    #expect(starting["serving"] as? String == "m")
    #expect(starting["ready"] as? Bool == false)
    #expect(starting["state"] as? String == "starting")
  }

  @Test("the tool list carries status, list_models and load_model, nothing else")
  func toolList() {
    let tools = MCPTools.toolsList()["tools"] as? [[String: Any]] ?? []
    #expect(tools.count == 3)
    #expect(
      tools.compactMap { $0["name"] as? String }.sorted()
        == ["list_models", "load_model", "status"])
    for tool in tools {
      #expect(tool["description"] as? String != nil)
      let schema = tool["inputSchema"] as? [String: Any]
      #expect(schema?["type"] as? String == "object")
    }
  }

  /// The payload of one `tools/call` answer: the inner `result` dictionary.
  private func callResult(_ name: String, _ args: [String: Any]) -> [String: Any] {
    let body = try! JSONSerialization.data(withJSONObject: args["params"] ?? [:])
    let call = MCPTools.call(name, arguments: body)
    #expect(call["error"] == nil)
    return (call["result"] as? [String: Any]) ?? [:]
  }

  @Test("a call dispatches status and list_models; anything else is an error")
  func call() {
    MCPTools.statusSnapshot = MCPTools.Snapshot(model: "m", ready: true, state: "running")
    defer { MCPTools.statusSnapshot = nil }
    let status = callResult("status", [:])
    let content = try? #require(status["content"] as? [[String: Any]])
    #expect((content?.first?["text"] as? String)?.contains("m") == true)
    #expect((status["structuredContent"] as? [String: Any])?["serving"] as? String == "m")

    let models = callResult("list_models", [:])
    #expect(models["isError"] == nil)
    #expect((models["structuredContent"] as? [String: Any])?["models"] as? [String] != nil)

    let unknown = MCPTools.call("delete_everything", arguments: nil)
    #expect(unknown["result"] == nil)
    #expect(((unknown["error"] as? [String: Any])?["code"] as? Int) == -32602)
  }

  // MARK: - load_model: the refusals before anything changes.

  /// Facts as the caller sees them: installed ids, what serves, traffic,
  /// and whether another switch runs. The memory check is not wired here
  /// yet, so `fits` stays nil, the check that could not run.
  ///
  /// "Changes nothing" is proved with the counted switch: `expectSwitches`
  /// says how often the switch may fire — every refusal passes 0, the
  /// allowed case 1 with the model id it was given. The branch reaches no
  /// other writable seam — no `Config`, no `SplashProcess`, no `save()` —
  /// but that is structural, not testable offscreen; the stronger proof (a
  /// refused load leaves the server pid and the config file untouched)
  /// belongs to the switch card's VM check.
  private func loadModel(
    _ args: [String: Any], expectSwitches: Int = 0
  ) -> [String: Any] {
    let facts = MCPTools.LoadModelFacts(
      installed: (args["installed"] as? [String]) ?? [],
      serves: args["serves"] as? String,
      activeRequests: (args["traffic"] as? Int) ?? 0,
      switching: (args["switching"] as? Bool) ?? false)
    MCPTools.loadModelFacts = facts
    let fits = MCPTools.loadModelFitsOverride
    var switches: [String] = []
    defer {
      #expect(MCPTools.loadModelFacts == facts, "load_model changed the facts it was given")
      #expect(MCPTools.loadModelFitsOverride == fits, "load_model changed the fits seam")
      #expect(switches.count == expectSwitches, "the switch fired the wrong number of times")
      if let model = args["model"] as? String, expectSwitches > 0 {
        #expect(switches == [model], "the switch was not given the model id")
      }
      MCPTools.loadModelFacts = nil
    }
    var params: [String: Any] = [:]
    if let model = args["model"] {
      params["model"] = model
    }
    let body = try! JSONSerialization.data(withJSONObject: params)
    let call = MCPTools.call("load_model", arguments: body, switchTo: { switches.append($0) })
    #expect(call["error"] == nil)
    return (call["result"] as? [String: Any]) ?? [:]
  }

  /// The tool answer as the JSON body under MCP's `content`.
  private func text(_ result: [String: Any]) -> (String, [String: Any]?) {
    let content = result["content"] as? [[String: Any]] ?? []
    let json = (content.first?["text"] as? String) ?? ""
    return (json, result["structuredContent"] as? [String: Any])
  }

  @Test("the tool list carries load_model with a model parameter")
  func loadModelInToolList() throws {
    let tools = MCPTools.toolsList()["tools"] as? [[String: Any]] ?? []
    #expect(tools.count == 3)
    let load = try #require(tools.first { $0["name"] as? String == "load_model" })
    #expect(load["description"] as? String != nil)
    let schema = try #require(load["inputSchema"] as? [String: Any])
    #expect(schema["type"] as? String == "object")
    let props = try #require(schema["properties"] as? [String: Any])
    #expect((props["model"] as? [String: Any])?["type"] as? String == "string")
  }

  @Test("a model that is not installed is refused by name")
  func loadModelNotInstalled() {
    let result = loadModel([
      "model": "nope:Q8",
      "installed": ["ukisai/Swift-Qwen4:Q4_K_XL"],
      "serves": "ukisai/Swift-Qwen4:Q4_K_XL",
      "traffic": 0,
    ])
    let (json, payload) = text(result)
    #expect(result["isError"] as? Bool == true)
    #expect(payload?["status"] as? String == "refused")
    #expect(payload?["requested"] as? String == "nope:Q8")
    #expect(json.contains("nope:Q8"))
    #expect(json.localizedCaseInsensitiveContains("installed") == true)
  }

  @Test("the model that already serves is a refusal, not a restart")
  func loadModelAlreadyServing() {
    let result = loadModel([
      "model": "ukisai/Swift-Qwen4:Q4_K_XL",
      "installed": ["ukisai/Swift-Qwen4:Q4_K_XL"],
      "serves": "ukisai/Swift-Qwen4:Q4_K_XL",
      "traffic": 0,
    ])
    let (json, payload) = text(result)
    #expect(result["isError"] as? Bool == true)
    #expect(payload?["status"] as? String == "refused")
    #expect(json.localizedCaseInsensitiveContains("already serving") == true)
  }

  @Test("a model that does not fit is refused before anything changes")
  func loadModelNoRoom() {
    MCPTools.loadModelFitsOverride = false
    defer { MCPTools.loadModelFitsOverride = nil }
    let result = loadModel([
      "model": "qwen3.8-flash:Q4",
      "installed": ["qwen3.8-flash:Q4"],
      "serves": "ukisai/Swift-Qwen4:Q4_K_XL",
      "traffic": 0,
    ])
    let (json, payload) = text(result)
    #expect(result["isError"] as? Bool == true)
    #expect(payload?["status"] as? String == "refused")
    #expect(json.localizedCaseInsensitiveContains("fit") == true)
  }

  @Test("a switch already running refuses the second one")
  func loadModelSwitching() {
    let result = loadModel([
      "model": "qwen3.8-flash:Q4",
      "installed": ["qwen3.8-flash:Q4"],
      "serves": "ukisai/Swift-Qwen4:Q4_K_XL",
      "traffic": 0,
      "switching": true,
    ])
    let (json, payload) = text(result)
    #expect(result["isError"] as? Bool == true)
    #expect(payload?["status"] as? String == "refused")
    #expect(json.localizedCaseInsensitiveContains("switch") == true)
  }

  @Test("live traffic refuses the load")
  func loadModelBusy() {
    let result = loadModel([
      "model": "qwen3.8-flash:Q4",
      "installed": ["qwen3.8-flash:Q4"],
      "serves": "ukisai/Swift-Qwen4:Q4_K_XL",
      "traffic": 2,
    ])
    let (json, payload) = text(result)
    #expect(result["isError"] as? Bool == true)
    #expect(payload?["status"] as? String == "refused")
    #expect(json.localizedCaseInsensitiveContains("request") == true)
  }

  @Test("the allowed answer accepts the request, fires the switch once, and says nothing changed yet")
  func loadModelAllowed() {
    let result = loadModel(
      [
        "model": "qwen3.8-flash:Q4",
        "installed": ["qwen3.8-flash:Q4"],
        "serves": "ukisai/Swift-Qwen4:Q4_K_XL",
        "traffic": 0,
      ],
      expectSwitches: 1)
    let (json, payload) = text(result)
    #expect(result["isError"] == nil)
    #expect(payload?["status"] as? String == "accepted")
    #expect(payload?["requested"] as? String == "qwen3.8-flash:Q4")
    #expect(json.localizedCaseInsensitiveContains("nothing has changed") == true)
  }

  @Test("a call without a model name is refused, not guessed")
  func loadModelWithoutName() {
    MCPTools.loadModelFacts = nil
    let body = Data("{}".utf8)
    let call = MCPTools.call("load_model", arguments: body, switchTo: { _ in })
    #expect(call["error"] == nil)
    let result = (call["result"] as? [String: Any]) ?? [:]
    let (json, payload) = text(result)
    #expect(result["isError"] as? Bool == true)
    #expect(payload?["status"] as? String == "refused")
    #expect(json.localizedCaseInsensitiveContains("model") == true)

    let noArgs = MCPTools.call("load_model", arguments: nil, switchTo: { _ in })
    #expect(noArgs["error"] == nil)
    let empty = text((noArgs["result"] as? [String: Any]) ?? [:])
    #expect(empty.1?["status"] as? String == "refused")
  }

  @Test("status without a snapshot answers nulls instead of failing")
  func statusWithoutProvider() {
    MCPTools.statusSnapshot = nil
    let status = callResult("status", [:])
    #expect((status["structuredContent"] as? [String: Any])?["serving"] is NSNull)
    #expect((status["structuredContent"] as? [String: Any])?["state"] as? String == "stopped")
  }

  // MARK: - The switch.

  @Test("the switch persists as mcpEnabled, off by default, missing key reads off")
  func configFlag() throws {
    #expect(SplashConfig.defaults.mcpEnabled == false)

    var cfg = SplashConfig()
    cfg.mcpEnabled = true
    let data = try JSONEncoder().encode(cfg)
    #expect(try JSONDecoder().decode(SplashConfig.self, from: data).mcpEnabled == true)

    // A file written before the key existed carries no mcpEnabled at all.
    var json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    json.removeValue(forKey: "mcpEnabled")
    let legacy = try JSONSerialization.data(withJSONObject: json)
    #expect(try JSONDecoder().decode(SplashConfig.self, from: legacy).mcpEnabled == false)
  }

  /// True while something accepts connections on the port.
  private func portOpen(_ port: Int) -> Bool {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { return false }
    defer { close(fd) }
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = UInt16(port).bigEndian
    address.sin_addr = in_addr(s_addr: UInt32(0x7F00_0001).bigEndian)
    var timeout = timeval(tv_sec: 2, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    return withUnsafeBytes(of: &address) {
      connect(
        fd, $0.bindMemory(to: sockaddr.self).baseAddress,
        socklen_t(MemoryLayout<sockaddr_in>.size))
    } == 0
  }

  @Test("the switch makes the port listen and stop listening")
  func switchListens() throws {
    let controller = MCPController(port: 0)
    defer { controller.stop() }
    var cfg = SplashConfig()
    cfg.apiKey = "test-key"

    controller.setEnabled(true, config: cfg)
    let port = try #require(controller.boundPort, "the listener did not bind")
    #expect(portOpen(port), "the port does not listen while the switch is on")

    controller.setEnabled(false, config: cfg)
    #expect(controller.boundPort == nil, "the listener survived the switch-off")
    #expect(!portOpen(port), "the port still listens after the switch-off")
  }

  @Test("the switch off in the config leaves nothing listening")
  func switchOffStaysOff() {
    let controller = MCPController(port: 0)
    defer { controller.stop() }
    controller.setEnabled(false, config: SplashConfig())
    #expect(controller.boundPort == nil)
  }
}
