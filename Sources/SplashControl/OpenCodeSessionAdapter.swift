import Darwin
import Foundation

/// A single active OpenCode session targeting the verified local Splash port.
struct OpenCodeSession: Identifiable, Equatable, Sendable {
  enum ActivityState: Equatable, Sendable {
    case activeTurn
    case waitingOnTool(name: String?)
  }

  let id: String
  let title: String
  let directory: String
  let providerID: String
  let modelID: String
  let variant: String?
  let busyMs: Int64?
  let updatedMs: Int64?
  let state: ActivityState
  /// Shell tool this session is currently waiting on, resolved to its OS pid
  /// through /api/shell. Nil when idle or when the shell registry is unavailable.
  let shellID: String?
  let shellPID: pid_t?
}

/// Optional, best-effort adapter for OpenCode v2's local service API.
///
/// Kept separate from OS-level `lsof`/`ps` polling in `CallerMonitor`:
/// all DTO fields are optional, `url` is strictly loopback-validated before
/// sending Basic credentials, no secrets or message payloads are logged,
/// and any missing config or schema drift degrades silently to `[]`.
enum OpenCodeSessionAdapter {
  struct ServiceConfig: Equatable, Sendable {
    let baseURL: URL
    let pid: pid_t
    let password: String
  }

  private struct RawServiceFile: Decodable {
    let url: String?
    let pid: pid_t?
    let password: String?
  }

  private struct ActiveResponse: Decodable {
    struct Entry: Decodable {
      let type: String?
    }
    let data: [String: Entry]?
  }

  private struct SessionResponse: Decodable {
    let data: SessionPayload?
  }

  private struct SessionPayload: Decodable {
    struct Model: Decodable {
      let id: String?
      let providerID: String?
      let variant: String?
    }
    struct TimeInfo: Decodable {
      let busy: Int64?
      let updated: Int64?
    }
    struct Location: Decodable {
      let directory: String?
    }

    let id: String?
    let title: String?
    let location: Location?
    let model: Model?
    let time: TimeInfo?
  }

  private struct ProvidersResponse: Decodable {
    struct Provider: Decodable {
      struct Settings: Decodable {
        let baseURL: String?
      }
      let id: String?
      let settings: Settings?
    }
    let data: [Provider]?
  }

  private struct OpenCodeConfigFile: Decodable {
    struct ProviderEntry: Decodable {
      struct Options: Decodable {
        let baseURL: String?
      }
      let options: Options?
    }
    let provider: [String: ProviderEntry]?
  }

