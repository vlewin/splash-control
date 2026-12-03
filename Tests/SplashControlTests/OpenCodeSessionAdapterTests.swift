import Darwin
import Foundation
import Testing

@testable import SplashControl

@Test("validatedLoopbackServiceURL allows loopback http only")
func validatedLoopbackServiceURLFiltersNonLoopback() {
  #expect(
    OpenCodeSessionAdapter.validatedLoopbackServiceURL("http://127.0.0.1:49375")?.absoluteString
      == "http://127.0.0.1:49375")
  #expect(
    OpenCodeSessionAdapter.validatedLoopbackServiceURL("http://localhost:49375/api")?.absoluteString
      == "http://localhost:49375")
  #expect(
    OpenCodeSessionAdapter.validatedLoopbackServiceURL("http://[::1]:49375")?.absoluteString
      == "http://[::1]:49375")
  #expect(OpenCodeSessionAdapter.validatedLoopbackServiceURL("https://127.0.0.1:49375") == nil)
  #expect(OpenCodeSessionAdapter.validatedLoopbackServiceURL("http://0.0.0.0:49375") == nil)
  #expect(OpenCodeSessionAdapter.validatedLoopbackServiceURL("http://example.com:49375") == nil)
  #expect(OpenCodeSessionAdapter.validatedLoopbackServiceURL("not a url") == nil)
}

@Test("matchesSplashPort is provider-name-agnostic and fails closed")
func matchesSplashPortValidatesLoopbackAndExactPort() {
  #expect(OpenCodeSessionAdapter.matchesSplashPort("http://127.0.0.1:9000/v1", splashPort: 9000))
  #expect(OpenCodeSessionAdapter.matchesSplashPort("http://localhost:9000", splashPort: 9000))
  #expect(OpenCodeSessionAdapter.matchesSplashPort("http://[::1]:9000/v1", splashPort: 9000))
  #expect(!OpenCodeSessionAdapter.matchesSplashPort("http://127.0.0.1:8000/v1", splashPort: 9000))
  #expect(!OpenCodeSessionAdapter.matchesSplashPort("http://127.0.0.1/v1", splashPort: 9000))
  #expect(!OpenCodeSessionAdapter.matchesSplashPort("https://api.example.com:9000/v1", splashPort: 9000))
  #expect(!OpenCodeSessionAdapter.matchesSplashPort("{env:SPLASH_URL}", splashPort: 9000))
  #expect(!OpenCodeSessionAdapter.matchesSplashPort(nil, splashPort: 9000))
}

