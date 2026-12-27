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

  @Test("the tool list carries status and list_models, nothing else")
  func toolList() {
    let tools = MCPTools.toolsList()["tools"] as? [[String: Any]] ?? []
    #expect(tools.count == 2)
    #expect(tools.compactMap { $0["name"] as? String }.sorted() == ["list_models", "status"])
    for tool in tools {
      #expect(tool["description"] as? String != nil)
      let schema = tool["inputSchema"] as? [String: Any]
      #expect(schema?["type"] as? String == "object")
    }
  }

  @Test("a call dispatches status and list_models; anything else is an error")
  func call() {
    MCPTools.statusSnapshot = MCPTools.Snapshot(model: "m", ready: true, state: "running")
    defer { MCPTools.statusSnapshot = nil }
    let status = MCPTools.call("status", arguments: Data("{}".utf8))
    #expect(status["error"] == nil)
    #expect((status["result"] as? [String: Any])?["serving"] as? String == "m")

    let models = MCPTools.call("list_models", arguments: nil)
    #expect(models["error"] == nil)
    #expect((models["result"] as? [String: Any])?["models"] as? [String] != nil)

    let unknown = MCPTools.call("delete_everything", arguments: nil)
    #expect(unknown["result"] == nil)
    #expect(((unknown["error"] as? [String: Any])?["code"] as? Int) == -32602)
  }

  @Test("status without a snapshot answers nulls instead of failing")
  func statusWithoutProvider() {
    MCPTools.statusSnapshot = nil
    let status = MCPTools.call("status", arguments: Data("{}".utf8))
    #expect(status["error"] == nil)
    #expect((status["result"] as? [String: Any])?["serving"] is NSNull)
    #expect((status["result"] as? [String: Any])?["state"] as? String == "stopped")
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
