import Foundation

/// Whether one MCP request may be served, and which tool it names.
///
/// The order of the cases is the order of the gate: a wrong path hears
/// `.notFound` before the Origin, the Origin before the key, the key before
/// the body and the body before the method.
public enum MCPDecision: Equatable, Sendable {
  /// The path is not `/mcp`.
  case notFound
  /// The Origin header names something else: a web page, not a local client.
  case badOrigin
  /// The configured key is set and the bearer token does not match it.
  case unauthorized
  /// A `notifications/` method with no `id`: the transport answers it with HTTP 202 and an empty body.
  case notification
  /// The body is not a JSON-RPC 2.0 request object.
  case malformed
  /// Serve it. `toolName` and `arguments` carry the params of `tools/call`
  /// only; the other two known methods carry no params.
  case allowed(toolName: String?, arguments: Data?)
  /// A JSON-RPC 2.0 request, but a method this endpoint does not know.
  case unknownMethod
}

public enum MCPRequest {
  /// The methods this endpoint answers; every other one is `.unknownMethod`.
  /// `ping` is answered too, here because it carries no params either way.
  private static let knownMethods: Set<String> = ["initialize", "ping", "tools/list", "tools/call"]

  /// - Parameters:
  ///   - path: the request's URL path; only `/mcp` is served.
  ///   - origin: the `Origin` header, nil when the request carries none at all.
  ///   - authorization: the `Authorization` header, nil when absent.
  ///   - apiKey: the one key from the app's config; empty means no key is needed.
  ///   - port: the port we listen on, the only Origin that passes with a key or not.
  ///   - body: the raw request body.
  ///
  /// The Origin check runs in every case, key or not: it is what stops a web
  /// page. Only a missing Origin (a CLI or an agent) or one of the two
  /// loopback Origins on our port passes. The key is never logged or echoed.
  public static func authorize(
    path: String,
    origin: String?,
    authorization: String?,
    apiKey: String,
    port: Int,
    body: Data
  ) -> MCPDecision {
    guard path == "/mcp" else { return .notFound }

    if let origin {
      let loopback = ["http://127.0.0.1:\(port)", "http://localhost:\(port)"]
      guard loopback.contains(origin) else { return .badOrigin }
    }

    if !apiKey.isEmpty {
      guard authorization == "Bearer \(apiKey)" else { return .unauthorized }
    }

    guard
      let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
      root["jsonrpc"] as? String == "2.0",
      let method = root["method"] as? String
    else { return .malformed }

    // Only a request with an `id` is a request; without one a `notifications/`
    // method is the sole other shape that counts.
    if root["id"] == nil {
      return method.hasPrefix("notifications/") ? .notification : .malformed
    }

    guard knownMethods.contains(method) else { return .unknownMethod }

    guard method == "tools/call", let params = root["params"] as? [String: Any] else {
      return .allowed(toolName: nil, arguments: nil)
    }
    let arguments = (params["arguments"] as? [String: Any]).flatMap {
      try? JSONSerialization.data(withJSONObject: $0)
    }
    return .allowed(toolName: params["name"] as? String, arguments: arguments)
  }
}