@Test("loadService verifies liveness, loopback URL, and password")
func loadServiceGuards() throws {
  let tmp = FileManager.default.temporaryDirectory
    .appendingPathComponent("opencode-svc-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: tmp) }

  let svcFile = tmp.appendingPathComponent("service.json")
  #expect(OpenCodeSessionAdapter.loadService(at: svcFile) == nil)

  try Data(#"{"url":"http://127.0.0.1:41000","pid":4242,"password":"pw"}"#.utf8).write(to: svcFile)
  #expect(OpenCodeSessionAdapter.loadService(at: svcFile, isAlive: { $0 == 4242 }) != nil)
  #expect(OpenCodeSessionAdapter.loadService(at: svcFile, isAlive: { _ in false }) == nil)

  try Data(#"{"url":"http://192.168.1.10:41000","pid":4242,"password":"pw"}"#.utf8).write(to: svcFile)
  #expect(OpenCodeSessionAdapter.loadService(at: svcFile, isAlive: { _ in true }) == nil)
}

@Test("provider resolution and activityState handle arbitrary provider IDs and tool wait")
func providerParsingAndToolWaitState() {
  let apiJSON = Data(
    """
    {"data":[
      {"id":"custom-local","settings":{"baseURL":"http://127.0.0.1:9000/v1"}},
      {"id":"cloud","settings":{"baseURL":"https://api.example.com/v1"}}
    ]}
    """.utf8)
  let providers = OpenCodeSessionAdapter.providerBaseURLs(fromAPIResponse: apiJSON)
  #expect(providers["custom-local"] == "http://127.0.0.1:9000/v1")
  #expect(
    OpenCodeSessionAdapter.matchesSplashPort(providers["custom-local"], splashPort: 9000))
  #expect(!OpenCodeSessionAdapter.matchesSplashPort(providers["cloud"], splashPort: 9000))

  let cfgJSON = Data(
    """
    {"provider":{"my-splash":{"options":{"baseURL":"http://localhost:8000/v1"}}}}
    """.utf8)
  #expect(
    OpenCodeSessionAdapter.providerBaseURL(fromConfigData: cfgJSON, providerID: "my-splash")
      == "http://localhost:8000/v1")

  let waitingMsg = Data(
    """
    {"data":[
      {"time":{"created":2000},"content":[{"type":"tool","name":"shell","state":{"status":"running"}}]},
      {"time":{"created":1000},"content":[{"type":"tool","name":"shell","state":{"status":"completed"}}]}
    ]}
    """.utf8)
  #expect(OpenCodeSessionAdapter.activityState(fromMessagesData: waitingMsg) == .waitingOnTool(name: "shell"))

  let activeMsg = Data(
    """
    {"data":[
      {"time":{"created":2000},"content":[{"type":"tool","name":"shell","state":{"status":"completed"}}]}
    ]}
    """.utf8)
  #expect(OpenCodeSessionAdapter.activityState(fromMessagesData: activeMsg) == .activeTurn)
}

@Test("compactElapsed(sinceEpochMs:) formats durations cleanly")
func compactElapsedFromEpochMs() {
  let now = Date(timeIntervalSince1970: 1_000_000)
  let tenSecondsAgo = Int64((now.timeIntervalSince1970 - 10) * 1000)
  let fiveMinutesAgo = Int64((now.timeIntervalSince1970 - 305) * 1000)
  #expect(CallerMonitor.compactElapsed(sinceEpochMs: tenSecondsAgo, now: now) == "10s")
  #expect(CallerMonitor.compactElapsed(sinceEpochMs: fiveMinutesAgo, now: now) == "5m")
  #expect(CallerMonitor.compactElapsed(sinceEpochMs: nil, now: now) == "")
}

@Test("fetchActiveSessions and interruptSession talk to loopback service and skip when splash unverified")
func fetchAndInterruptAgainstMockLoopbackService() async throws {
  let stub = try MockHTTPServer { method, path, auth in
    guard auth == "Basic b3BlbmNvZGU6dGVzdHB3" else { return (401, "{}") }
    if method == "GET" && path == "/api/session/active" {
      return (200, #"{"data":{"ses_1":{"type":"running"},"ses_2":{"type":"running"}}}"#)
    }
    if method == "GET" && path == "/api/provider" {
      return (
        200,
        """
        {"data":[
          {"id":"custom-local","settings":{"baseURL":"http://127.0.0.1:9000/v1"}},
          {"id":"remote","settings":{"baseURL":"https://api.example.com/v1"}}
        ]}
        """
      )
    }
    if method == "GET" && path.hasPrefix("/api/provider?directory=") {
      return (200, #"{"data":[]}"#)
    }
    if method == "GET" && path == "/api/session/ses_1" {
      return (
        200,
        """
        {"data":{"id":"ses_1","title":"Parallel fix","location":{"directory":"/Users/alice/app"},"model":{"id":"default","providerID":"custom-local","variant":"high"},"time":{"busy":1796000000000,"updated":1796000005000}}}
        """
      )
    }
    if method == "GET" && path == "/api/session/ses_2" {
      return (
        200,
        """
        {"data":{"id":"ses_2","title":"Remote task","location":{"directory":"/Users/alice/other"},"model":{"id":"gpt","providerID":"remote"},"time":{"updated":1796000001000}}}
        """
      )
    }
    if method == "GET" && path.hasPrefix("/api/session/ses_1/message") {
      return (
        200,
        #"{"data":[{"content":[{"type":"tool","name":"shell","state":{"status":"running"}}]}]}"#
      )
    }
    if method == "POST" && path == "/api/session/ses_1/interrupt" {
      return (200, "{}")
    }
    return (404, "{}")
  }
  defer { stub.stop() }

  let tmp = FileManager.default.temporaryDirectory
    .appendingPathComponent("opencode-e2e-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: tmp) }
  let svcFile = tmp.appendingPathComponent("service.json")
  let cfgFile = tmp.appendingPathComponent("opencode.json")
  try Data(#"{"url":"http://127.0.0.1:\#(stub.port)","pid":4242,"password":"testpw"}"#.utf8)
    .write(to: svcFile)

  let unverified = await OpenCodeSessionAdapter.fetchActiveSessions(
    splashPort: 9000,
    splashVerified: false,
    serviceFileURL: svcFile,
    configFileURL: cfgFile,
    isAlive: { $0 == 4242 })
  #expect(unverified.isEmpty)

  let sessions = await OpenCodeSessionAdapter.fetchActiveSessions(
    splashPort: 9000,
    splashVerified: true,
    serviceFileURL: svcFile,
    configFileURL: cfgFile,
    isAlive: { $0 == 4242 })
  #expect(sessions.count == 1)
  #expect(sessions.first?.id == "ses_1")
  #expect(sessions.first?.providerID == "custom-local")
  #expect(sessions.first?.state == .waitingOnTool(name: "shell"))

  let interrupted = await OpenCodeSessionAdapter.interruptSession(
    "ses_1", serviceFileURL: svcFile, isAlive: { $0 == 4242 })
  #expect(interrupted)
}

@Test("fetchActiveSessions sorts by updatedMs descending even when busyMs is older")
func fetchActiveSessionsSortsByUpdatedMs() async throws {
  let stub = try MockHTTPServer { method, path, auth in
    guard auth == "Basic b3BlbmNvZGU6dGVzdHB3" else { return (401, "{}") }
    if method == "GET" && path == "/api/session/active" {
      return (200, #"{"data":{"ses_stale":{"type":"running"},"ses_recent":{"type":"running"}}}"#)
    }
    if method == "GET" && path == "/api/provider" {
      return (200, #"{"data":[{"id":"local","settings":{"baseURL":"http://127.0.0.1:9000/v1"}}]}"#)
    }
    if method == "GET" && path.hasPrefix("/api/provider?directory=") {
      return (200, #"{"data":[]}"#)
    }
    if method == "GET" && path == "/api/session/ses_stale" {
      return (
        200,
        """
        {"data":{"id":"ses_stale","title":"Stale busy","location":{"directory":"/Users/alice/a"},"model":{"id":"default","providerID":"local"},"time":{"busy":1796000010000,"updated":1796000001000}}}
        """
      )
    }
    if method == "GET" && path == "/api/session/ses_recent" {
      return (
        200,
        """
        {"data":{"id":"ses_recent","title":"Recent active","location":{"directory":"/Users/alice/b"},"model":{"id":"default","providerID":"local"},"time":{"busy":1796000000000,"updated":1796000020000}}}
        """
      )
    }
    if method == "GET" && path.hasPrefix("/api/session/") && path.hasSuffix("/message?limit=1") {
      return (
        200,
        #"{"data":[{"time":{"created":2000},"content":[{"type":"tool","name":"shell","state":{"status":"completed"}}]}]}"#
      )
    }
    return (404, "{}")
  }
  defer { stub.stop() }

  let tmp = FileManager.default.temporaryDirectory
    .appendingPathComponent("opencode-sort-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: tmp) }
  let svcFile = tmp.appendingPathComponent("service.json")
  let cfgFile = tmp.appendingPathComponent("opencode.json")
  try Data(#"{"url":"http://127.0.0.1:\#(stub.port)","pid":4242,"password":"testpw"}"#.utf8)
    .write(to: svcFile)

  let sessions = await OpenCodeSessionAdapter.fetchActiveSessions(
    splashPort: 9000,
    splashVerified: true,
    serviceFileURL: svcFile,
    configFileURL: cfgFile,
    isAlive: { $0 == 4242 })
  #expect(sessions.map(\.id) == ["ses_recent", "ses_stale"])
}

/// Minimal single-shot loopback HTTP server for unit testing URLSession paths.
private final class MockHTTPServer: @unchecked Sendable {
  let port: UInt16
  private let fd: Int32
  private let queue = DispatchQueue(label: "mock.http.server")
  private var running = true

  init(handler: @escaping @Sendable (String, String, String?) -> (Int, String)) throws {
    let sock = Darwin.socket(AF_INET, SOCK_STREAM, 0)
    guard sock >= 0 else { throw POSIXError(.EIO) }
    var yes: Int32 = 1
    setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = 0
    addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
    let bindRes = withUnsafePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    guard bindRes == 0, Darwin.listen(sock, 16) == 0 else {
      Darwin.close(sock)
      throw POSIXError(.EADDRINUSE)
    }
    var bound = sockaddr_in()
    var len = socklen_t(MemoryLayout<sockaddr_in>.size)
    _ = withUnsafeMutablePointer(to: &bound) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.getsockname(sock, $0, &len)
      }
    }
    self.port = UInt16(bigEndian: bound.sin_port)
    self.fd = sock

    queue.async { [weak self] in
      while let self, self.running {
        var clientAddr = sockaddr()
        var clientLen = socklen_t(MemoryLayout<sockaddr>.size)
        let client = Darwin.accept(sock, &clientAddr, &clientLen)
        if client < 0 { break }
        defer { Darwin.close(client) }

        var buf = [UInt8](repeating: 0, count: 8192)
        let n = Darwin.recv(client, &buf, buf.count, 0)
        guard n > 0, let raw = String(bytes: buf.prefix(n), encoding: .utf8) else { continue }
        let lines = raw.components(separatedBy: "\r\n")
        let reqParts = (lines.first ?? "").split(separator: " ").map(String.init)
        let method = reqParts.count > 0 ? reqParts[0] : "GET"
        let path = reqParts.count > 1 ? reqParts[1] : "/"
        let auth = lines.first { $0.lowercased().hasPrefix("authorization:") }?
          .split(separator: ":", maxSplits: 1).last?
          .trimmingCharacters(in: .whitespaces)
        let (code, body) = handler(method, path, auth)
        let resp =
          "HTTP/1.1 \(code) OK\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        let bytes = Array(resp.utf8)
        _ = bytes.withUnsafeBytes { Darwin.send(client, $0.baseAddress, bytes.count, 0) }
      }
    }
  }

  func stop() {
    running = false
    Darwin.close(fd)
  }
}
