import Foundation
import Security

/// API keys the user enters (Settings ▸ Search), kept in the login keychain
/// rather than in preferences or library files.
enum Keychain {
    static let webOfScience = "dev.bibstudio.BibStudio.web-of-science-api-key"
    static let ads = "dev.bibstudio.BibStudio.nasa-ads-api-token"

    static func read(_ service: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    /// Saves (or, with an empty value, removes) the secret. Returns false if the keychain refused.
    @discardableResult
    static func write(_ value: String, _ service: String) -> Bool {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.isEmpty {
            let s = SecItemDelete(base as CFDictionary)
            return s == errSecSuccess || s == errSecItemNotFound
        }
        let data = Data(v.utf8)
        let s = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if s == errSecSuccess { return true }
        guard s == errSecItemNotFound else { return false }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrLabel as String] = service == ads ? "BibStudio NASA ADS API token" : "BibStudio Web of Science API key"
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}