  private struct MessagesResponse: Decodable {
    struct Message: Decodable {
      struct TimeInfo: Decodable {
        let created: Int64?
      }
      struct Part: Decodable {
        struct ToolState: Decodable {
          let status: String?
          let shellID: String?
          enum CodingKeys: String, CodingKey { case status, metadata }
          private enum MetadataKeys: String, CodingKey { case shellID }
          init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            status = try values.decodeIfPresent(String.self, forKey: .status)
            // Other tool metadata mixes bools and numbers; read only the key
            // we need and ignore the rest instead of failing the whole decode.
            let decodedShellID: String?
            if let meta = try? values.nestedContainer(
              keyedBy: MetadataKeys.self, forKey: .metadata)
            {
              decodedShellID = try? meta.decodeIfPresent(String.self, forKey: .shellID)
            } else {
              decodedShellID = nil
            }
            shellID = decodedShellID
          }
        }
        let type: String?
        let name: String?
        let state: ToolState?
      }
      let time: TimeInfo?
      let content: [Part]?
    }
    let data: [Message]?
  }

  private static let loopbackHosts: Set<String> = ["127.0.0.1", "localhost", "::1", "[::1]"]

  private static let session: URLSession = {
    let cfg = URLSessionConfiguration.ephemeral
    cfg.timeoutIntervalForRequest = 1.5
    cfg.timeoutIntervalForResource = 4.0
    return URLSession(configuration: cfg)
  }()

  static var defaultServiceURL: URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".local/state/opencode/service.json")
  }

  static var defaultOpenCodeConfigURL: URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".config/opencode/opencode.json")
  }

  /// Validates that `raw` is a local `http` URL targeting loopback only.
  nonisolated static func validatedLoopbackServiceURL(_ raw: String) -> URL? {
    guard var components = URLComponents(string: raw),
      components.scheme?.lowercased() == "http",
      let host = components.host?.lowercased(),
      loopbackHosts.contains(host)
    else { return nil }
    components.path = ""
    components.query = nil
    components.fragment = nil
    return components.url
  }

  /// Fail-closed check that `rawBaseURL` targets loopback on `splashPort`.
  nonisolated static func matchesSplashPort(_ rawBaseURL: String?, splashPort: Int) -> Bool {
    guard splashPort > 0, let rawBaseURL,
      let components = URLComponents(string: rawBaseURL),
      let scheme = components.scheme?.lowercased(),
      scheme == "http" || scheme == "https",
      let host = components.host?.lowercased(),
      loopbackHosts.contains(host)
    else { return false }
    if let explicitPort = components.port {
      return explicitPort == splashPort
    }
    return (scheme == "http" && splashPort == 80) || (scheme == "https" && splashPort == 443)
  }

  nonisolated static func isProcessAlive(_ pid: pid_t) -> Bool {
    pid > 1 && kill(pid, 0) == 0
  }

  nonisolated static func loadService(
    at serviceFileURL: URL = defaultServiceURL,
    isAlive: (pid_t) -> Bool = isProcessAlive
  ) -> ServiceConfig? {
    guard let data = try? Data(contentsOf: serviceFileURL),
      let raw = try? JSONDecoder().decode(RawServiceFile.self, from: data),
      let pid = raw.pid, isAlive(pid),
      let rawURL = raw.url,
      let baseURL = validatedLoopbackServiceURL(rawURL),
      let password = raw.password, !password.isEmpty
    else { return nil }
    return ServiceConfig(baseURL: baseURL, pid: pid, password: password)
  }

  nonisolated static func providerBaseURLs(fromAPIResponse data: Data) -> [String: String] {
    guard let decoded = try? JSONDecoder().decode(ProvidersResponse.self, from: data),
      let providers = decoded.data
    else { return [:] }
    var map: [String: String] = [:]
    for entry in providers {
      if let id = entry.id, let url = entry.settings?.baseURL, !url.isEmpty {
        map[id] = url
      }
    }
    return map
  }

  nonisolated static func providerBaseURL(
    fromConfigData data: Data, providerID: String
  ) -> String? {
    guard let decoded = try? JSONDecoder().decode(OpenCodeConfigFile.self, from: data)
    else { return nil }
    return decoded.provider?[providerID]?.options?.baseURL
  }

  nonisolated static func activityState(fromMessagesData data: Data)
    -> OpenCodeSession.ActivityState
  {
    guard let decoded = try? JSONDecoder().decode(MessagesResponse.self, from: data),
      let messages = decoded.data, !messages.isEmpty
    else { return .activeTurn }
    // OpenCode returns messages newest-first (`order=desc`); pick max `time.created`
    // when present and fall back to `.first` if timestamps are omitted.
    let latest =
      messages.contains(where: { $0.time?.created != nil })
      ? messages.max(by: { ($0.time?.created ?? Int64.min) < ($1.time?.created ?? Int64.min) })
      : messages.first
    guard let parts = latest?.content else { return .activeTurn }
    for part in parts where part.type == "tool" {
      let status = part.state?.status?.lowercased()
      if status == "running" || status == "pending" {
        return .waitingOnTool(name: part.name)
      }
    }
    return .activeTurn
  }

  /// The shellID pinned by the newest running shell tool, if any. Decoded
  /// separately from `activityState` so an idle session yields nil.
  nonisolated static func shellID(fromMessagesData data: Data) -> String? {
    guard let decoded = try? JSONDecoder().decode(MessagesResponse.self, from: data),
      let messages = decoded.data, !messages.isEmpty
    else { return nil }
    let latest =
      messages.contains(where: { $0.time?.created != nil })
      ? messages.max(by: { ($0.time?.created ?? Int64.min) < ($1.time?.created ?? Int64.min) })
      : messages.first
    guard let parts = latest?.content else { return nil }
    for part in parts where part.type == "tool" {
      let status = part.state?.status?.lowercased()
      guard status == "running" || status == "pending" else { continue }
      if let id = part.state?.shellID, !id.isEmpty { return id }
    }
    return nil
  }

  private struct ShellsResponse: Decodable {
    struct Entry: Decodable {
      let id: String?
      let pid: pid_t?
      let status: String?
    }
    let data: [Entry]?
  }

  nonisolated static func shellPIDs(fromShellsData data: Data) -> [String: pid_t] {
    guard let decoded = try? JSONDecoder().decode(ShellsResponse.self, from: data) else {
      return [:]
    }
    var map: [String: pid_t] = [:]
    for entry in decoded.data ?? [] {
      let status = entry.status?.lowercased()
      guard status == nil || status == "running",
        let id = entry.id, let pid = entry.pid, pid > 1
      else { continue }
      map[id] = pid
    }
    return map
  }

  nonisolated static func fetchActiveSessions(
    splashPort: Int,
    splashVerified: Bool,
    serviceFileURL: URL = defaultServiceURL,
    configFileURL: URL = defaultOpenCodeConfigURL,
    isAlive: (pid_t) -> Bool = isProcessAlive
  ) async -> [OpenCodeSession] {
    guard splashVerified,
      let service = loadService(at: serviceFileURL, isAlive: isAlive)
    else { return [] }

    let authHeader = basicAuthHeader(password: service.password)
    guard
      let activeData = await get(path: "/api/session/active", service: service, auth: authHeader),
      let active = try? JSONDecoder().decode(ActiveResponse.self, from: activeData),
      let entries = active.data
    else { return [] }

    let activeIDs = entries.compactMap { id, entry -> String? in
      let kind = entry.type?.lowercased()
      guard kind == nil || kind == "running", isSafeSessionID(id) else { return nil }
      return id
    }
    guard !activeIDs.isEmpty else { return [] }

    let globalProviderData = await get(path: "/api/provider", service: service, auth: authHeader)
    let globalProviders = globalProviderData.map(providerBaseURLs(fromAPIResponse:)) ?? [:]

    var dirProvidersCache: [String: [String: String]] = [:]
    var sessions: [OpenCodeSession] = []

    for id in activeIDs {
      guard let sesData = await get(path: "/api/session/\(id)", service: service, auth: authHeader),
        let ses = try? JSONDecoder().decode(SessionResponse.self, from: sesData),
        let payload = ses.data,
        let providerID = payload.model?.providerID, !providerID.isEmpty,
        let modelID = payload.model?.id, !modelID.isEmpty
      else { continue }

      let directory = payload.location?.directory ?? ""
      let baseURL = await resolveProviderBaseURL(
        providerID: providerID,
        directory: directory,
        service: service,
        auth: authHeader,
        globalProviders: globalProviders,
        globalConfigURL: configFileURL,
        dirProvidersCache: &dirProvidersCache
      )
      guard matchesSplashPort(baseURL, splashPort: splashPort) else { continue }

      let msgData = await get(
        path: "/api/session/\(id)/message",
        queryItems: [URLQueryItem(name: "limit", value: "1")],
        service: service,
        auth: authHeader)
      let state = msgData.map(activityState(fromMessagesData:)) ?? .activeTurn
      let toolShellID = msgData.flatMap(shellID(fromMessagesData:))

      var shellPID: pid_t?
      if let toolShellID {
        var query: [URLQueryItem] = []
        if !directory.isEmpty {
          query.append(URLQueryItem(name: "location[directory]", value: directory))
        }
        if let shellsData = await get(
          path: "/api/shell", queryItems: query, service: service, auth: authHeader)
        {
          shellPID = shellPIDs(fromShellsData: shellsData)[toolShellID]
        }
      }

      sessions.append(
        OpenCodeSession(
          id: payload.id ?? id,
          title: payload.title ?? "",
          directory: directory,
          providerID: providerID,
          modelID: modelID,
          variant: payload.model?.variant,
          busyMs: payload.time?.busy,
          updatedMs: payload.time?.updated,
          state: state,
          shellID: toolShellID,
          shellPID: shellPID
        ))
    }

    return sessions.sorted { lhs, rhs in
      let lTime = lhs.updatedMs ?? lhs.busyMs ?? 0
      let rTime = rhs.updatedMs ?? rhs.busyMs ?? 0
      if lTime != rTime { return lTime > rTime }
      return lhs.id < rhs.id
    }
  }

  nonisolated static func interruptSession(
    _ sessionID: String,
    serviceFileURL: URL = defaultServiceURL,
    isAlive: (pid_t) -> Bool = isProcessAlive
  ) async -> Bool {
    guard isSafeSessionID(sessionID),
      let service = loadService(at: serviceFileURL, isAlive: isAlive),
      let url = URL(string: service.baseURL.absoluteString + "/api/session/\(sessionID)/interrupt")
    else { return false }

    var req = URLRequest(url: url)
    req.httpMethod = "POST"
    req.setValue(basicAuthHeader(password: service.password), forHTTPHeaderField: "Authorization")

    do {
      let (_, response) = try await session.data(for: req)
      guard let http = response as? HTTPURLResponse else { return false }
      let ok = (200...299).contains(http.statusCode)
      SplashLog.shared.log("opencode_interrupt session=\(sessionID) status=\(http.statusCode)")
      return ok
    } catch {
      SplashLog.shared.log("opencode_interrupt session=\(sessionID) status=error")
      return false
    }
  }

  private nonisolated static func resolveProviderBaseURL(
    providerID: String,
    directory: String,
    service: ServiceConfig,
    auth: String,
    globalProviders: [String: String],
    globalConfigURL: URL,
    dirProvidersCache: inout [String: [String: String]]
  ) async -> String? {
    if !directory.isEmpty {
      if dirProvidersCache[directory] == nil {
        if let data = await get(
          path: "/api/provider",
          queryItems: [URLQueryItem(name: "directory", value: directory)],
          service: service,
          auth: auth)
        {
          dirProvidersCache[directory] = providerBaseURLs(fromAPIResponse: data)
        } else {
          dirProvidersCache[directory] = [:]
        }
      }
      if let dirMatch = dirProvidersCache[directory]?[providerID], !dirMatch.isEmpty {
        return dirMatch
      }
    }

    if let globalMatch = globalProviders[providerID], !globalMatch.isEmpty {
      return globalMatch
    }

    // Fallback to on-disk opencode.json files when API omits settings.baseURL.
    if !directory.isEmpty {
      let dirURL = URL(fileURLWithPath: directory)
      let candidates = [
        dirURL.appendingPathComponent(".opencode/opencode.json"),
        dirURL.appendingPathComponent("opencode.json"),
      ]
      for fileURL in candidates {
        if let data = try? Data(contentsOf: fileURL),
          let url = providerBaseURL(fromConfigData: data, providerID: providerID)
        {
          return url
        }
      }
    }
    if let data = try? Data(contentsOf: globalConfigURL) {
      return providerBaseURL(fromConfigData: data, providerID: providerID)
    }
    return nil
  }

  private nonisolated static func get(
    path: String,
    queryItems: [URLQueryItem] = [],
    service: ServiceConfig,
    auth: String
  ) async -> Data? {
    var components = URLComponents(url: service.baseURL, resolvingAgainstBaseURL: false)
    components?.path = path
    if !queryItems.isEmpty {
      components?.queryItems = queryItems
    }
    guard let url = components?.url else { return nil }
    var req = URLRequest(url: url)
    req.setValue(auth, forHTTPHeaderField: "Authorization")
    do {
      let (data, response) = try await session.data(for: req)
      guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode)
      else { return nil }
      return data
    } catch {
      return nil
    }
  }

  private nonisolated static func basicAuthHeader(password: String) -> String {
    let encoded = Data("opencode:\(password)".utf8).base64EncodedString()
    return "Basic \(encoded)"
  }

  private nonisolated static func isSafeSessionID(_ id: String) -> Bool {
    !id.isEmpty
      && id.unicodeScalars.allSatisfy {
        ($0.value >= 48 && $0.value <= 57)  // 0-9
          || ($0.value >= 65 && $0.value <= 90)  // A-Z
          || ($0.value >= 97 && $0.value <= 122)  // a-z
          || $0 == "_" || $0 == "-"
      }
  }
}
