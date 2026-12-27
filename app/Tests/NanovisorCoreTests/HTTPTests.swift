import Foundation
import Testing

@testable import NanovisorCore

@Suite struct HTTPTests {
  func read(_ text: String) -> (ReadOutcome, RequestReader) {
    var reader = RequestReader()
    reader.feed(Array(text.utf8))
    let outcome = reader.next()
    return (outcome, reader)
  }

  func request(_ text: String) throws -> Request {
    guard case .request(let request) = read(text).0 else {
      throw HTTPTestError("not a request: \(read(text).0)")
    }
    return request
  }

  func refusal(_ text: String) -> Int? {
    guard case .refuse(let response) = read(text).0 else { return nil }
    return response.status
  }

  @Test func aSimpleRequest() throws {
    let got = try request("GET /v1/status?x=1 HTTP/1.1\r\nHost: m\r\nAuthorization: Bearer t\r\n\r\n")
    #expect(got.method == "GET")
    #expect(got.path == "/v1/status")
    #expect(got.headers["authorization"] == "Bearer t")
    #expect(got.headers["host"] == "m")
    #expect(got.body.isEmpty)
    #expect(got.keepAlive)
  }

  @Test func aBodyComesWithItsLength() throws {
    let got = try request("POST /v1/app/start HTTP/1.1\r\nContent-Length: 2\r\n\r\n{}")
    #expect(got.body == Array("{}".utf8))
  }

  @Test func aPartialRequestWantsMore() {
    #expect(read("GET /v1/status HTTP/1.1\r\nHost:").0 == .needMore)
    #expect(read("POST /v1/app/start HTTP/1.1\r\nContent-Length: 5\r\n\r\n{}").0 == .needMore)
    #expect(read("").0 == .needMore)
  }

  @Test func pipelinedRequestsComeInTurn() throws {
    var reader = RequestReader()
    reader.feed(Array("GET /a HTTP/1.1\r\n\r\nGET /b HTTP/1.1\r\nConnection: close\r\n\r\n".utf8))
    guard case .request(let first) = reader.next(), case .request(let second) = reader.next()
    else { throw HTTPTestError("two requests expected") }
    #expect(first.path == "/a")
    #expect(second.path == "/b")
    #expect(!second.keepAlive)
    #expect(reader.next() == .needMore)
    #expect(reader.buffer.isEmpty)
  }

  @Test func keepAliveFollowsTheVersion() throws {
    #expect(try !request("GET / HTTP/1.0\r\n\r\n").keepAlive)
    #expect(try request("GET / HTTP/1.0\r\nConnection: keep-alive\r\n\r\n").keepAlive)
    #expect(try !request("GET / HTTP/1.1\r\nConnection: Close\r\n\r\n").keepAlive)
  }

  @Test func badRequestsAreRefused() {
    #expect(refusal("NONSENSE\r\n\r\n") == 400)
    #expect(refusal("GET / HTTP/2\r\n\r\n") == 400)
    #expect(refusal("GET nopath HTTP/1.1\r\n\r\n") == 400)
    #expect(refusal("GET / HTTP/1.1\r\nno colon here\r\n\r\n") == 400)
    #expect(refusal("GET / HTTP/1.1\r\nbad name: x\r\n\r\n") == 400)
    #expect(refusal("POST / HTTP/1.1\r\nContent-Length: two\r\n\r\n") == 400)
    #expect(refusal("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n") == 411)
    #expect(refusal("POST / HTTP/1.1\r\nContent-Length: 999999\r\n\r\n") == 413)
  }

  @Test func aHugeHeadIsRefused() {
    let huge = "GET / HTTP/1.1\r\nX: " + String(repeating: "a", count: HTTP.maxHead + 10)
    #expect(refusal(huge) == 431)
    #expect(refusal(huge + "\r\n\r\n") == 431)
  }

  @Test func aContinueIsOwedOnlyWhileTheBodyIsAwaited() {
    var reader = RequestReader()
    reader.feed(Array("POST /p HTTP/1.1\r\nExpect: 100-continue\r\nContent-Length: 2\r\n\r\n".utf8))
    #expect(reader.next() == .needMore)
    #expect(reader.owesContinue)
    reader.sentContinue()
    #expect(reader.next() == .needMore)
    #expect(!reader.owesContinue)
    reader.feed(Array("{}".utf8))
    guard case .request(let request) = reader.next() else {
      Issue.record("no request")
      return
    }
    #expect(request.body == Array("{}".utf8))
  }

  @Test func aResponseOnTheWire() {
    let wire = String(decoding: Response.error(409, "busy").bytes(keepAlive: false), as: UTF8.self)
    #expect(wire.hasPrefix("HTTP/1.1 409 Conflict\r\nContent-Type: application/json\r\n"))
    #expect(wire.contains("Content-Length: 16\r\n"))
    #expect(wire.contains("Cache-Control: no-store\r\n"))
    #expect(wire.contains("Connection: close\r\n\r\n"))
    #expect(wire.hasSuffix("{\"error\":\"busy\"}"))
    let kept = String(decoding: Response(status: 200).bytes(keepAlive: true), as: UTF8.self)
    #expect(kept.contains("Connection: keep-alive"))
  }

  @Test func everyStatusHasItsReason() {
    for status in [100, 200, 202, 400, 401, 404, 405, 409, 411, 413, 431, 500] {
      #expect(Response.reason(status) != "Status")
    }
    #expect(Response.reason(299) == "Status")
  }

  @Test func responsesCompareWhole() {
    #expect(Response.error(400, "x") == Response.error(400, "x"))
    #expect(Response.error(400, "x") != Response.error(400, "x").withHeader("A", "b"))
  }
}

struct HTTPTestError: Error, CustomStringConvertible {
  let description: String
  init(_ description: String) { self.description = description }
}
