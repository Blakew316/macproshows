import Foundation
import Security

/// Small secrets kept in this Mac's login keychain: the Google client secret, the sign-in, the TMDB key.
/// The keys built into the app (`build.sh` puts them in from a file on the Mac that builds it, never kept in the
/// repository): the Google client secret and the TMDB key, so nothing has to be typed in on the Mac Pro.
enum BuiltIn {
    private static let keys: [String: String] = {
        guard let url = Bundle.main.url(forResource: "keys", withExtension: "plist"),
              let d = NSDictionary(contentsOf: url) as? [String: String] else { return [:] }
        return d
    }()
    static func get(_ key: String) -> String? {
        let v = keys[key]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (v?.isEmpty ?? true) ? nil : v
    }
}

enum Keychain {
    private static let service = "com.blakew316.macproshows"

    static func get(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: key, kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        let s = String(data: d, encoding: .utf8)
        return (s?.isEmpty ?? true) ? nil : s
    }

    static func set(_ value: String?, for key: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: key]
        SecItemDelete(q as CFDictionary)
        guard let value = value, !value.isEmpty else { return }
        var add = q
        add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
}
