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
  struct Snapshot: Equatable {
    var model: String?
    var ready: Bool?
    var state: String = "stopped"
  }

  /// The snapshot for one poll, from that poll's own status only — never from
  /// a stored value the app keeps for other views. No status (server down,
  /// not started) means no model and no ready flag, whatever the process
  /// state is; the state comes from the process.
  static func statusSnapshot(status: StatusDTO?, state: SplashProcess.State) -> Snapshot {
    Snapshot(
      model: status?.instance?.model,
      ready: status?.ready,
      state: stateString(state)
    )
  }

  /// The latest snapshot, kept on the main thread by the app; nil reads as
  /// "nothing heard from the server yet". Lock-protected: the app writes it
  /// on the main thread while the listener's thread reads it.
  private static var _statusSnapshot: Snapshot?
  private static let lock = NSLock()

  static var statusSnapshot: Snapshot? {
    get {
      lock.lock()
      defer { lock.unlock() }
      return _statusSnapshot
    }
    set {
      lock.lock()
      defer { lock.unlock() }
      _statusSnapshot = newValue
    }
  }

  /// The state the app's own switch logic feeds `load_model`, written from
  /// the poll that just ran. `fits` is the memory check's answer, nil when
  /// the check could not run — "the check could not run" is not a refusal.
  struct LoadModelFacts: Equatable {
    var installed: [String] = []
    var serves: String?
    var activeRequests: Int = 0
    var switching: Bool = false
    var fits: Bool?
  }

  /// The latest facts, kept on the main thread by the app; nil reads as
  /// "nothing installed, nothing serving, nothing running". Lock-protected
  /// like `statusSnapshot`.
  private static var _loadModelFacts: LoadModelFacts?

  static var loadModelFacts: LoadModelFacts? {
    get {
      lock.lock()
      defer { lock.unlock() }
      return _loadModelFacts
    }
    set {
      lock.lock()
      defer { lock.unlock() }
      _loadModelFacts = newValue
    }
  }

  /// The installed ids the `list_models` and `load_model` answers read; a
  /// seam tests override so a refusal can be proved against a known list.
  static var modelListProvider: () -> [String] = { ModelCatalog.installed() }

  /// The estimated memory floor (GiB) of one model, the same source the
  /// budget bar's "est." case reads: the preset table for its family. nil
  /// when the family has no preset — an estimate that does not exist is
  /// never a claim. Tests override it like `modelListProvider`.
  static var modelFloorProvider: ((String) -> Double?)? = { model in
    let presets = ModelPreset.presets(
      for: {
        var c = SplashConfig()
        c.model = model
        return c
      }())
    guard !presets.isEmpty else { return nil }
    return presets.values.map { Double($0.minMaxMemoryGiB) }.min()
  }

  /// The app's per-request memory check, installed at launch: the fit answer
  /// for the model THIS call names, from the latest poll's status. The listener's
  /// thread runs it, so the installed closure hops to the main actor inside.
  /// nil means the check could not run, and no claim stands in for it — the
  /// poll-time `fits` answers for the configured model, never for a request
  /// that names another one.
  static var memoryCheck: ((String) -> Bool?)?

  /// The app's real switch, installed at launch; the listener's thread reads
  /// it and the app hops to the main actor. Tests inject their own `switchTo`
  /// and never touch this. Lock-protected like the other shared seams.
  private static var _switchAction: ((String) -> Void)?

  static var switchAction: ((String) -> Void)? {
    get {
      lock.lock()
      defer { lock.unlock() }
      return _switchAction
    }
    set {
      lock.lock()
      defer { lock.unlock() }
      _switchAction = newValue
    }
  }

  /// The memory check for `load_model`: the REQUESTED model's own floor —
  /// the server's measured plan while it serves that model, otherwise the
  /// preset-table estimate — against the configured `--max-memory` budget.
  /// The serving model's plan never answers for another model. nil when the
  /// check could not run (no estimate for the requested model, no usable
  /// budget) — nil is never a refusal.
  static func memoryFits(requested: String, status: StatusDTO?, maxMemory: String?) -> Bool? {
    let floor: Double?
    if status?.instance?.model == requested, let plan = status?.memoryPlan,
      let measured = MemoryBudget.measured(plan)
    {
      floor = measured.modelFloorGiB
    } else {
      floor = modelFloorProvider?(requested)
    }
    guard let floor, floor > 0, let budget = budgetGiB(maxMemory), budget > 0 else { return nil }
    return budget >= floor
  }

  /// The configured budget in GiB, in the config's own vocabulary: a number
  /// with an optional `G` ("48.5G" is 48.5, never the digits glued together).
  /// nil for anything else, including "auto" and a bare number (not GiB).
  static func budgetGiB(_ raw: String?) -> Double? {
    guard let raw else { return nil }
    let lower = raw.trimmingCharacters(in: .whitespaces).lowercased()
    guard lower.hasSuffix("g") else { return nil }
    guard let n = Double(lower.dropLast()), n > 0 else { return nil }
    return n
  }

  /// The snapshot's state string for a process state: the contract is
  /// "running" · "starting" · "stopped"; anything else reads as stopped.
  static func stateString(_ state: SplashProcess.State) -> String {
    switch state {
    case .running: return "running"
    case .starting, .restarting: return "starting"
    default: return "stopped"
    }
  }

  /// The `status` answer; overridable in tests. No snapshot means nulls, never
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
        [
          "name": "load_model",
          "description":
            "Ask the tray to switch the server to an installed model. Answers whether the switch may start; it never changes anything itself.",
          "inputSchema": [
            "type": "object",
            "properties": [
              "model": [
                "type": "string",
                "description": "The model id to serve, as list_models reports it.",
              ]
            ],
            "required": ["model"],
          ],
        ],
      ]
    ]
  }

  /// One `tools/call`. A known tool answers with its `result`; anything else
  /// is the JSON-RPC "invalid params" error the listener wraps.
  static func call(
    _ toolName: String, arguments: Data?,
    switchTo: (String) -> Void = { MCPTools.switchAction?($0) }
  ) -> [String: Any] {
    switch toolName {
    case "status":
      // In spec 2025-11-25 a tools/call result carries the `content` array
      // at the top; the JSON object goes into `structuredContent`.
      let payload = statusProvider() ?? [:]
      return [
        "result": [
          "content": textContent("status", payload),
          "structuredContent": payload,
        ]
      ]
    case "list_models":
      let payload = ["models": modelListProvider()]
      return [
        "result": [
          "content": textContent("list_models", payload),
          "structuredContent": payload,
        ]
      ]
    case "load_model":
      return loadModelResult(arguments: arguments, switchTo: switchTo)
    default:
      return ["error": ["code": -32602, "message": "Unknown tool: \(toolName)"]]
    }
  }

  /// One `content` entry: the payload as readable text a person can read.
  private static func textResult(_ title: String, _ payload: [String: Any]) -> [String: Any] {
    let json =
      (try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]))
      .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    return ["type": "text", "text": "\(title):\n\(json)"]
  }

  /// A `content` array with the one text entry `textResult` builds.
  private static func textContent(_ title: String, _ payload: [String: Any]) -> [[String: Any]] {
    [textResult(title, payload)]
  }

  /// The `load_model` answer. The switch is the injected `switchTo`, called
  /// exactly once with the model id only on the allowed path; this itself
  /// never restarts, downloads, deletes or writes anything. A refusal is a
  /// tool failure: the result carries `isError: true` with the reason.
  static func loadModelResult(
    arguments: Data?, switchTo: (String) -> Void = { _ in }
  ) -> [String: Any] {
    struct Answer: Encodable {
      let status: String
      let requested: String?
      let reason: String
    }
    let requested =
      (try? JSONSerialization.jsonObject(with: arguments ?? Data()))
      as? [String:
      Any]
    let answer: Answer
    var isError = false
    if let model = requested?["model"] as? String, !model.isEmpty {
      let facts = loadModelFacts ?? LoadModelFacts()
      // The check answers for the model THIS call names, or not at all: the
      // poll-time `fits` was computed against the configured model and is no
      // claim about this request. The listener's thread waits for it on the
      // main actor, which owns the status and the budget it reads.
      let fits = memoryCheck?(model)
      // An agent never starts a stopped server: with nothing serving there is
      // no switch to make, and the config sink would not restart anything
      // anyway — the request is refused and nothing is saved.
      if facts.serves == nil {
        answer = Answer(
          status: "refused", requested: model,
          reason:
            "The Splash server is not running, so the request is refused: an agent does not start a stopped server. Start it in the tray first."
        )
        isError = true
      } else {
        switch AgentSwitch.decide(
          requested: model, installed: facts.installed, serves: facts.serves,
          fits: fits, activeRequests: facts.activeRequests,
          switching: facts
            .switching
        ) {
        case .notInstalled:
          answer = Answer(
            status: "refused", requested: model,
            reason:
              "\(model) is not installed on this machine. List what is with the list_models tool."
          )
          isError = true
        case .alreadyLoaded:
          answer = Answer(
            status: "refused", requested: model,
            reason: "\(model) is already serving. Nothing to switch to."
          )
          isError = true
        case .noRoom:
          answer = Answer(
            status: "refused", requested: model,
            reason:
              "\(model) does not fit in memory right now. Free memory or pick a smaller model."
          )
          isError = true
        case .switching:
          answer = Answer(
            status: "refused", requested: model,
            reason: "A model switch is already running. Wait for it to finish before asking again."
          )
          isError = true
        case .busy:
          answer = Answer(
            status: "refused", requested: model,
            reason: "\(facts.activeRequests) requests are still running. Wait for them to finish."
          )
          isError = true
        case .allowed:
          switchTo(model)
          answer = Answer(
            status: "accepted", requested: model,
            reason:
              "The request is accepted. Nothing has changed yet: the switch itself runs as its own step."
          )
        }
      }
    } else {
      answer = Answer(
        status: "refused", requested: nil,
        reason: "No model was named. Pass the model id under the key \"model\"."
      )
      isError = true
    }
    var result: [String: Any] = [
      "content": textContent("load_model", ["status": answer.status, "reason": answer.reason])
    ]
    if isError {
      result["isError"] = true
    }
    let payload =
      (try? JSONEncoder().encode(answer)).flatMap {
        (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any]
      } ?? [:]
    result["structuredContent"] = payload
    return ["result": result]
  }
}

