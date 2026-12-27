import Foundation
import SplashControlKit

/// The two tools the built-in MCP endpoint serves, and the controller behind
/// the Settings > App switch. `status` reads a snapshot the app keeps on the
/// main thread (`statusSnapshot`), so the listener's thread never touches the
/// models; `list_models` lists the installed ids only — nothing is ever
/// downloaded, deleted or changed.
enum MCPTools {
  /// What `status` reported the last time the app looked: the serving model,
  /// the ready flag and the process state as a contract string.
  struct Snapshot {
    var model: String?
    var ready: Bool?
    var state: String = "stopped"
  }

  /// The latest snapshot, kept on the main thread by the app; nil reads as
  /// "nothing heard from the server yet".
  static var statusSnapshot: Snapshot?

  /// The status answer; overridable in tests. No snapshot means nulls, never
  /// a failure.
  static var statusProvider: () -> [String: Any]? = {
    guard let s = statusSnapshot else {
      return ["serving": NSNull(), "ready": NSNull(), "state": "stopped"]
    }
    return statusResult(model: s.model, ready: s.ready, state: s.state)
  }

  /// The `status` result: the serving model and the ready flag, each null when
  /// unknown, and the state as "running" · "stopped" · "starting".
  static func statusResult(model: String?, ready: Bool?, state: String) -> [String: Any] {
    [
      "serving": model.map { $0 as Any } ?? NSNull(),
      "ready": ready.map { $0 as Any } ?? NSNull(),
      "state": state,
    ]
  }

  /// The `tools/list` answer: the two tools and their schemas.
  static func toolsList() -> [String: Any] {
    let emptySchema: [String: Any] = ["type": "object", "properties": [String: Any]()]
    return [
      "tools": [
        [
          "name": "status",
          "description": "The Splash Control server status: serving model, ready flag, state.",
          "inputSchema": emptySchema,
        ],
        [
          "name": "list_models",
          "description": "The model ids installed on this machine.",
          "inputSchema": emptySchema,
        ],
      ]
    ]
  }

  /// One `tools/call`. A known tool answers with its result; anything else is
  /// the JSON-RPC "invalid params" error the listener wraps.
  static func call(_ toolName: String, arguments: Data?) -> [String: Any] {
    switch toolName {
    case "status":
      return ["result": statusProvider() ?? [:]]
    case "list_models":
      return ["result": ["models": ModelCatalog.installed()]]
    default:
      return ["error": ["code": -32602, "message": "Unknown tool: \(toolName)"]]
    }
  }
}

/// The listener's owner: the Settings > App switch starts it and stops it.
/// One instance per app; tests build their own on an ephemeral port.
@MainActor
final class MCPController {
  static let shared = MCPController()

  /// The port the app listens on; tests inject 0 for an ephemeral one.
  private let port: Int
  private var server: MCPServer?

  init(port: Int = 9001) {
    self.port = port
  }

  /// The port the listener bound, nil while it is stopped.
  var boundPort: Int? {
    guard let server, server.boundPort > 0 else { return nil }
    return server.boundPort
  }

  /// Drives the switch: on binds the listener with the config's key, off
  /// closes it. A bind failure leaves nothing listening.
  func setEnabled(_ enabled: Bool, config: SplashConfig) {
    stop()  // A re-toggle also rebinds with the current key.
    guard enabled else { return }
    let server = MCPServer(
      port: port, apiKey: (config.apiKey ?? "").trimmingCharacters(in: .whitespaces))
    do {
      try server.start()
      self.server = server
    } catch {
      self.server = nil
      SplashLog.shared.log("MCP listener failed to start: \(error)")
    }
  }

  func stop() {
    server?.stop()
    server = nil
  }
}
