import Darwin
import Dispatch
import Foundation
import SplashControlKit
import Testing

@testable import SplashControl

/// The MCP surface in one serialized suite: the tools and the controller
/// (MCPToolsTests' original ground), the listener over real sockets
/// (MCPServerTests' ground), and the wiring that keeps the listener running
/// and the snapshot fresh (the three faults). One suite because all of it
/// drives the same `MCPTools` seams, which parallel suites would clobber.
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
  /// whether another switch runs, and the memory check's answer (`fits`).
  ///
  /// "Changes nothing" is proved with the counted switch: `expectSwitches`
  /// says how often the switch may fire — every refusal passes 0, the
  /// allowed case 1 with the model id it was given. The branch reaches no
  /// other writable seam — no `Config`, no `SplashProcess`, no `save()` —
  /// but that is structural, not testable offscreen; the stronger proof (a
  /// refused load leaves the server pid and the config file untouched)
  /// belongs to the switch card's VM check.
  private func loadModel(
    _ args: [String: Any], expectSwitches: Int = 0, memoryCheck: ((String) -> Bool?)? = nil
  ) -> [String: Any] {
    let facts = MCPTools.LoadModelFacts(
      installed: (args["installed"] as? [String]) ?? [],
      serves: args["serves"] as? String,
      activeRequests: (args["traffic"] as? Int) ?? 0,
      switching: (args["switching"] as? Bool) ?? false,
      fits: args["fits"] as? Bool)
    MCPTools.loadModelFacts = facts
    let savedCheck = MCPTools.memoryCheck
    MCPTools.memoryCheck = memoryCheck
    var switches: [String] = []
    defer {
      MCPTools.memoryCheck = savedCheck
      #expect(MCPTools.loadModelFacts == facts, "load_model changed the facts it was given")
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
    let result = loadModel(
      [
        "model": "qwen3.8-flash:Q4",
        "installed": ["qwen3.8-flash:Q4"],
        "serves": "ukisai/Swift-Qwen4:Q4_K_XL",
        "traffic": 0,
      ],
      memoryCheck: { _ in false })
    let (json, payload) = text(result)
    #expect(result["isError"] as? Bool == true)
    #expect(payload?["status"] as? String == "refused")
    #expect(json.localizedCaseInsensitiveContains("fit") == true)
  }

  @Test("a request with no memory check makes no claim, it is not refused on the poll's fits")
  func loadModelNoMemoryClaim() {
    // The poll computed `fits` against the CONFIGURED model, which this
    // request does not name: its "too big" must not refuse this one.
    let result = loadModel(
      [
        "model": "ukisai/Swift-Qwen4:Q4_K_XL",
        "installed": ["ukisai/Swift-Qwen4:Q4_K_XL", "small:Q4"],
        "serves": "small:Q4",
        "traffic": 0,
        "fits": false,
      ],
      expectSwitches: 1)
    let (json, payload) = text(result)
    #expect(result["isError"] == nil)
    #expect(
      payload?["status"] as? String == "accepted", Comment(rawValue: json))
  }

  @Test("a check that cannot run makes no claim: nil is not a refusal")
  func loadModelNoCheckIsNoRefusal() {
    // The floor of the requested model is unknown and the budget unreadable:
    // the check ran and answered nil, so the load is allowed, not refused.
    let result = loadModel(
      [
        "model": "dense-27b",
        "installed": ["dense-27b", "small:Q4"],
        "serves": "small:Q4",
        "traffic": 0,
      ],
      expectSwitches: 1, memoryCheck: { _ in nil })
    let (json, payload) = text(result)
    #expect(result["isError"] == nil)
    #expect(
      payload?["status"] as? String == "accepted", Comment(rawValue: json))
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

  @Test(
    "the allowed answer accepts the request, fires the switch once, and says nothing changed yet")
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

  // MARK: - The listener over real sockets.

  private func post(
    to port: Int, path: String = "/mcp", origin: String? = nil, authorization: String? = nil,
    body: Data = Data("{}".utf8)
  ) -> (status: Int, headers: [String: String], body: Data) {
    var request = "POST \(path) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\n"
    if let origin { request += "Origin: \(origin)\r\n" }
    if let authorization { request += "Authorization: \(authorization)\r\n" }
    request += "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
    return send(
      to: port, raw: Data((request + String(data: body, encoding: .utf8)!).utf8))
  }

  private func get(to port: Int, path: String = "/mcp") -> (status: Int, body: Data) {
    let raw = "GET \(path) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nConnection: close\r\n\r\n"
    let (status, _, body) = send(to: port, raw: Data(raw.utf8))
    return (status, body)
  }

  private func send(to port: Int, raw: Data) -> (status: Int, headers: [String: String], body: Data)
  {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    defer { close(fd) }
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = UInt16(port).bigEndian
    address.sin_addr = in_addr(s_addr: UInt32(0x7F00_0001).bigEndian)
    precondition(
      withUnsafeBytes(of: &address) {
        connect(
          fd, $0.bindMemory(to: sockaddr.self).baseAddress,
          socklen_t(MemoryLayout<sockaddr_in>.size))
      } == 0, "connect to the listener failed")
    // A listener that never answers must fail the test, not hang it.
    var timeout = timeval(tv_sec: 10, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

    var written = 0
    raw.withUnsafeBytes { buffer in
      while written < buffer.count {
        let n = Darwin.send(
          fd, buffer.baseAddress!.advanced(by: written), buffer.count - written, 0)
        precondition(n > 0, "send failed")
        written += n
      }
    }
    var data = Data()
    var chunk = [UInt8](repeating: 0, count: 4096)
    while true {
      let n = recv(fd, &chunk, chunk.count, 0)
      if n <= 0 { break }
      data.append(contentsOf: chunk.prefix(n))
    }
    // Split the answer into status line, headers and body.
    guard let headEnd = data.range(of: Data("\r\n\r\n".utf8)) else {
      Issue.record("no header terminator in the answer")
      return (-1, [:], Data())
    }
    let head = String(decoding: data[data.startIndex..<headEnd.lowerBound], as: UTF8.self)
      .split(separator: "\r\n")
    let status = Int(head.first?.split(separator: " ")[1] ?? "") ?? -1
    var headers: [String: String] = [:]
    for line in head.dropFirst() {
      guard let colon = line.firstIndex(of: ":") else { continue }
      headers[String(line[..<colon]).lowercased()] =
        String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
    }
    // The body begins right after the terminator; an empty body ends there.
    let bodyStart = headEnd.upperBound
    let body = bodyStart < data.endIndex ? Data(data[bodyStart...]) : Data()
    return (status, headers, body)
  }

  private func jsonBody(_ body: Data) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]
  }

  private func withServer(
    apiKey: String = "", _ run: (Int) throws -> Void
  ) throws {
    let server = MCPServer(port: 0, apiKey: apiKey)
    try server.start()
    defer { server.stop() }
    try run(server.boundPort)
  }

  @Test("initialize answers with the protocol version and the server info")
  func initialize() throws {
    try withServer { port in
      let (status, _, body) = post(
        to: port,
        body: Data(
          """
          {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25"}}
          """.utf8))
      #expect(status == 200)
      let json = jsonBody(body)
      #expect(json["id"] as? Int == 1)
      let result = json["result"] as? [String: Any] ?? [:]
      #expect(result["protocolVersion"] as? String == "2025-11-25")
      #expect(result["serverInfo"] as? [String: Any] != nil)
      #expect((result["capabilities"] as? [String: Any])?["tools"] as? [String: Any] != nil)
    }
  }

  @Test("a notification is accepted with 202 and an empty body")
  func notification() throws {
    try withServer { port in
      let (status, _, body) = post(
        to: port,
        body: Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8))
      #expect(status == 202)
      #expect(body.isEmpty)
    }
  }

  @Test("tools/list answers with the three tools the endpoint serves")
  func toolsList() throws {
    try withServer { port in
      let (status, _, body) = post(
        to: port,
        body: Data(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#.utf8))
      #expect(status == 200)
      let result = jsonBody(body)["result"] as? [String: Any] ?? [:]
      let tools = result["tools"] as? [[String: Any]] ?? []
      #expect(tools.count == 3)
      #expect(
        tools.compactMap { $0["name"] as? String }.sorted()
          == ["list_models", "load_model", "status"])
    }
  }

  @Test("ping answers with an empty result")
  func ping() throws {
    try withServer { port in
      let (status, _, body) = post(
        to: port, body: Data(#"{"jsonrpc":"2.0","id":3,"method":"ping"}"#.utf8))
      #expect(status == 200)
      let result = jsonBody(body)["result"] as? [String: Any] ?? [:]
      #expect(result.isEmpty)
    }
  }

  /// Facts as they make `qwen3.8-flash:Q4` installable, serving and idle, so
  /// a success and a refusal differ only in the requested id.
  private func installSeam() {
    MCPTools.loadModelFacts = MCPTools.LoadModelFacts(
      installed: ["qwen3.8-flash:Q4"], serves: "ukisai/Swift-Qwen4:Q4_K_XL")
  }

  private func callTool(_ port: Int, _ name: String, _ model: String? = nil) -> (Int, [String: Any])
  {
    var params: [String: Any] = ["name": name, "arguments": NSNull()]
    if let model {
      params["arguments"] = ["model": model]
    }
    let body = try! JSONSerialization.data(
      withJSONObject: ["jsonrpc": "2.0", "id": 7, "method": "tools/call", "params": params])
    let (status, _, reply) = post(to: port, body: body)
    return (status, jsonBody(reply))
  }

  @Test("a successful tools/call carries content and structuredContent")
  func callSuccess() throws {
    installSeam()
    MCPTools.statusSnapshot = nil  // The answer describes no snapshot, whatever ran before.
    defer { MCPTools.loadModelFacts = nil }
    try withServer { port in
      let (status, json) = callTool(port, "status")
      #expect(status == 200)
      #expect(json["error"] == nil)
      let result = try #require(json["result"] as? [String: Any])
      let content = result["content"] as? [[String: Any]]
      #expect((content?.first?["text"] as? String)?.contains("state") == true)
      let structured = try #require(result["structuredContent"] as? [String: Any])
      #expect(structured["state"] as? String == "stopped")
      #expect(structured["serving"] is NSNull)
    }
  }

  @Test("a refused tools/call answers with a result carrying isError true")
  func callRefusal() throws {
    installSeam()
    defer { MCPTools.loadModelFacts = nil }
    try withServer { port in
      let (status, json) = callTool(port, "load_model", "nope:Q8")
      #expect(status == 200)
      #expect(json["error"] == nil)
      let result = try #require(json["result"] as? [String: Any])
      #expect(result["isError"] as? Bool == true)
      let content = try #require(result["content"] as? [[String: Any]])
      #expect((content.first?["text"] as? String)?.contains("nope:Q8") == true)
      let structured = try #require(result["structuredContent"] as? [String: Any])
      #expect(structured["status"] as? String == "refused")
      #expect(structured["requested"] as? String == "nope:Q8")
    }
  }

  @Test("an unknown tool is a JSON-RPC error -32602, not a result")
  func callUnknownTool() throws {
    try withServer { port in
      let (status, json) = callTool(port, "delete_everything")
      #expect(status == 200)
      let error = try #require(json["error"] as? [String: Any])
      #expect(error["code"] as? Int == -32602)
      #expect((error["message"] as? String)?.contains("delete_everything") == true)
      #expect(json["result"] == nil)
    }
  }

  @Test("a GET on /mcp is refused with 405: no SSE stream")
  func getRefused() throws {
    try withServer { port in
      #expect(get(to: port).status == 405)
    }
  }

  @Test("a path that is not /mcp is refused with 404")
  func notFound() throws {
    try withServer { port in
      #expect(post(to: port, path: "/").status == 404)
      #expect(post(to: port, path: "/mcp/").status == 404)
    }
  }

  @Test("a browser Origin is refused with 403")
  func badOrigin() throws {
    try withServer { port in
      let (status, _, _) = post(to: port, origin: "https://evil.example")
      #expect(status == 403)
    }
  }

  @Test("a set key needs the same bearer token: 401 without it, 200 with it")
  func key() throws {
    try withServer(apiKey: "test-key") { port in
      let (missing, _, _) = post(to: port)
      #expect(missing == 401)
      let (wrong, _, _) = post(to: port, authorization: "Bearer other")
      #expect(wrong == 401)
      let (right, _, body) = post(
        to: port, authorization: "Bearer test-key",
        body: Data(#"{"jsonrpc":"2.0","id":4,"method":"ping"}"#.utf8))
      #expect(right == 200)
      let result = jsonBody(body)["result"] as? [String: Any] ?? [:]
      #expect(result.isEmpty)
    }
  }

  @Test("a body that is not a JSON-RPC request is refused with 400")
  func malformed() throws {
    try withServer { port in
      #expect(post(to: port, body: Data("nope".utf8)).status == 400)
    }
  }

  /// The listener's answer to a `Content-Length` it will not read: the status
  /// line, or -1 when the connection is dropped without one. The claimed body
  /// never arrives, so the listener has to give up on the claim itself.
  private func postWithClaimedLength(_ port: Int, _ length: Int) -> Int {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    defer { close(fd) }
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = UInt16(port).bigEndian
    address.sin_addr = in_addr(s_addr: UInt32(0x7F00_0001).bigEndian)
    precondition(
      withUnsafeBytes(of: &address) {
        connect(
          fd, $0.bindMemory(to: sockaddr.self).baseAddress,
          socklen_t(MemoryLayout<sockaddr_in>.size))
      } == 0, "connect to the listener failed")
    // A listener that never answers must fail the test, not hang it.
    var timeout = timeval(tv_sec: 10, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

    let head = "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nContent-Length: \(length)\r\n\r\n"
    precondition(Darwin.send(fd, head, head.utf8.count, 0) == head.utf8.count, "send failed")
    // The body never arrives; the listener has to give up on the claim.
    var data = Data()
    var chunk = [UInt8](repeating: 0, count: 4096)
    let n = recv(fd, &chunk, chunk.count, 0)
    if n > 0 { data.append(contentsOf: chunk.prefix(n)) }
    guard let headEnd = data.range(of: Data("\r\n\r\n".utf8)) else { return -1 }
    let statusLine =
      String(decoding: data[data.startIndex..<headEnd.lowerBound], as: UTF8.self)
      .split(separator: "\r\n").first ?? ""
    return Int(statusLine.split(separator: " ").dropFirst().first ?? "") ?? -1
  }

  @Test("a claimed body over the cap is refused, and the listener survives it")
  func oversizedBodyRefused() throws {
    try withServer { port in
      // Refused like a malformed body: no answer, the connection dropped.
      #expect(postWithClaimedLength(port, 1024 * 1024 + 1) == -1)
      #expect(
        post(to: port, body: Data(#"{"jsonrpc":"2.0","id":9,"method":"ping"}"#.utf8)).status
          == 200)
    }
  }

  @Test("a client that connects and sends nothing cannot hold the accept loop")
  func silentClientDoesNotBlockTheLoop() throws {
    try withServer { port in
      let silent = socket(AF_INET, SOCK_STREAM, 0)
      defer { close(silent) }
      var address = sockaddr_in()
      address.sin_family = sa_family_t(AF_INET)
      address.sin_port = UInt16(port).bigEndian
      address.sin_addr = in_addr(s_addr: UInt32(0x7F00_0001).bigEndian)
      precondition(
        withUnsafeBytes(of: &address) {
          connect(
            silent, $0.bindMemory(to: sockaddr.self).baseAddress,
            socklen_t(MemoryLayout<sockaddr_in>.size))
        } == 0, "connect to the listener failed")
      // The silent connection is first in the accept loop's queue. Without a
      // deadline on the accepted socket, the request below is never answered.
      let deadline = Date().addingTimeInterval(20)
      var status = -1
      repeat {
        status =
          post(to: port, body: Data(#"{"jsonrpc":"2.0","id":8,"method":"ping"}"#.utf8))
          .status
      } while status == -1 && Date() < deadline
      #expect(status == 200)
    }
  }

  @Test("an unknown method answers with the JSON-RPC error -32601")
  func unknownMethod() throws {
    try withServer { port in
      let (status, _, body) = post(
        to: port, body: Data(#"{"jsonrpc":"2.0","id":5,"method":"resources/list"}"#.utf8))
      #expect(status == 200)
      let error = jsonBody(body)["error"] as? [String: Any]
      #expect(error?["code"] as? Int == -32601)
    }
  }

  // MARK: - The wiring: the listener runs and the status stays fresh.

  /// A status as the pure snapshot function reads it: the serving model and
  /// the ready flag, nothing else the poll could carry.
  private func status(model: String?, ready: Bool?) -> StatusDTO {
    let json = """
      {"ready": \(ready.map { $0 ? "true" : "false" } ?? "null"),
       "instance": {"model": \(model.map { "\"\($0)\"" } ?? "null")}}
      """
    return (try? JSONDecoder().decode(StatusDTO.self, from: Data(json.utf8))) ?? StatusDTO()
  }

  @Test("the snapshot is the model and ready flag of the poll that just ran")
  func snapshotRunning() {
    let snap = MCPTools.statusSnapshot(status: status(model: "a:Q4", ready: true), state: .running)
    #expect(snap == MCPTools.Snapshot(model: "a:Q4", ready: true, state: "running"))
  }

  @Test("after a stop the snapshot serves nothing: null model, not-ready")
  func snapshotStoppedAfterRunning() {
    // The poll before the stop said "a:Q4" and ready; the stop's own poll
    // carries no status, so the snapshot must not keep either.
    let snap = MCPTools.statusSnapshot(status: nil, state: .stopped)
    #expect(snap.model == nil)
    #expect(snap.ready != true)
    #expect(snap == MCPTools.Snapshot(model: nil, ready: nil, state: "stopped"))
  }

  @Test("while loading the snapshot is starting with no model")
  func snapshotLoading() {
    let snap = MCPTools.statusSnapshot(status: nil, state: .starting)
    #expect(snap == MCPTools.Snapshot(model: nil, ready: nil, state: "starting"))
  }

  @Test("a model that changed between polls shows the new one")
  func snapshotModelChanged() {
    let before = MCPTools.statusSnapshot(
      status: status(model: "a:Q4", ready: true), state: .running)
    let after = MCPTools.statusSnapshot(
      status: status(model: "b:Q8", ready: false), state: .running)
    #expect(before.model == "a:Q4")
    #expect(after.model == "b:Q8")
    #expect(after.ready == false)
  }

  // #filePath = Tests/SplashControlTests/MCPToolsTests.swift
  private static var repoRoot: URL {
    URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()  // SplashControlTests
      .deletingLastPathComponent()  // Tests
      .deletingLastPathComponent()  // repo root
  }

  private static func source(_ name: String) -> String {
    (try? String(
      contentsOfFile: repoRoot.appendingPathComponent("Sources/SplashControl/\(name)").path,
      encoding: .utf8)) ?? ""
  }

  @Test("the app refreshes the status snapshot from its own poll, not from Settings")
  func appOwnsTheRefresh() {
    let delegate = Self.source("AppDelegate.swift")
    let settings = Self.source("SettingsView.swift")
    #expect(
      delegate.contains("MCPTools.statusSnapshot ="),
      "AppDelegate never writes MCPTools.statusSnapshot: without Settings open, status is stale")
    #expect(
      !settings.contains("statusSnapshot"),
      "SettingsView still owns the snapshot refresh; it belongs at app level")
  }

  @Test("the process state maps onto the snapshot's contract strings")
  func stateMapping() {
    #expect(MCPTools.stateString(.running) == "running")
    #expect(MCPTools.stateString(.starting) == "starting")
    #expect(MCPTools.stateString(.restarting) == "starting")
    #expect(MCPTools.stateString(.stopped) == "stopped")
    #expect(MCPTools.stateString(.failed("boom")) == "stopped")
  }

  @Test("the app starts the listener at launch from the saved flag and stops it when off")
  func appOwnsTheListener() {
    let delegate = Self.source("AppDelegate.swift")
    #expect(
      delegate.contains("MCPController.shared.syncEnabled"),
      "AppDelegate never syncs the listener with the saved mcpEnabled flag")
  }

  // MARK: - The real switch: the whole sequence with every seam recorded.

  @Test("the app writes the load_model facts from its own poll")
  func appOwnsTheFacts() {
    let delegate = Self.source("AppDelegate.swift")
    #expect(
      delegate.contains("MCPTools.loadModelFacts ="),
      "AppDelegate never writes MCPTools.loadModelFacts: the switch would decide on stale facts")
    #expect(
      delegate.contains("AgentSwitchRunner.shared.observe"),
      "the runner never watches the poll's status for the new model coming up")
  }

  @Test("the memory check hops to the main actor, the listener's thread only waits")
  func memoryCheckHopsToMainActor() {
    let delegate = Self.source("AppDelegate.swift")
    // The closure the listener's thread runs, from its first line to the next
    // seam installed after it.
    guard let start = delegate.range(of: "MCPTools.memoryCheck ="),
      let end = delegate.range(of: "MCPTools.switchAction =", range: start.upperBound..<delegate.endIndex)
    else {
      Issue.record("AppDelegate never installs MCPTools.memoryCheck")
      return
    }
    #expect(
      delegate[start.lowerBound..<end.lowerBound].contains("Task { @MainActor"),
      "the memory check reads @MainActor state (stats.latest) on the listener's thread")
  }

  @Test("the memory check answers from the server's plan against the configured budget")
  func memoryFitsCheck() {
    let savedFloor = MCPTools.modelFloorProvider
    defer { MCPTools.modelFloorProvider = savedFloor }
    // No preset for "x": the measured plan is the only floor this check has.
    MCPTools.modelFloorProvider = { _ in nil }
    let json = """
      {"instance": {"model": "x"},
       "memory_plan": {"device": {"physical_memory_bytes": 68719476736},
                       "budget": {"recommended_working_set_bytes": 54760571690,
                                  "minimum_required_bytes": 21474836480}}}
      """
    let status = (try? JSONDecoder().decode(StatusDTO.self, from: Data(json.utf8))) ?? StatusDTO()
    // The plan's floor is 20 GiB: a 36G budget covers it, a 16G one does not.
    #expect(MCPTools.memoryFits(requested: "x", status: status, maxMemory: "36G") == true)
    #expect(MCPTools.memoryFits(requested: "x", status: status, maxMemory: "16G") == false)
    // The check could not run: nil is never a refusal.
    #expect(MCPTools.memoryFits(requested: "x", status: nil, maxMemory: "36G") == nil)
    #expect(MCPTools.memoryFits(requested: "x", status: status, maxMemory: nil) == nil)
  }

  @Test("the memory check reads the requested model's floor, never the serving model's plan")
  func memoryFitsRequestedModel() {
    let saved = MCPTools.modelFloorProvider
    defer { MCPTools.modelFloorProvider = saved }
    // The serving model's plan is tight (20 GiB floor); the requested one is a
    // Qwen4, whose floor is 24 GiB. A 22G budget must be refused: the old code
    // read the serving plan and passed it.
    let json = """
      {"memory_plan": {"device": {"physical_memory_bytes": 68719476736}},
                       "budget": {"recommended_working_set_bytes": 54760571690,
                                  "minimum_required_bytes": 21474836480}}}
      """
    let status = (try? JSONDecoder().decode(StatusDTO.self, from: Data(json.utf8))) ?? StatusDTO()
    MCPTools.modelFloorProvider = { model in
      model.lowercased().contains("qwen4") ? 24 : nil
    }
    #expect(
      MCPTools.memoryFits(requested: "swift-qwen4", status: status, maxMemory: "22G") == false)
    #expect(
      MCPTools.memoryFits(requested: "swift-qwen4", status: status, maxMemory: "36G") == true)
    // No estimate for the requested model: nil, never a claim.
    #expect(
      MCPTools.memoryFits(requested: "dense-27b", status: status, maxMemory: "36G") == nil)
    // "48.5G" is 48.5 GiB, not the digits glued together (485). A 100 GiB
    // floor sits between the two readings, so the outcome flips only when the
    // parser really read 48.5: the glued reading (485 GiB) would allow it.
    MCPTools.modelFloorProvider = { model in
      model.lowercased().contains("qwen4") ? 100 : nil
    }
    #expect(
      MCPTools.memoryFits(requested: "swift-qwen4", status: status, maxMemory: "48.5G") == false)
    #expect(
      MCPTools.memoryFits(requested: "swift-qwen4", status: status, maxMemory: "gibberish") == nil)
  }

  /// The switch under test with every seam recorded: the order of what
  /// happened, never the timing, and never a real server or config write.
  @MainActor
  private final class SwitchRecorder {
    let clock = FakeClock()
    var events: [String] = []
    lazy var banner = MCPBannerModel(now: { [clock] in clock.now })
    lazy var runner: AgentSwitchRunner = {
      let r = AgentSwitchRunner()
      r.banner = banner
      r.serving = { "old:Q4" }
      r.setModel = { [weak self] model in self?.events.append("save:\(model)") }
      r.now = { [clock] in clock.now }
      return r
    }()
  }

  @Test("the allowed switch remembers, saves, shows the banner, completes, and undoes — in order")
  func switchSequence() {
    let rec = SwitchRecorder()
    MCPTools.loadModelFacts = MCPTools.LoadModelFacts(
      installed: ["old:Q4", "new:Q4"], serves: "old:Q4", fits: true)
    defer { MCPTools.loadModelFacts = nil }
    let body = try! JSONSerialization.data(withJSONObject: ["model": "new:Q4"])
    let call = MCPTools.call(
      "load_model", arguments: body,
      switchTo: { model in
        rec.events.append("switch:\(model)")
        rec.runner.start(model: model)
      })
    let payload = ((call["result"] as? [String: Any])?["structuredContent"]) as? [String: Any]
    #expect(payload?["status"] as? String == "accepted")
    #expect(rec.events == ["switch:new:Q4", "save:new:Q4"])
    #expect(rec.runner.running)
    #expect(
      rec.banner.state
        == MCPBannerState(
          from: "old:Q4", to: "new:Q4", agentName: "An agent", elapsed: 0, phase: .switching))

    // A second request while one runs is refused and changes nothing.
    MCPTools.loadModelFacts = MCPTools.LoadModelFacts(
      installed: ["old:Q4", "new:Q4"], serves: "old:Q4", switching: true, fits: true)
    let second = MCPTools.call(
      "load_model", arguments: body, switchTo: { _ in rec.events.append("second") })
    let secondPayload =
      ((second["result"] as? [String: Any])?["structuredContent"]) as? [String: Any]
    #expect(secondPayload?["status"] as? String == "refused")
    #expect(rec.events == ["switch:new:Q4", "save:new:Q4"])

    // The new model serves and ready: the banner shows the result, the flag clears.
    rec.clock.advance(by: 20)
    rec.runner.observe(status: status(model: "new:Q4", ready: true))
    #expect(rec.banner.state?.phase == .ready)
    #expect(rec.banner.state?.elapsed == 20)
    #expect(!rec.runner.running)

    // Undo puts the remembered model back and clears the banner; the flag stays clear.
    rec.runner.undo()
    #expect(rec.events == ["switch:new:Q4", "save:new:Q4", "save:old:Q4"])
    #expect(rec.banner.state == nil)
    #expect(!rec.runner.running)
  }

  @Test("a switch that never comes up fails past the timeout and restores")
  func switchTimeout() {
    let rec = SwitchRecorder()
    rec.runner.start(model: "new:Q4")
    #expect(rec.events == ["save:new:Q4"])
    rec.clock.advance(by: AgentSwitchRunner.timeout + 1)
    rec.runner.observe(status: nil)
    #expect(rec.events == ["save:new:Q4", "save:old:Q4"])
    #expect(rec.banner.state?.phase == .failed)
    #expect(!rec.runner.running)
  }

  @Test("Stop ends the wait, restores, and clears the banner")
  func switchStop() {
    let rec = SwitchRecorder()
    rec.runner.start(model: "new:Q4")
    rec.runner.stop()
    #expect(rec.events == ["save:new:Q4", "save:old:Q4"])
    #expect(rec.banner.state == nil)
    #expect(!rec.runner.running)
  }

  @Test("a hand pick during the switch ends it without a restore, and the banner goes")
  func switchUserPickDuringSwitch() {
    let rec = SwitchRecorder()
    rec.runner.configured = { "user:Q8" }
    rec.runner.start(model: "new:Q4")
    // The user picked another model by hand: the configured model is no longer
    // the requested one, so the runner ends — no restore over the pick.
    rec.runner.observe(status: status(model: "old:Q4", ready: true))
    #expect(!rec.runner.running)
    #expect(rec.events == ["save:new:Q4"])
    #expect(rec.banner.state == nil)
    // The timeout must not resurrect the restore either.
    rec.clock.advance(by: AgentSwitchRunner.timeout + 1)
    rec.runner.observe(status: nil)
    #expect(rec.events == ["save:new:Q4"])
  }

  @Test("a hand pick after ready makes Undo a no-op on the model")
  func switchUserPickAfterReady() {
    let rec = SwitchRecorder()
    rec.runner.start(model: "new:Q4")
    rec.runner.observe(status: status(model: "new:Q4", ready: true))
    #expect(rec.banner.state?.phase == .ready)
    // The user picked another model after the switch completed: Undo must not
    // put the old model back over the pick.
    rec.runner.configured = { "user:Q8" }
    rec.runner.undo()
    #expect(rec.events == ["save:new:Q4"])
    #expect(rec.banner.state == nil)
  }

  @Test("a stopped server refuses load_model and changes nothing")
  func loadModelServerStopped() {
    let result = loadModel([
      "model": "qwen3.8-flash:Q4",
      "installed": ["qwen3.8-flash:Q4"],
      "serves": nil,
      "traffic": 0,
    ])
    let (json, payload) = text(result)
    #expect(result["isError"] as? Bool == true)
    #expect(payload?["status"] as? String == "refused")
    #expect(json.localizedCaseInsensitiveContains("not running") == true)
  }

  /// Posts a JSON-RPC ping and returns the HTTP status; the key tests are
  /// four separate requests, one per claim.
  private func ping(_ port: Int, bearer: String? = nil) -> Int {
    post(
      to: port,
      authorization: bearer.map { "Bearer \($0)" },
      body: Data(#"{"jsonrpc":"2.0","id":4,"method":"ping"}"#.utf8)
    ).status
  }

  @Test("on without a key the endpoint answers 200")
  func keyOnNoKey() throws {
    let controller = MCPController(port: 0)
    defer { controller.stop() }
    var cfg = SplashConfig()
    cfg.mcpEnabled = true
    controller.syncEnabled(config: cfg)
    let port = try #require(controller.boundPort, "the flag is on but nothing listens")
    #expect(ping(port) == 200, "on without a key must answer 200")
  }

  @Test("a key set while on: 401 without it, 200 with it")
  func keySetWhileOn() throws {
    let controller = MCPController(port: 0)
    defer { controller.stop() }
    var cfg = SplashConfig()
    cfg.mcpEnabled = true
    cfg.apiKey = "k1"
    controller.syncEnabled(config: cfg)
    let port = try #require(controller.boundPort, "the flag is on but nothing listens")
    #expect(ping(port) == 401, "the set key did not reach the listener")
    #expect(ping(port, bearer: "k1") == 200, "the right key was refused after the rebind")
  }

  @Test("a changed key: the old one now gets 401")
  func keyChanged() throws {
    let controller = MCPController(port: 0)
    defer { controller.stop() }
    var cfg = SplashConfig()
    cfg.mcpEnabled = true
    cfg.apiKey = "k1"
    controller.syncEnabled(config: cfg)
    _ = try #require(controller.boundPort, "the flag is on but nothing listens")
    cfg.apiKey = "k2"
    controller.syncEnabled(config: cfg)
    // The rebind took a new ephemeral port; talk to the listener that runs now.
    let port = try #require(controller.boundPort, "the rebind did not bind")
    #expect(ping(port, bearer: "k1") == 401, "the old key still works")
    #expect(ping(port, bearer: "k2") == 200, "the new key was refused")
  }

  @Test("an unrelated config change does not rebind the listener")
  func unrelatedChangeNoRebind() throws {
    let controller = MCPController(port: 0)
    defer { controller.stop() }
    var cfg = SplashConfig()
    cfg.mcpEnabled = true
    cfg.apiKey = "k1"
    controller.syncEnabled(config: cfg)
    let port = try #require(controller.boundPort, "the flag is on but nothing listens")

    // No rebind: the same listener keeps its port (an ephemeral rebind would
    // have closed it and taken a new one), keeps answering, and the held key
    // still authenticates.
    cfg.theme = "dark"
    controller.syncEnabled(config: cfg)
    #expect(controller.boundPort == port, "an unrelated change closed and reopened the port")
    #expect(portOpen(port), "the listener died on an unrelated change")
    #expect(ping(port, bearer: "k1") == 200)
  }

  @Test("a failed bind retries on a later sync, and does not log every try")
  func failedBindRetries() throws {
    // Take an ephemeral port ourselves so the controller's bind fails.
    let blocker = socket(AF_INET, SOCK_STREAM, 0)
    defer { close(blocker) }
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = 0
    address.sin_addr = in_addr(s_addr: UInt32(0x7F00_0001).bigEndian)
    let bound = withUnsafeBytes(of: &address) {
      bind(
        blocker, $0.bindMemory(to: sockaddr.self).baseAddress,
        socklen_t(MemoryLayout<sockaddr_in>.size))
    }
    precondition(bound == 0, "could not take a port for the blocker")
    var taken = sockaddr_in()
    var len = socklen_t(MemoryLayout<sockaddr_in>.size)
    precondition(
      withUnsafeMutablePointer(to: &taken) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          getsockname(blocker, $0, &len)
        }
      } == 0)
    let busyPort = Int(UInt16(bigEndian: taken.sin_port))

    let controller = MCPController(port: busyPort)
    defer { controller.stop() }
    var cfg = SplashConfig()
    cfg.mcpEnabled = true
    controller.syncEnabled(config: cfg)
    #expect(controller.boundPort == nil, "the bind should have failed on the taken port")

    // The blocker goes away: the next sync tries again and binds.
    close(blocker)
    controller.syncEnabled(config: cfg)
    #expect(controller.boundPort != nil, "a failed bind was never retried")
  }

  @Test("syncEnabled listens while the flag is on and stops when it goes off")
  func syncEnabledFollowsTheFlag() throws {
    let controller = MCPController(port: 0)
    defer { controller.stop() }
    var cfg = SplashConfig()
    cfg.mcpEnabled = true

    controller.syncEnabled(config: cfg)
    let port = try #require(controller.boundPort, "the flag is on but nothing listens")
    #expect(controller.boundPort == port)

    // The same flag again changes nothing: no pointless rebind.
    controller.syncEnabled(config: cfg)
    #expect(controller.boundPort == port)

    cfg.mcpEnabled = false
    controller.syncEnabled(config: cfg)
    #expect(controller.boundPort == nil, "the flag went off but the listener survived")

    // And back on binds again.
    cfg.mcpEnabled = true
    controller.syncEnabled(config: cfg)
    #expect(controller.boundPort != nil)
  }

  @Test("the shared snapshot and facts are lock-protected, not plain statics")
  func sharedStateIsLocked() {
    let tools = Self.source("MCPTools.swift")
    #expect(tools.contains("NSLock"), "MCPTools has no lock over its shared state")
    for name in ["statusSnapshot", "loadModelFacts"] {
      #expect(
        tools.contains("static var \(name):"),
        "\(name) is still a plain static var: written on the main thread, read on the listener's thread"
      )
    }
  }

  @Test("the listener's read path survives concurrent writes to the shared state")
  func concurrentAccessIsSafe() {
    MCPTools.statusSnapshot = MCPTools.Snapshot(model: "m", ready: true, state: "running")
    MCPTools.loadModelFacts = MCPTools.LoadModelFacts(installed: ["a"], serves: "b")
    defer {
      MCPTools.statusSnapshot = nil
      MCPTools.loadModelFacts = nil
    }
    // The listener's thread reads through `call` while the main thread writes:
    // with the lock in place this is safe by construction; without it the test
    // at least proves the read path never crashes or tears under load.
    let group = DispatchGroup()
    let readers = (0..<3).map { _ in
      Thread {
        group.enter()
        for _ in 0..<20_000 {
          let result = MCPTools.call("status", arguments: nil)
          let state =
            ((result["result"] as? [String: Any])?["structuredContent"] as? [String: Any])?["state"]
          #expect(state is String, "the status answer tore under concurrent writes")
        }
        group.leave()
      }
    }
    readers.forEach { $0.start() }
    for i in 0..<20_000 {
      MCPTools.statusSnapshot = MCPTools.Snapshot(
        model: "m\(i)", ready: i % 2 == 0, state: "running")
    }
    group.wait()
  }

  // MARK: - A real MCP client, end to end.

  /// The SDK lives in the npx cache on this machine; when it or node is
  /// absent the test skips with the reason below instead of failing: a test
  /// must not depend on what happens to be installed.
  nonisolated private static func sdkRoot() -> String? {
    let home = FileManager.default.homeDirectoryForCurrentUser
    let cache = home.appendingPathComponent(".npm/_npx")
    guard
      let entries = try? FileManager.default.contentsOfDirectory(
        at: cache, includingPropertiesForKeys: nil)
    else { return nil }
    for entry in entries {
      let candidate = entry.appendingPathComponent(
        "node_modules/@modelcontextprotocol/sdk/dist/cjs/client/index.js")
      if FileManager.default.fileExists(atPath: candidate.path) {
        return entry.appendingPathComponent("node_modules/@modelcontextprotocol/sdk").path
      }
    }
    return nil
  }

  /// The node binary and the SDK this machine happens to have; both are the
  /// skip condition of `realClient`, never a silent pass.
  nonisolated private static func nodeBinary() -> String? {
    let nvm = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".nvm/versions/node")
    let nvmNodes: [String] =
      ((try? FileManager.default.contentsOfDirectory(at: nvm, includingPropertiesForKeys: nil))
      ?? [])
      .map { $0.appendingPathComponent("bin/node").path }
    let candidates = ["/usr/local/bin/node", "/opt/homebrew/bin/node", "/usr/bin/node"] + nvmNodes
    return candidates.first { FileManager.default.fileExists(atPath: $0) }
  }

  @Test(
    "a real MCP client completes initialize, tools/list and one call of each tool",
    .enabled(
      if: Self.nodeBinary() != nil && Self.sdkRoot() != nil,
      "needs a node binary and the @modelcontextprotocol/sdk in the npx cache")
  )
  func realClient() throws {
    let node = try #require(Self.nodeBinary())
    let sdk = try #require(Self.sdkRoot())

    // The seams the three tools read: a known model list, and facts as they
    // make `probe:Q4` installable, not serving and idle, so its load is allowed.
    let models = MCPTools.modelListProvider
    let facts = MCPTools.loadModelFacts
    MCPTools.modelListProvider = { ["probe:Q4"] }
    MCPTools.loadModelFacts = MCPTools.LoadModelFacts(
      installed: ["probe:Q4"], serves: "other:Q4")
    MCPTools.statusSnapshot = MCPTools.Snapshot(model: "other:Q4", ready: true, state: "running")
    defer {
      MCPTools.modelListProvider = models
      MCPTools.loadModelFacts = facts
      MCPTools.statusSnapshot = nil
    }

    try withServer { port in
      let script = """
        const req = require;
        const { Client } = req(process.argv[2] + '/dist/cjs/client/index.js');
        const { StreamableHTTPClientTransport } =
          req(process.argv[2] + '/dist/cjs/client/streamableHttp.js');
        const client = new Client({ name: 'probe', version: '0.0.0' }, { capabilities: {} });
        const transport = new StreamableHTTPClientTransport(
          new URL('http://127.0.0.1:' + process.argv[3] + '/mcp'));
        (async () => {
          await client.connect(transport);   // initialize + notifications/initialized
          const tools = await client.listTools();
          const out = { version: client.getServerVersion()?.name ?? '', tools: tools.tools.length, calls: {} };
          for (const [name, args] of [['status', {}], ['list_models', {}], ['load_model', { model: 'probe:Q4' }]]) {
            const res = await client.callTool({ name, arguments: args });
            out.calls[name] = res.isError ? 'error' : 'ok';
          }
          console.log(JSON.stringify(out));
          await client.close();
        })().catch((error) => { console.error(String(error)); process.exit(1); });
        """
      let file = FileManager.default.temporaryDirectory
        .appendingPathComponent("mcp-client-probe-\(UUID().uuidString).cjs")
      try script.write(to: file, atomically: true, encoding: .utf8)
      defer { try? FileManager.default.removeItem(at: file) }

      let process = Process()
      process.executableURL = URL(fileURLWithPath: node)
      process.arguments = [file.path, sdk, String(port)]
      let out = Pipe()
      process.standardOutput = out
      process.standardError = out
      try process.run()
      // A hung client must fail the gate after ~20 s, never block it. The
      // wait runs on its own thread so the timeout can kill the client.
      let done = DispatchSemaphore(value: 0)
      Thread {
        process.waitUntilExit()
        done.signal()
      }.start()
      if done.wait(timeout: .now() + 20) == .timedOut {
        process.terminate()
        Issue.record(
          "the real client hung past 20 s: \(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))"
        )
        return
      }
      let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      #expect(process.terminationStatus == 0, "the client failed: \(text)")
      #expect(text.contains("\"version\":\"SplashControl\""))
      #expect(text.contains("\"tools\":3"))
      #expect(text.contains("\"status\":\"ok\""), "the status call failed: \(text)")
      #expect(text.contains("\"list_models\":\"ok\""), "the list_models call failed: \(text)")
      #expect(text.contains("\"load_model\":\"ok\""), "the load_model call failed: \(text)")
    }
  }
}