/// The listener's owner: the app starts it from the saved flag and stops it
/// when the flag goes off, and rebinds it when the key changes. One instance
/// per app; tests build their own on an ephemeral port.
@MainActor
final class MCPController {
  static let shared = MCPController()

  /// The port the app listens on; tests inject 0 for an ephemeral one.
  private let port: Int
  private var server: MCPServer?
  /// The enabled flag and the trimmed key as last applied, so `syncEnabled`
  /// rebinds exactly when either changes — a key set while the listener runs
  /// must reach it at once, and an unrelated config change must not rebind.
  private var lastEnabled = false
  private var lastKey = ""
  /// A bind failure (the port taken) makes the next `syncEnabled` try again;
  /// the flag alone would leave the listener dead until the next toggle.
  private var lastBindFailed = false

  init(port: Int = 9001) {
    self.port = port
  }

  /// The port the listener bound, nil while it is stopped.
  var boundPort: Int? {
    guard let server, server.boundPort > 0 else { return nil }
    return server.boundPort
  }

  /// Drives the switch: on binds the listener with the config's key, off
  /// closes it. A bind failure leaves nothing listening, and the next
  /// `syncEnabled` retries it.
  func setEnabled(_ enabled: Bool, config: SplashConfig) {
    lastEnabled = enabled
    lastKey = (config.apiKey ?? "").trimmingCharacters(in: .whitespaces)
    stop()  // A re-toggle also rebinds with the current key.
    guard enabled else {
      lastBindFailed = false
      return
    }
    let server = MCPServer(port: port, apiKey: lastKey)
    do {
      try server.start()
      self.server = server
      lastBindFailed = false
    } catch {
      self.server = nil
      lastBindFailed = true
      // Logged once per attempt; the retry itself is silent.
      SplashLog.shared.log("MCP listener failed to start: \(error)")
    }
  }

  /// Follows the saved config: rebinds when the flag or the key changed,
  /// retries a failed bind, and does nothing for any other config change.
  func syncEnabled(config: SplashConfig) {
    let key = (config.apiKey ?? "").trimmingCharacters(in: .whitespaces)
    guard config.mcpEnabled != lastEnabled || key != lastKey || lastBindFailed else { return }
    setEnabled(config.mcpEnabled, config: config)
  }

  func stop() {
    server?.stop()
    server = nil
  }
}
