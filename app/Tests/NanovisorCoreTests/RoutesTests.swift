import Foundation
import Testing

@testable import NanovisorCore

@Suite struct RoutesTests {
  let app: StubApp
  let actions: Actions
  let routes: Routes

  init() {
    app = StubApp(running: true)
    actions = Actions(app: app, timings: quick, log: { _, _ in })
    routes = Routes(
      identity: Identity(version: "0.2.0", pid: 4242), token: Token("tok"), app: app,
      actions: actions)
  }

  func ask(_ method: String, _ path: String, token: String? = "tok", body: String = "")
    -> Response
  {
    var headers: [String: String] = [:]
    if let token { headers["authorization"] = "Bearer \(token)" }
    return routes.respond(
      to: Request(method: method, path: path, headers: headers, body: Array(body.utf8)))
  }

  @Test func everyRequestNeedsTheToken() {
    for (method, path) in [("GET", "/v1/status"), ("POST", "/v1/app/restart"), ("GET", "/x")] {
      let response = ask(method, path, token: nil)
      #expect(response.status == 401)
      #expect(response.headers.contains { $0 == ("WWW-Authenticate", "Bearer") })
      #expect(ask(method, path, token: "wrong").status == 401)
    }
    #expect(app.asked == [])
  }

  @Test func theStatusSaysWhoAndWhat() throws {
    let response = ask("GET", "/v1/status")
    #expect(response.status == 200)
    #expect(response.headers.contains { $0 == ("Content-Type", "application/json") })
    let body = try #require(response.jsonBody)
    let nanovisor = try #require(body["nanovisor"] as? [String: Any])
    #expect(nanovisor["name"] as? String == "FXNanovisor")
    #expect(nanovisor["version"] as? String == "0.2.0")
    #expect(nanovisor["pid"] as? Int == 4242)
    let appJSON = try #require(body["app"] as? [String: Any])
    #expect(appJSON["running"] as? Bool == true)
    #expect(appJSON["pid"] as? Int == 999)
    #expect(appJSON["version"] as? String == "1.30.14")
    #expect(appJSON["installed"] as? String == "1.30.14")
    #expect(body["action"] is NSNull)
    #expect(Set(body.keys) == ["nanovisor", "app", "action"])
  }

  @Test func aStoppedAppHasNoPidOrVersion() throws {
    let stopped = StubApp(running: false)
    let routes = Routes(
      identity: Identity(version: "0.2.0", pid: 1), token: Token("tok"), app: stopped,
      actions: Actions(app: stopped, log: { _, _ in }))
    let appJSON = try #require(routes.status()["app"] as? [String: Any])
    #expect(appJSON["running"] as? Bool == false)
    #expect(appJSON["pid"] is NSNull)
    #expect(appJSON["version"] == nil)
    #expect(appJSON["installed"] == nil)
  }

  @Test func anActionIsAcceptedAtOnceAndShownInTheStatus() throws {
    let response = ask("POST", "/v1/app/restart")
    #expect(response.status == 202)
    #expect(response.jsonBody?["ok"] as? Bool == true)
    #expect(response.jsonBody?["action"] as? String == "restart")
    _ = finished(actions)
    let action = try #require(ask("GET", "/v1/status").jsonBody?["action"] as? [String: Any])
    #expect(action["kind"] as? String == "restart")
    let detail = try #require(action["detail"] as? [String: Any])
    #expect(detail["state"] as? String == "done")
    #expect(detail["detail"] as? String == "stopped, then started")
  }

  @Test func eachActionHasItsPath() {
    #expect(ask("POST", "/v1/app/stop").status == 202)
    _ = finished(actions)
    #expect(app.asked == ["quit"])
    #expect(ask("POST", "/v1/app/start", body: "{}").status == 202)
    _ = finished(actions)
    #expect(app.asked == ["quit", "launch"])
  }

  @Test func aSecondActionWhileOneIsUnderWayIsAConflict() {
    app.onQuit = .hangs
    #expect(ask("POST", "/v1/app/stop").status == 202)
    let second = ask("POST", "/v1/app/restart")
    #expect(second.status == 409)
    #expect((second.jsonBody?["error"] as? String)?.contains("a stop is already under way") == true)
    _ = finished(actions)
  }

  @Test func aBodyMustBeAnObject() {
    #expect(ask("POST", "/v1/app/start", body: "[1]").status == 400)
    #expect(ask("POST", "/v1/app/start", body: "nope").status == 400)
    #expect(app.asked == [])
  }

  @Test func theWrongMethodAndUnknownPaths() {
    #expect(ask("POST", "/v1/status").status == 405)
    #expect(ask("GET", "/v1/app/restart").status == 405)
    #expect(ask("DELETE", "/v1/app/stop").status == 405)
    #expect(ask("GET", "/").status == 404)
    #expect(app.asked == [])
  }
}
