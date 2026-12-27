import Darwin
import Foundation
import SplashControlKit

/// A `Content-Length` above this is refused, the connection is dropped without
/// an answer, exactly as a malformed body is. The largest request this endpoint
/// answers (`tools/call` with a model name) is orders of magnitude below it.
private let maxBodyBytes = 1024 * 1024

/// The built-in MCP listener: one TCP accept loop on 127.0.0.1 that answers a
/// POST on `/mcp` with the decision `MCPRequest` already makes and refuses
/// everything else. No SSE stream, no second connection at a time; the tools
/// themselves arrive with the wiring (card 3), so `tools/call` answers the
/// "no such tool" error for now.
final class MCPServer {
  /// The port to bind; 0 lets the system pick an ephemeral one.
  private let requestedPort: Int
  /// The one key from the app's config; empty means no key is needed.
  private let apiKey: String

  private var listenFD: Int32 = -1
  private var thread: Thread?
  private let lock = NSLock()
  private var _boundPort: Int?

  init(port: Int, apiKey: String) {
    requestedPort = port
    self.apiKey = apiKey
  }

  /// The port the listener actually bound, available after `start()`.
  var boundPort: Int {
    lock.lock()
    defer { lock.unlock() }
    return _boundPort ?? -1
  }

  /// Binds 127.0.0.1 only and starts the accept loop on a background thread.
  func start() throws {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { throw ServerError.socket("socket: \(String(cString: strerror(errno)))") }
    var yes: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = UInt16(requestedPort).bigEndian
    // 127.0.0.1 in network byte order: never bind another interface.
    address.sin_addr = in_addr(s_addr: UInt32(0x7F00_0001).bigEndian)
    let bindResult = withUnsafeBytes(of: &address) {
      bind(
        fd, $0.bindMemory(to: sockaddr.self).baseAddress, socklen_t(MemoryLayout<sockaddr_in>.size))
    }
    guard bindResult == 0 else {
      close(fd)
      throw ServerError.socket("bind: \(String(cString: strerror(errno)))")
    }
    guard listen(fd, 1) == 0 else {
      close(fd)
      throw ServerError.socket("listen: \(String(cString: strerror(errno)))")
    }

    // The port the system picked, for a caller that asked for 0.
    var bound = sockaddr_in()
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let nameResult = withUnsafeMutablePointer(to: &bound) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        getsockname(fd, $0, &length)
      }
    }
    precondition(nameResult == 0, "getsockname failed on a listening socket")
    lock.lock()
    listenFD = fd
    _boundPort = Int(UInt16(bigEndian: bound.sin_port))
    lock.unlock()

    let worker = Thread(block: { [weak self] in self?.acceptLoop() })
    thread = worker
    worker.start()
  }

  /// Closes the listener; the accept loop ends with it.
  func stop() {
    lock.lock()
    let fd = listenFD
    listenFD = -1
    _boundPort = nil
    lock.unlock()
    if fd >= 0 {
      shutdown(fd, SHUT_RDWR)
      close(fd)
    }
    thread = nil
  }

  private enum ServerError: Error {
    case socket(String)
  }

  // MARK: - The accept loop.

  private func acceptLoop() {
    while true {
      lock.lock()
      let fd = listenFD
      lock.unlock()
      if fd < 0 { return }
      let connection = accept(fd, nil, nil)
      if connection < 0 {
        // A closed listener ends the loop; anything else is one failed accept.
        lock.lock()
        let stillListening = listenFD >= 0
        lock.unlock()
        if !stillListening { return }
        continue
      }
      serve(connection)
      close(connection)
    }
  }

  /// The deadline every accepted connection inherits — five seconds to hear
  /// from the client, five seconds between its bytes — so a client that
  /// connects and sends nothing cannot hold the one accept thread. Mutable:
  /// `setsockopt` writes through it.
  private var acceptTimeout = timeval(tv_sec: 5, tv_usec: 0)

  /// Reads one HTTP request, answers it, and hangs up: one connection at a
  /// time is the whole contract.
  private func serve(_ connection: Int32) {
    // The deadline belongs to the accepted socket, not to the listener: on the
    // listener it would make `accept` time out as well.
    let size = socklen_t(MemoryLayout<timeval>.size)
    setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &acceptTimeout, size)
    setsockopt(connection, SOL_SOCKET, SO_SNDTIMEO, &acceptTimeout, size)
    guard let request = readRequest(connection) else { return }
    let (status, body) = answer(request)
    var head = "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\n"
    head += "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
    var out = Data(head.utf8)
    out.append(body)
    out.withUnsafeBytes { buffer in
      var written = 0
      while written < buffer.count {
        let n = Darwin.send(
          connection, buffer.baseAddress!.advanced(by: written), buffer.count - written, 0)
        if n <= 0 { return }
        written += n
      }
    }
  }

  private struct Request {
    var method: String
    var path: String
    var origin: String?
    var authorization: String?
    var body: Data
  }

  /// Reads the request line, the headers and the body up to `Content-Length`.
  /// A deadline, a disconnect or a body over the cap ends the request with nil:
  /// the connection is dropped and the accept loop takes the next one.
  private func readRequest(_ connection: Int32) -> Request? {
    var data = Data()
    var chunk = [UInt8](repeating: 0, count: 4096)
    // The headers end at the first blank line.
    while data.range(of: Data("\r\n\r\n".utf8)) == nil {
      let n = recv(connection, &chunk, chunk.count, 0)
      if n <= 0 { return nil }
      data.append(contentsOf: chunk.prefix(n))
      if data.count > 64 * 1024 { return nil }  // No header block this large.
    }
    guard let headEnd = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
    let headText = String(decoding: data[data.startIndex..<headEnd.lowerBound], as: UTF8.self)
    let lines = headText.split(separator: "\r\n", omittingEmptySubsequences: true)
    guard let requestLine = lines.first else { return nil }
    let parts = requestLine.split(separator: " ")
    guard parts.count >= 2 else { return nil }
    let method = String(parts[0])
    let path = String(parts[1])

    var origin: String?
    var authorization: String?
    var contentLength = 0
    for line in lines.dropFirst() {
      guard let colon = line.firstIndex(of: ":") else { continue }
      let name = String(line[..<colon]).lowercased()
      let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
      switch name {
      case "origin": origin = value
      case "authorization": authorization = value
      case "content-length":
        let claimed = Int(value) ?? 0
        guard claimed <= maxBodyBytes else { return nil }
        contentLength = claimed
      default: break
      }
    }

    // The body begins right after the terminator; an empty body ends there.
    let bodyStart = headEnd.upperBound
    var body = bodyStart < data.endIndex ? Data(data[bodyStart...]) : Data()
    // Read the rest of the body; a client that stops early ends the request.
    while body.count < contentLength {
      let n = recv(connection, &chunk, min(4096, contentLength - body.count), 0)
      if n <= 0 { return nil }
      body.append(contentsOf: chunk.prefix(n))
    }
    body = body.prefix(contentLength)
    return Request(
      method: method, path: path, origin: origin, authorization: authorization, body: body)
  }

  // MARK: - The answer.

  /// The decision is the kit's; this only maps it onto HTTP.
  private func answer(_ request: Request) -> (status: Int, body: Data) {
    if request.method == "GET" {
      // The app offers no SSE stream.
      return (405, Data())
    }
    guard request.method == "POST" else { return (405, Data()) }

    let decision = MCPRequest.authorize(
      path: request.path,
      origin: request.origin,
      authorization: request.authorization,
      apiKey: apiKey,
      port: boundPort,
      body: request.body
    )
    switch decision {
    case .notFound: return (404, Data())
    case .badOrigin: return (403, Data())
    case .unauthorized: return (401, Data())
    case .malformed: return (400, Data())
    case .notification: return (202, Data())
    case .unknownMethod:
      return (
        200,
        jsonRPC(
          id: requestId(request.body), error: ["code": -32601, "message": "Method not found"])
      )
    case .allowed(let toolName, let arguments):
      let result = toolResult(
        method: methodOf(request.body), toolName: toolName, arguments: arguments)
      // `tools/call` answers the whole JSON-RPC envelope: MCPTools.call
      // wraps its own `result`, and an unknown tool is an `error`, never a
      // result. The other methods answer a bare result.
      if methodOf(request.body) == "tools/call" {
        if let error = result["error"] {
          return (200, jsonRPC(id: requestId(request.body), error: error as? [String: Any]))
        }
        let payload = result["result"] as? [String: Any] ?? [:]
        return (200, jsonRPC(id: requestId(request.body), result: payload))
      }
      return (200, jsonRPC(id: requestId(request.body), result: result))
    }
  }

  /// The one place the tools dispatch through; card 3 fills it in.
  private func toolResult(method: String, toolName: String?, arguments: Data?) -> [String: Any] {
    switch method {
    case "initialize":
      return [
        "protocolVersion": "2025-11-25",
        "capabilities": ["tools": [String: Any]()],
        "serverInfo": ["name": "SplashControl", "version": "dev"],
      ]
    case "ping":
      return [:]
    case "tools/list":
      return MCPTools.toolsList()
    case "tools/call":
      // The whole JSON-RPC envelope: the caller unwraps `result` / `error`.
      return MCPTools.call(toolName ?? "", arguments: arguments)
    default:
      return [:]
    }
  }

  private func jsonRPC(id: Any?, result: [String: Any]? = nil, error: [String: Any]? = nil) -> Data
  {
    var object: [String: Any] = ["jsonrpc": "2.0", "id": id ?? NSNull()]
    if let error {
      object["error"] = error
    } else {
      object["result"] = result ?? [:]
    }
    return (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
  }

  /// The `id` and the `method` of an allowed request, read back from the body
  /// so the answer can carry them. The decision already validated the body.
  private func requestId(_ body: Data) -> Any? {
    guard
      let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
      let id = root["id"]
    else { return nil }
    return id
  }

  private func methodOf(_ body: Data) -> String {
    guard
      let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
      let method = root["method"] as? String
    else { return "" }
    return method
  }
}
