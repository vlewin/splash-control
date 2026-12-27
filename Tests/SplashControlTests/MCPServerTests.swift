import Darwin
import Foundation
import Testing

@testable import SplashControl

/// The built-in MCP listener: it answers POST `/mcp` with the decision the kit
/// already makes and refuses everything else. Every test starts the listener
/// on an ephemeral port and talks to it over a real socket; the last test
/// drives it with a real MCP client (the `@modelcontextprotocol/sdk` Client
/// over streamable HTTP), which completes `initialize`,
/// `notifications/initialized` and `tools/list`.
@Suite("MCPServer")
struct MCPServerTests {
  // MARK: - A raw HTTP request over a real socket.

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

  // MARK: - The answers.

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
      #expect(tools.compactMap { $0["name"] as? String }.sorted()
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

  // MARK: - The three shapes of a tools/call answer, on the full HTTP reply.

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

  // MARK: - A real MCP client.

  /// The SDK lives in the npx cache on this machine; when it or node is
  /// absent the test skips with the reason below instead of failing: a test
  /// must not depend on what happens to be installed.
  private static func sdkRoot() -> String? {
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
  private static func nodeBinary() -> String? {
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
    "a real MCP client completes initialize, initialized and tools/list",
    .enabled(
      if: Self.nodeBinary() != nil && Self.sdkRoot() != nil,
      "needs a node binary and the @modelcontextprotocol/sdk in the npx cache")
  )
  func realClient() throws {
    let node = try #require(Self.nodeBinary())
    let sdk = try #require(Self.sdkRoot())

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
          console.log(JSON.stringify({
            version: client.getServerVersion()?.name ?? '',
            tools: tools.tools.length,
          }));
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
      process.waitUntilExit()
      let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      #expect(process.terminationStatus == 0, "the client failed: \(text)")
      #expect(text.contains("\"version\":\"SplashControl\""))
      #expect(text.contains("\"tools\":3"))
    }
  }
}
