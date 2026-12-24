import CryptoKit
import Foundation
import Security

public protocol SessionStore<Value> {
  associatedtype Value: Codable
  func load(_ key: String) -> Value?
  func save(_ value: Value, for key: String)
  func delete(_ key: String)
  @discardableResult func deleteAll() -> Bool
}
public typealias BaselineStoring = SessionStore<UserBaseline>
public typealias KeychainBaselineStore = KeychainStore<UserBaseline>
public typealias InMemoryBaselineStore = MemoryStore<UserBaseline>

public final class MemoryStore<Value: Codable>: SessionStore {
  private var entries = [String: Value]()
  private let lock = NSLock()
  public init() {}
  public func load(_ key: String) -> Value? { lock.withLock { entries[key] } }
  public func save(_ value: Value, for key: String) { lock.withLock { entries[key] = value } }
  public func delete(_ key: String) { lock.withLock { entries[key] = nil } }
  public func deleteAll() -> Bool {
    lock.withLock { entries = [:] }
    return true
  }
}
public struct KeychainStore<Value: Codable>: SessionStore {
  let service: String
  public init(service: String) { self.service = service }
  func query(_ key: String?) -> [String: Any] {
    var q: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
      kSecAttrSynchronizable as String: false,
    ]
    if let key {
      q[kSecAttrAccount as String] = Data(SHA256.hash(data: Data(key.utf8))).base64EncodedString()
    }
    return q
  }
  public func load(_ key: String) -> Value? {
    var q = query(key)
    q[kSecReturnData as String] = true
    var result: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
      let data = result as? Data
    else { return nil }
    guard let value = try? JSONDecoder().decode(Value.self, from: data) else {
      delete(key)
      return nil
    }
    return value
  }
  public func save(_ value: Value, for key: String) {
    guard let data = try? JSONEncoder().encode(value) else { return }
    let attributes: [String: Any] = [
      kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
    ]
    let q = query(key)
    if SecItemUpdate(q as CFDictionary, attributes as CFDictionary) == errSecItemNotFound {
      SecItemAdd(q.merging(attributes) { _, v in v } as CFDictionary, nil)
    }
  }
  public func delete(_ key: String) { SecItemDelete(query(key) as CFDictionary) }
  public func deleteAll() -> Bool {
    let status = SecItemDelete(query(nil) as CFDictionary)
    return status == errSecSuccess || status == errSecItemNotFound
  }
}
