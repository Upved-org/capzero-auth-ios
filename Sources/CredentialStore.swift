import Foundation
import Security

enum AccessFailure: Error { case refused }
struct Grant: Codable {
  let access: String, refresh: String, hint: String, subject: String
  var revoking = false
}
struct CredentialStore {
  let environment: String
  private var query: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Bundle.main.bundleIdentifier!,
      kSecAttrAccount as String: environment,
    ]
  }
  func read() throws -> Grant? {
    var request = query
    request[kSecReturnData as String] = true
    var result: CFTypeRef?
    let status = SecItemCopyMatching(request as CFDictionary, &result)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = result as? Data else { throw AccessFailure.refused }
    return try JSONDecoder().decode(Grant.self, from: data)
  }
  func write(_ grant: Grant) throws {
    let values: [String: Any] = [
      kSecValueData as String: try JSONEncoder().encode(grant),
      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
    ]
    let status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
    if status == errSecSuccess { return }
    guard status == errSecItemNotFound,
      SecItemAdd(query.merging(values) { _, v in v } as CFDictionary, nil) == errSecSuccess
    else { throw AccessFailure.refused }
  }
  func clear() throws {
    let status = SecItemDelete(query as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw AccessFailure.refused
    }
  }
}
