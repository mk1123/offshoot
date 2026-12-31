import Foundation
import Security

/// An API key the writer has entered, in the Keychain of this device.
public struct SavedKey: Sendable {
    public static let claude = SavedKey(service: "com.mkhattar.offshoot.claude")
    public static let typeSafe = SavedKey(service: "com.mkhattar.offshoot.typesafe")

    let service: String
    private var item: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "api-key"] }

    public var value: String? {
        var found: CFTypeRef?
        guard SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found) == errSecSuccess else { return nil }
        return (found as? Data).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Saves a key, or removes it when there is none. Returns whether that worked.
    @discardableResult
    public func save(_ key: String) -> Bool {
        SecItemDelete(item as CFDictionary)
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty || SecItemAdd(item.merging([kSecValueData: Data(key.utf8), kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 } as CFDictionary, nil) == errSecSuccess
    }
}
