import Foundation
import Testing

@testable import SplashControlKit

/// The gate of the built-in MCP endpoint: one decision per request, nothing else.
@Suite("mcp request gate")
struct MCPRequestTests {
  private let port = 9001

  private func body(
    _ jsonrpc: String? = "2.0", id: Any? = 1, method: String = "tools/list",
    params: [String: Any]? = nil
  ) -> Data {
    var object: [String: Any] = ["id": id ?? 1, "method": method]
    if let jsonrpc { object["jsonrpc"] = jsonrpc }
    if let params { object["params"] = params }
    return try! JSONSerialization.data(withJSONObject: object)
  }

  private func authorize(
    path: String = "/mcp", origin: String? = nil, authorization: String? = nil,
    apiKey: String = "", body: Data? = nil
  ) -> MCPDecision {
    MCPRequest.authorize(
      path: path, origin: origin, authorization: authorization, apiKey: apiKey, port: port,
      body: body ?? self.body())
  }

  // 1. Path.

  @Test("any path that is not /mcp is not found")
  func path() {
    #expect(authorize(path: "/") == .notFound)
    #expect(authorize(path: "/mcp/") == .notFound)
  }

  // 2. Origin, in every case, even without a key.

  @Test("a browser Origin is refused")
  func badOrigin() {
    #expect(authorize(origin: "https://evil.example") == .badOrigin)
    #expect(authorize(origin: "http://127.0.0.1:9002") == .badOrigin)
    // The Origin check runs even with a key set: it is what stops a web page.
    #expect(
      authorize(origin: "https://evil.example", authorization: "Bearer k", apiKey: "k")
        == .badOrigin
    )
  }

  @Test("no Origin at all passes, it is a CLI or an agent")
  func noOrigin() {
    #expect(authorize() == .allowed(toolName: nil, arguments: nil))
  }

  @Test("the two loopback Origins on our port pass")
  func loopbackOrigins() {
    #expect(
      authorize(origin: "http://127.0.0.1:9001") == .allowed(toolName: nil, arguments: nil))
    #expect(
      authorize(origin: "http://localhost:9001") == .allowed(toolName: nil, arguments: nil))
  }

  // 3. The key.

  @Test("an empty key means no key is needed")
  func emptyKey() {
    #expect(
      authorize() == .allowed(toolName: nil, arguments: nil))
    #expect(
      authorize(authorization: "Bearer anything") == .allowed(toolName: nil, arguments: nil))
  }

  @Test("a set key needs the same bearer token")
  func setKey() {
    #expect(
      authorize(authorization: "Bearer k", apiKey: "k") == .allowed(toolName: nil, arguments: nil))
    #expect(authorize(apiKey: "k") == .unauthorized)
    #expect(authorize(authorization: "Bearer other", apiKey: "k") == .unauthorized)
    #expect(authorize(authorization: "k", apiKey: "k") == .unauthorized)
  }

  // 4. The body.

  @Test("a body that is not a JSON object is malformed")
  func notAnObject() {
    #expect(authorize(body: Data("nope".utf8)) == .malformed)
    #expect(authorize(body: try! JSONSerialization.data(withJSONObject: [1, 2])) == .malformed)
  }

  @Test("jsonrpc must be 2.0")
  func jsonrpc() {
    #expect(authorize(body: body("1.0")) == .malformed)
    #expect(authorize(body: body(nil)) == .malformed)
  }

  @Test("id and method must both be there")
  func fields() {
    var noId: [String: Any] = ["jsonrpc": "2.0", "method": "tools/list"]
    #expect(
      authorize(body: try! JSONSerialization.data(withJSONObject: noId)) == .malformed)
    var noMethod: [String: Any] = ["jsonrpc": "2.0", "id": 1]
    #expect(
      authorize(body: try! JSONSerialization.data(withJSONObject: noMethod)) == .malformed)
  }

  // 4b. Notifications and ping.

  @Test("a notifications/ method without an id is a notification")
  func notification() {
    var object: [String: Any] = ["jsonrpc": "2.0", "method": "notifications/initialized"]
    #expect(
      authorize(body: try! JSONSerialization.data(withJSONObject: object)) == .notification)
    // A notification is only a notification with a valid jsonrpc version: without it, malformed.
    object = ["method": "notifications/initialized"]
    #expect(
      authorize(body: try! JSONSerialization.data(withJSONObject: object)) == .malformed)
  }

  @Test("ping with an id is allowed")
  func ping() {
    #expect(
      authorize(body: body(method: "ping")) == .allowed(toolName: nil, arguments: nil))
    // A ping without an id is no request at all.
    var noId: [String: Any] = ["jsonrpc": "2.0", "method": "ping"]
    #expect(
      authorize(body: try! JSONSerialization.data(withJSONObject: noId)) == .malformed)
  }

  // 5. The three known methods.

  @Test("initialize and tools/list are allowed and carry no params")
  func knownMethods() {
    #expect(authorize(body: body(method: "initialize")) == .allowed(toolName: nil, arguments: nil))
    #expect(authorize(body: body(method: "tools/list")) == .allowed(toolName: nil, arguments: nil))
  }

  @Test("tools/call is allowed with the name of the tool it calls")
  func toolCall() {
    let decision = authorize(
      body: body(method: "tools/call", params: ["name": "load_model", "arguments": ["id": "m"]]))
    guard case .allowed(let tool, let arguments) = decision else {
      Issue.record("expected .allowed, got \(decision)")
      return
    }
    #expect(tool == "load_model")
    let data = try! JSONSerialization.data(withJSONObject: ["id": "m"])
    #expect(arguments == data)
  }

  @Test("tools/call works without params at all")
  func toolCallNoParams() {
    #expect(authorize(body: body(method: "tools/call")) == .allowed(toolName: nil, arguments: nil))
  }

  // 6. Everything else.

  @Test("any other method is unknown")
  func unknownMethod() {
    #expect(authorize(body: body(method: "resources/list")) == .unknownMethod)
  }

  // The order: path first, then Origin, then key, then body, then method.

  @Test("the refusals answer in the order of the gate")
  func order() {
    // A bad path is refused before a bad Origin is even looked at.
    #expect(authorize(path: "/", origin: "https://evil.example") == .notFound)
    // A bad Origin is refused before the key is checked.
    #expect(authorize(origin: "https://evil.example", apiKey: "k") == .badOrigin)
    // A missing key is refused before a malformed body.
    #expect(authorize(apiKey: "k", body: Data("nope".utf8)) == .unauthorized)
    // A malformed body is refused once the key is right.
    #expect(
      authorize(authorization: "Bearer k", apiKey: "k", body: Data("nope".utf8)) == .malformed)
  }
}
