import Darwin
import Foundation
import Testing

@testable import NanovisorCore

/// The real sockets, on the loopback: both stacks served, the port's clash reported, a
/// connection kept alive.
@Suite(.serialized) struct ListenerTests {
  /// one exchange over a fresh socket to `host`: the bytes sent, and all that came back
  /// until the server closed (or a second passed)
  func exchange(family: Int32, port: UInt16, _ text: String) throws -> String {
    let fd = socket(family, SOCK_STREAM, 0)
    defer { close(fd) }
    var timeout = timeval(tv_sec: 1, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    let rc: Int32
    if family == AF_INET {
      var addr = sockaddr_in()
      addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
      addr.sin_family = sa_family_t(AF_INET)
      addr.sin_port = port.bigEndian
      addr.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
      rc = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
      }
    } else {
      var addr = sockaddr_in6()
      addr.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
      addr.sin6_family = sa_family_t(AF_INET6)
      addr.sin6_port = port.bigEndian
      inet_pton(AF_INET6, "::1", &addr.sin6_addr)
      rc = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
        }
      }
    }
    guard rc == 0 else { throw HTTPTestError("connect: \(errnoText())") }
    let bytes = Array(text.utf8)
    _ = bytes.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
    var answer: [UInt8] = []
    var chunk = [UInt8](repeating: 0, count: 4096)
    while true {
      let count = chunk.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
      if count <= 0 { break }
      answer += chunk[..<count]
    }
    return String(decoding: answer, as: UTF8.self)
  }

  func echoing(_ request: Request) -> Response {
    .json(200, ["path": request.path, "body": String(decoding: request.body, as: UTF8.self)])
  }

  @Test func bothStacksAreServed() throws {
    let listener = try Listener.bind(port: 0, loopbackOnly: true)
    defer { listener.close() }
    listener.serve(echoing)
    for family in [AF_INET, AF_INET6] {
      let answer = try exchange(
        family: family, port: listener.port,
        "GET /v1/status HTTP/1.1\r\nConnection: close\r\n\r\n")
      #expect(answer.hasPrefix("HTTP/1.1 200 OK\r\n"))
      #expect(answer.hasSuffix("{\"body\":\"\",\"path\":\"/v1/status\"}"))
    }
  }

  @Test func aConnectionIsKeptAlive() throws {
    let listener = try Listener.bind(port: 0, loopbackOnly: true)
    defer { listener.close() }
    listener.serve(echoing)
    let answer = try exchange(
      family: AF_INET, port: listener.port,
      "GET /one HTTP/1.1\r\n\r\nPOST /two HTTP/1.1\r\nExpect: 100-continue\r\n"
        + "Content-Length: 2\r\nConnection: close\r\n\r\n{}")
    #expect(answer.components(separatedBy: "HTTP/1.1 200 OK").count == 3)
    #expect(answer.contains("\"path\":\"/one\""))
    #expect(answer.hasSuffix("{\"body\":\"{}\",\"path\":\"/two\"}"))
  }

  @Test func aBadRequestIsAnsweredThenClosed() throws {
    let listener = try Listener.bind(port: 0, loopbackOnly: true)
    defer { listener.close() }
    listener.serve(echoing)
    let answer = try exchange(family: AF_INET, port: listener.port, "BOGUS\r\n\r\nGET / HTTP/1.1\r\n\r\n")
    #expect(answer.hasPrefix("HTTP/1.1 400 Bad Request\r\n"))
    #expect(answer.contains("Connection: close"))
    #expect(answer.components(separatedBy: "HTTP/1.1").count == 2)
  }

  @Test func aHeldPortIsReportedAsTaken() throws {
    let first = try Listener.bind(port: 0, loopbackOnly: true)
    defer { first.close() }
    #expect(throws: ListenError.portTaken(port: first.port, family: "IPv4")) {
      _ = try Listener.bind(port: first.port, loopbackOnly: true)
    }
    #expect(
      ListenError.portTaken(port: 8765, family: "IPv4").description.hasPrefix(
        "port 8765 is already taken (IPv4)"))
  }

  @Test func aClashOnIPv6AloneIsReportedToo() throws {
    // a foreign IPv6-only holder of the port: the IPv4 bind succeeds, the IPv6 one must not
    // pass silently, and the IPv4 socket is given back
    let holder = socket(AF_INET6, SOCK_STREAM, 0)
    defer { close(holder) }
    var one: Int32 = 1
    setsockopt(holder, IPPROTO_IPV6, IPV6_V6ONLY, &one, socklen_t(MemoryLayout<Int32>.size))
    var addr = sockaddr_in6()
    addr.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
    addr.sin6_family = sa_family_t(AF_INET6)
    inet_pton(AF_INET6, "::1", &addr.sin6_addr)
    let bound = withUnsafePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(holder, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
      }
    }
    try #require(bound == 0)
    listen(holder, 1)
    var length = socklen_t(MemoryLayout<sockaddr_in6>.size)
    _ = withUnsafeMutablePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(holder, $0, &length) }
    }
    let port = UInt16(bigEndian: addr.sin6_port)
    #expect(throws: ListenError.portTaken(port: port, family: "IPv6")) {
      _ = try Listener.bind(port: port, loopbackOnly: true)
    }
    // the IPv4 half was let go: the port's IPv4 side is free again
    close(holder)
    let again = try Listener.bind(port: port, loopbackOnly: true)
    again.close()
  }

  @Test func aClosedListenerFreesItsPort() throws {
    let listener = try Listener.bind(port: 0, loopbackOnly: true)
    listener.serve(echoing)
    let port = listener.port
    listener.close()
    listener.close()  // twice is harmless
    let again = try Listener.bind(port: port, loopbackOnly: true)
    again.close()
  }
}
