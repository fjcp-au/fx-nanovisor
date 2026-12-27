import Foundation

/// The bearer token every request must carry: the Mac's one token, which FXMacroscope keeps
/// in the Keychain. Compared in constant time.
public struct Token: Sendable {
  private let bytes: [UInt8]

  public init(_ text: String) {
    bytes = Array(text.utf8)
  }

  public var isEmpty: Bool { bytes.isEmpty }

  /// what a request's `Authorization` header must say: `Bearer <token>`
  public func authorises(_ authorization: String?) -> Bool {
    guard !bytes.isEmpty, let authorization,
      let space = authorization.firstIndex(of: " "),
      authorization[..<space].lowercased() == "bearer"
    else { return false }
    let given = authorization[authorization.index(after: space)...]
      .trimmingCharacters(in: .whitespaces)
    return Self.same(Array(given.utf8), bytes)
  }

  /// `a == b`, taking the same time wherever they differ (their lengths aside)
  static func same(_ a: [UInt8], _ b: [UInt8]) -> Bool {
    var diff = a.count ^ b.count
    for index in 0..<max(a.count, b.count) {
      let x = index < a.count ? a[index] : 0
      let y = index < b.count ? b[index] : 0
      diff |= Int(x ^ y)
    }
    return diff == 0
  }
}
