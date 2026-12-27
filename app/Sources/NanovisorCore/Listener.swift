import Darwin
import Foundation

/// Why the listener could not take its port.
public enum ListenError: Error, Equatable, CustomStringConvertible {
  /// something else already listens on the port (on `family`, IPv4 or IPv6)
  case portTaken(port: UInt16, family: String)
  /// any other failure, in the system's words
  case failed(String)

  public var description: String {
    switch self {
    case .portTaken(let port, let family):
      "port \(port) is already taken (\(family)): another FXNanovisor or another program "
        + "holds it"
    case .failed(let words): words
    }
  }
}

/// The server's sockets: one IPv4 and one IPv6 listener on the same port, on every
/// interface (the LAN and Tailscale reach it, and the phone tries IPv6 first). IPv4 is bound
/// first, then IPv6 with `IPV6_V6ONLY` set before its bind: a dual-stack IPv6 wildcard bind
/// succeeds on macOS beside a foreign IPv4 holder of the port, which would hide the clash.
/// Threads: one per listener accepting, one per connection.
public final class Listener: @unchecked Sendable {
  /// how long a kept-alive connection may sit idle between requests
  public static let idleTimeout: Int = 60
  /// how long a write may block before the peer counts as gone
  public static let writeTimeout: Int = 30

  public let port: UInt16
  private let sockets: [Int32]
  private let lock = NSLock()
  private var closed = false

  private init(port: UInt16, sockets: [Int32]) {
    self.port = port
    self.sockets = sockets
  }

  /// both listeners on `port` (`0`: one the system picks, the same for both), on every
  /// interface, or on the loopback alone for the tests
  public static func bind(port: UInt16, loopbackOnly: Bool = false) throws(ListenError) -> Listener
  {
    let v4 = try open(family: AF_INET, port: port, loopbackOnly: loopbackOnly)
    let bound = boundPort(v4)
    let v6: Int32
    do {
      v6 = try open(family: AF_INET6, port: bound, loopbackOnly: loopbackOnly)
    } catch {
      Darwin.close(v4)
      throw error
    }
    return Listener(port: bound, sockets: [v4, v6])
  }

  /// serve every connection with `respond`, on threads of their own, until `close`
  public func serve(_ respond: @escaping @Sendable (Request) -> Response) {
    for socket in sockets {
      let thread = Thread { [self] in acceptLoop(socket, respond) }
      thread.name = "accept \(socket)"
      thread.start()
    }
  }

  /// stop accepting and free the port; connections under way finish on their own
  public func close() {
    let wasClosed = lock.withLock {
      defer { closed = true }
      return closed
    }
    guard !wasClosed else { return }
    for socket in sockets { Darwin.close(socket) }
  }

  private var isClosed: Bool { lock.withLock { closed } }

  /// accept until closed; a short poll, so a close is noticed (a blocked accept on macOS
  /// does not wake when its socket is closed under it)
  private func acceptLoop(_ socket: Int32, _ respond: @escaping @Sendable (Request) -> Response) {
    while !isClosed {
      var fds = pollfd(fd: socket, events: Int16(POLLIN), revents: 0)
      let ready = poll(&fds, 1, 500)
      if isClosed { return }
      guard ready > 0 else { continue }
      let conn = accept(socket, nil, nil)
      if conn < 0 {
        if errno == EBADF || errno == EINVAL { return }
        usleep(50_000)  // out of descriptors, say: don't spin
        continue
      }
      let thread = Thread { Connection(fd: conn).serve(respond) }
      thread.name = "connection \(conn)"
      thread.start()
    }
  }

  private static func open(family: Int32, port: UInt16, loopbackOnly: Bool) throws(ListenError)
    -> Int32
  {
    let name = family == AF_INET ? "IPv4" : "IPv6"
    let fd = socket(family, SOCK_STREAM, 0)
    guard fd >= 0 else { throw .failed("can't make an \(name) socket: \(errnoText())") }
    var one: Int32 = 1
    let size = socklen_t(MemoryLayout<Int32>.size)
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, size)
    if family == AF_INET6 {
      guard setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &one, size) == 0 else {
        let words = errnoText()
        Darwin.close(fd)
        throw .failed("can't make the IPv6 socket IPv6-only: \(words)")
      }
    }
    let rc: Int32
    if family == AF_INET {
      var addr = sockaddr_in()
      addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
      addr.sin_family = sa_family_t(AF_INET)
      addr.sin_port = port.bigEndian
      addr.sin_addr.s_addr = loopbackOnly ? INADDR_LOOPBACK.bigEndian : INADDR_ANY
      rc = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
      }
    } else {
      var addr = sockaddr_in6()
      addr.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
      addr.sin6_family = sa_family_t(AF_INET6)
      addr.sin6_port = port.bigEndian
      inet_pton(AF_INET6, loopbackOnly ? "::1" : "::", &addr.sin6_addr)
      rc = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
        }
      }
    }
    if rc != 0 {
      let code = errno
      let words = errnoText()
      Darwin.close(fd)
      if code == EADDRINUSE { throw .portTaken(port: port, family: name) }
      throw .failed("can't listen on port \(port) (\(name)): \(words)")
    }
    guard listen(fd, 128) == 0 else {
      let words = errnoText()
      Darwin.close(fd)
      throw .failed("can't listen on port \(port) (\(name)): \(words)")
    }
    return fd
  }

  private static func boundPort(_ fd: Int32) -> UInt16 {
    var addr = sockaddr_in()
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    _ = withUnsafeMutablePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
    }
    return UInt16(bigEndian: addr.sin_port)
  }
}

func errnoText() -> String {
  String(cString: strerror(errno))
}

/// One connection: its requests in turn, while it is kept alive.
struct Connection {
  let fd: Int32

  func serve(_ respond: (Request) -> Response) {
    defer { Darwin.close(fd) }
    var one: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))
    var idle = timeval(tv_sec: Listener.idleTimeout, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &idle, socklen_t(MemoryLayout<timeval>.size))
    var stall = timeval(tv_sec: Listener.writeTimeout, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &stall, socklen_t(MemoryLayout<timeval>.size))
    var reader = RequestReader()
    var chunk = [UInt8](repeating: 0, count: 16 * 1024)
    while true {
      switch reader.next() {
      case .request(let request):
        let keepAlive = request.keepAlive
        guard send(respond(request).bytes(keepAlive: keepAlive)), keepAlive else { return }
      case .refuse(let refusal):
        _ = send(refusal.bytes(keepAlive: false))
        return
      case .needMore:
        if reader.owesContinue {
          guard send(Array("HTTP/1.1 100 Continue\r\n\r\n".utf8)) else { return }
          reader.sentContinue()
        }
        let count = chunk.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
        guard count > 0 else { return }  // closed, timed out or broken
        reader.feed(chunk[..<count])
      }
    }
  }

  /// write all of `bytes`; `false` when the peer has gone
  private func send(_ bytes: [UInt8]) -> Bool {
    var sent = 0
    while sent < bytes.count {
      let count = bytes.withUnsafeBytes {
        write(fd, $0.baseAddress! + sent, bytes.count - sent)
      }
      if count <= 0 { return false }
      sent += count
    }
    return true
  }
}
