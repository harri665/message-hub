import Foundation
import Security

/// The session token, kept in the Keychain (the desktop app keeps it in a file only its user can read).
enum Keychain {
    private static let service = "MessageHub.session"

    static func read(account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func write(_ value: String?, account: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var add = q
        add[kSecValueData as String] = Data(value.utf8)
        // Readable after the first unlock, so a notification reply can be sent while the phone is locked.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// Files the app keeps: the inbox and each chat's latest page (shown at once on the next launch), drafts, and the
/// downloaded photos. One folder per server, so switching servers never mixes inboxes.
struct LocalStore {
    let server: String

    private var dir: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        // FNV-1a: stable across launches (Swift's Hasher is seeded per launch).
        let stable = server.utf8.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        return base.appendingPathComponent("hub-" + String(stable, radix: 16), isDirectory: true)
    }

    func url(_ name: String) -> URL {
        let u = dir.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        return u
    }

    func load<T: Decodable>(_ name: String, as: T.Type) -> T? {
        guard let d = try? Data(contentsOf: url(name)) else { return nil }
        return try? JSONCoding.decoder.decode(T.self, from: d)
    }

    func save<T: Encodable>(_ value: T, _ name: String) {
        guard let d = try? JSONCoding.encoder.encode(value) else { return }
        try? d.write(to: url(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: url(name).path) }

    /// Cached messages belong to the session: signing out removes them.
    func wipe() { try? FileManager.default.removeItem(at: dir) }
}

/// Small preferences, shared with the notification reply handler.
enum Prefs {
    static let defaults = UserDefaults.standard
    static var server: String {
        get { defaults.string(forKey: "server") ?? "" }
        set { defaults.set(newValue, forKey: "server") }
    }
    static var pushToken: String? {
        get { defaults.string(forKey: "pushToken") }
        set { defaults.set(newValue, forKey: "pushToken") }
    }
}
