import Foundation

/// The little of HTTP/1.1 the server speaks: requests with a `Content-Length` body, kept
/// alive between requests, and whole responses (there is nothing to stream).
public enum HTTP {
  /// the most a request's head may take
  public static let maxHead = 64 * 1024
  /// the most a request's body may take
  public static let maxBody = 64 * 1024
}

/// One request, read whole.
public struct Request: Sendable, Equatable {
  public var method: String
  /// the path, without its query
  public var path: String
  /// by lowercased name
  public var headers: [String: String]
  public var body: [UInt8]
  /// the connection carries on after the response
  public var keepAlive: Bool

  public init(
    method: String, path: String, headers: [String: String] = [:], body: [UInt8] = [],
    keepAlive: Bool = true
  ) {
    self.method = method
    self.path = path
    self.headers = headers
    self.body = body
    self.keepAlive = keepAlive
  }
}

/// A whole response.
public struct Response: Sendable, Equatable {
  public var status: Int
  public var headers: [(String, String)]
  public var body: [UInt8]

  public init(status: Int, headers: [(String, String)] = [], body: [UInt8] = []) {
    self.status = status
    self.headers = headers
    self.body = body
  }

  /// `status` with a JSON body (keys sorted, so the bytes are stable)
  public static func json(_ status: Int, _ object: [String: Any]) -> Response {
    let data =
      (try? JSONSerialization.data(
        withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
    return Response(
      status: status, headers: [("Content-Type", "application/json")], body: [UInt8](data))
  }

  /// a refusal: `status`, with an `error` saying why
  public static func error(_ status: Int, _ message: String) -> Response {
    json(status, ["error": message])
  }

  public func withHeader(_ name: String, _ value: String) -> Response {
    var copy = self
    copy.headers.append((name, value))
    return copy
  }

  /// the response as it goes on the wire
  public func bytes(keepAlive: Bool) -> [UInt8] {
    var head = "HTTP/1.1 \(status) \(Self.reason(status))\r\n"
    for (name, value) in headers {
      head += "\(name): \(value)\r\n"
    }
    head += "Content-Length: \(body.count)\r\nCache-Control: no-store\r\n"
    head += "Connection: \(keepAlive ? "keep-alive" : "close")\r\n\r\n"
    return [UInt8](head.utf8) + body
  }

  /// the body, parsed back: for the tests' eyes
  public var jsonBody: [String: Any]? {
    (try? JSONSerialization.jsonObject(with: Data(body))) as? [String: Any]
  }

  public static func == (lhs: Response, rhs: Response) -> Bool {
    lhs.status == rhs.status && lhs.body == rhs.body
      && lhs.headers.map { "\($0.0): \($0.1)" } == rhs.headers.map { "\($0.0): \($0.1)" }
  }

  static func reason(_ status: Int) -> String {
    switch status {
    case 100: "Continue"
    case 200: "OK"
    case 202: "Accepted"
    case 400: "Bad Request"
    case 401: "Unauthorized"
    case 404: "Not Found"
    case 405: "Method Not Allowed"
    case 409: "Conflict"
    case 411: "Length Required"
    case 413: "Content Too Large"
    case 431: "Request Header Fields Too Large"
    case 500: "Internal Server Error"
    default: "Status"
    }
  }
}

/// What one look at the bytes so far found.
public enum ReadOutcome: Equatable, Sendable {
  /// a whole request; its bytes are gone from the buffer
  case request(Request)
  /// not all there yet: read more
  case needMore
  /// not a request we take: answer this, then close
  case refuse(Response)
}

/// The requests on one connection, from the bytes as they arrive. Bytes past one request
/// stay for the next (a client may pipeline).
public struct RequestReader: Sendable {
  public private(set) var buffer: [UInt8] = []
  /// a `100 Continue` is owed: the client is waiting on it before it sends the body
  public private(set) var owesContinue = false
  private var continueSent = false

  public init() {}

  public mutating func feed(_ bytes: some Sequence<UInt8>) {
    buffer.append(contentsOf: bytes)
  }

  /// the `100 Continue` has gone out
  public mutating func sentContinue() {
    owesContinue = false
    continueSent = true
  }

  public mutating func next() -> ReadOutcome {
    guard let headEnd = Self.headEnd(buffer) else {
      return buffer.count > HTTP.maxHead
        ? .refuse(.error(431, "the request's head is too big")) : .needMore
    }
    if headEnd > HTTP.maxHead {
      return .refuse(.error(431, "the request's head is too big"))
    }
    let head: Head
    switch Head.parse(buffer[..<headEnd]) {
    case .success(let parsed): head = parsed
    case .failure(let refusal): return .refuse(refusal.response)
    }
    let total = headEnd + head.bodyLength
    guard buffer.count >= total else {
      if head.expectsContinue && !continueSent { owesContinue = true }
      return .needMore
    }
    var request = head.request
    request.body = Array(buffer[headEnd..<total])
    buffer.removeFirst(total)
    owesContinue = false
    continueSent = false
    return .request(request)
  }

  /// where the head ends (just past its blank line), once it is all there
  static func headEnd(_ bytes: [UInt8]) -> Int? {
    guard bytes.count >= 4 else { return nil }
    for index in 0...(bytes.count - 4)
    where bytes[index] == 13 && bytes[index + 1] == 10 && bytes[index + 2] == 13
      && bytes[index + 3] == 10
    {
      return index + 4
    }
    return nil
  }
}

struct Refusal: Error {
  let response: Response
  init(_ status: Int, _ message: String) { response = .error(status, message) }
}

/// A request's head: the request without its body, and what the body will be.
struct Head {
  var request: Request
  var bodyLength: Int
  var expectsContinue: Bool

  static func parse(_ bytes: ArraySlice<UInt8>) -> Result<Head, Refusal> {
    guard let text = String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .isoLatin1)
    else { return .failure(Refusal(400, "not an HTTP request")) }
    var lines = text.components(separatedBy: "\r\n")
    while lines.last == "" { lines.removeLast() }
    guard let requestLine = lines.first else { return .failure(Refusal(400, "not an HTTP request")) }
    let parts = requestLine.split(separator: " ", omittingEmptySubsequences: false)
    guard parts.count == 3, !parts[0].isEmpty, parts[1].hasPrefix("/"),
      parts[2] == "HTTP/1.1" || parts[2] == "HTTP/1.0"
    else { return .failure(Refusal(400, "not an HTTP request: \(requestLine.prefix(80))")) }
    var headers: [String: String] = [:]
    for line in lines.dropFirst() {
      guard let colon = line.firstIndex(of: ":"), colon != line.startIndex else {
        return .failure(Refusal(400, "not an HTTP request: a bad header line"))
      }
      let name = line[..<colon].lowercased()
      guard !name.contains(" ") else {
        return .failure(Refusal(400, "not an HTTP request: a bad header name"))
      }
      headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
    }
    if headers["transfer-encoding"] != nil {
      return .failure(
        Refusal(411, "a request's body needs a Content-Length (no Transfer-Encoding)"))
    }
    var bodyLength = 0
    if let text = headers["content-length"] {
      guard let length = Int(text), length >= 0 else {
        return .failure(Refusal(400, "a bad Content-Length: \"\(text)\""))
      }
      bodyLength = length
    }
    if bodyLength > HTTP.maxBody {
      return .failure(Refusal(413, "the request's body is too big"))
    }
    let connection = headers["connection"]?.lowercased() ?? ""
    let keepAlive =
      parts[2] == "HTTP/1.1" ? !connection.contains("close") : connection.contains("keep-alive")
    let target = String(parts[1])
    let path = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first
      .map(String.init) ?? target
    let expects = headers["expect"]?.lowercased() == "100-continue"
    return .success(
      Head(
        request: Request(
          method: String(parts[0]), path: path, headers: headers, keepAlive: keepAlive),
        bodyLength: bodyLength, expectsContinue: expects && bodyLength > 0))
  }
}
