import Foundation
import Security

/// The Mac's one token, read from the Keychain item FXMacroscope keeps (and owns: this app
/// only reads it). The first read asks the user for access; Always Allow makes it for good, as
/// long as the app keeps its signing identity.
enum KeychainToken {
  /// FXMacroscope's `PublishTokenStore.service` and `WindowManager.macTokenAccount`
  static let service = "au.fjcp.fx-macroscope.publish"
  static let account = "mac"

  static func read() -> Result<String, KeychainFailure> {
    var item: CFTypeRef?
    let status = SecItemCopyMatching(
      [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: account,
        kSecReturnData as String: true,
        kSecMatchLimit as String: kSecMatchLimitOne,
      ] as CFDictionary, &item)
    guard status == errSecSuccess else { return .failure(KeychainFailure(status: status)) }
    guard let data = item as? Data,
      let token = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
      !token.isEmpty
    else { return .failure(KeychainFailure(status: errSecDecode)) }
    return .success(token)
  }
}

struct KeychainFailure: Error, CustomStringConvertible {
  let status: OSStatus

  var description: String {
    switch status {
    case errSecItemNotFound:
      "FXMacroscope has no token for this Mac yet (share a window in FXMacroscope once)"
    case errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed:
      "access to FXMacroscope's token was refused (choose Always Allow when asked)"
    case errSecDecode:
      "FXMacroscope's token item is empty or not text"
    default:
      "the Keychain said: \(SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)")"
    }
  }
}
