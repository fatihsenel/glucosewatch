import Foundation
import Security

/// Shared between the watch app and the complication extension.
enum AppGroup {
    static let id = "group.com.fatihsenel.glucosewatch"
    static let defaults = UserDefaults(suiteName: id) ?? .standard

    enum Keys {
        static let snapshot = "snapshot"
        static let unit = "unit"
        static let appVersionOverride = "appVersionOverride"
        static let patientId = "patientId"
    }

    static var unit: GlucoseUnit {
        get { GlucoseUnit(rawValue: defaults.string(forKey: Keys.unit) ?? "") ?? .mgdl }
        set { defaults.set(newValue.rawValue, forKey: Keys.unit) }
    }
}

enum ReadingCache {
    static func load() -> GlucoseSnapshot? {
        guard let data = AppGroup.defaults.data(forKey: AppGroup.Keys.snapshot) else { return nil }
        return try? JSONDecoder().decode(GlucoseSnapshot.self, from: data)
    }

    static func save(_ snapshot: GlucoseSnapshot) {
        if let data = try? JSONEncoder().encode(snapshot) {
            AppGroup.defaults.set(data, forKey: AppGroup.Keys.snapshot)
        }
    }

    static func clear() {
        AppGroup.defaults.removeObject(forKey: AppGroup.Keys.snapshot)
    }
}

struct Credentials: Codable, Sendable {
    var email: String
    var password: String

    /// Signing in with the email "demo" switches to generated data.
    var isDemo: Bool { email.lowercased() == "demo" }
}

/// Credentials and the auth token live in the Keychain, in the App Group's
/// access group so the complication can sign in on its own.
enum CredentialStore {
    private static let credentialsKey = "credentials"
    private static let sessionKey = "session"

    static var credentials: Credentials? {
        get { Keychain.get(credentialsKey).flatMap { try? JSONDecoder().decode(Credentials.self, from: $0) } }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                Keychain.set(data, for: credentialsKey)
            } else {
                Keychain.delete(credentialsKey)
            }
        }
    }

    static var session: LibreLinkUpClient.Session? {
        get { Keychain.get(sessionKey).flatMap { try? JSONDecoder().decode(LibreLinkUpClient.Session.self, from: $0) } }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                Keychain.set(data, for: sessionKey)
            } else {
                Keychain.delete(sessionKey)
            }
        }
    }
}

enum Keychain {
    private static let service = "GlucoseWatch"

    private static func query(_ key: String, accessGroup: Bool) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        if accessGroup { q[kSecAttrAccessGroup as String] = AppGroup.id }
        return q
    }

    /// Builds without the App Group entitlement (e.g. unsigned simulator builds)
    /// can't write to the shared access group; fall back to the app's own
    /// keychain there. The complication then can't sign in by itself and relies
    /// on the cached reading.
    private static var useAccessGroup: Bool = {
        var probe = query("__probe", accessGroup: true)
        SecItemDelete(probe as CFDictionary)
        probe[kSecValueData as String] = Data()
        let status = SecItemAdd(probe as CFDictionary, nil)
        SecItemDelete(query("__probe", accessGroup: true) as CFDictionary)
        return status == errSecSuccess
    }()

    @discardableResult
    static func set(_ data: Data, for key: String) -> Bool {
        let q = query(key, accessGroup: useAccessGroup)
        SecItemDelete(q as CFDictionary)
        var add = q
        add[kSecValueData as String] = data
        // Readable after first unlock so background refresh and the complication work.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func get(_ key: String) -> Data? {
        var q = query(key, accessGroup: useAccessGroup)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    static func delete(_ key: String) {
        SecItemDelete(query(key, accessGroup: useAccessGroup) as CFDictionary)
    }
}
