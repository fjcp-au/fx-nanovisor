import Foundation

/// Who is answering, as the status says it: the app's name, version and process.
public struct Identity: Sendable {
  public var name: String
  public var version: String
  public var pid: Int32

  public init(name: String = "FXNanovisor", version: String, pid: Int32) {
    self.name = name
    self.version = version
    self.pid = pid
  }
}

/// The whole API: every request is authorised, then routed.
///
/// - `GET /v1/status` --- whether FXMacroscope is running, and the action under way or last
/// - `POST /v1/app/start|stop|restart` --- an action; `202` at once, `409` while one is under way
public struct Routes: Sendable {
  public let identity: Identity
  public let token: Token
  public let app: any AppControl
  public let actions: Actions

  public init(identity: Identity, token: Token, app: any AppControl, actions: Actions) {
    self.identity = identity
    self.token = token
    self.app = app
    self.actions = actions
  }

  static let paths: [String: String] = [
    "/v1/status": "GET",
    "/v1/app/start": "POST",
    "/v1/app/stop": "POST",
    "/v1/app/restart": "POST",
  ]

  public func respond(to request: Request) -> Response {
    guard token.authorises(request.headers["authorization"]) else {
      return Response.error(401, "a request needs the token, as a bearer token")
        .withHeader("WWW-Authenticate", "Bearer")
    }
    guard let method = Self.paths[request.path] else {
      return .error(404, "nothing at \(request.path)")
    }
    guard method == request.method else {
      return .error(405, "\(request.path) takes \(method) only")
    }
    switch request.path {
    case "/v1/status": return .json(200, status())
    case "/v1/app/start": return action(.start, request)
    case "/v1/app/stop": return action(.stop, request)
    default: return action(.restart, request)
    }
  }

  /// what `GET /v1/status` says, as its JSON object
  public func status() -> [String: Any] {
    let snapshot = app.snapshot()
    var appJSON: [String: Any] = [
      "running": snapshot.isRunning,
      "pid": snapshot.pid.map { Int($0) as Any } ?? NSNull(),
    ]
    if let version = snapshot.version { appJSON["version"] = version }
    if let installed = snapshot.installed { appJSON["installed"] = installed }
    let action: Any =
      actions.current.map { record in
        [
          "kind": record.kind.rawValue,
          "detail": ["state": record.progress.name, "detail": record.progress.detail],
        ] as [String: Any]
      } ?? NSNull()
    return [
      "nanovisor": [
        "name": identity.name, "version": identity.version, "pid": Int(identity.pid),
      ],
      "app": appJSON,
      "action": action,
    ]
  }

  private func action(_ kind: ActionKind, _ request: Request) -> Response {
    if !request.body.isEmpty {
      let body = try? JSONSerialization.jsonObject(with: Data(request.body))
      guard body is [String: Any] else {
        return .error(400, "a body, when there is one, is a JSON object")
      }
    }
    switch actions.begin(kind) {
    case .success: return .json(202, ["ok": true, "action": kind.rawValue])
    case .failure(let refusal): return .error(409, refusal.description)
    }
  }
}
