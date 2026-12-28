import Foundation

/// Keeps each followed person's data while another is shown. The app always
/// reads and writes the usual places for whoever is shown now; switching
/// moves the last person's files and keys aside, into `people/<id>/` and one
/// defaults entry, and brings the next person's back.
enum PersonData {
    /// Files in the App Group folder that belong to the person shown.
    static let files = ["history.json", "archive.bin", "events.json", "daily.json"]
    /// App Group defaults keys that belong to the person shown.
    static let keys = [AppGroup.Keys.snapshot, "goal.days", "rings.celebrated",
                       "sensor.lastActivated", SensorReady.shownKey, Fingersticks.key, AlertLog.key, SensorLog.key] + A1cPlan.keys

    private static let stashPrefix = "person."

    static var appRoot: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroup.id)
    }

    /// LibreLinkUp ids are UUIDs, but keep the folder name safe whatever they are.
    static func folderName(_ id: String) -> String {
        String(id.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
    }

    private static func folder(_ id: String, root: URL) -> URL {
        root.appendingPathComponent("people", isDirectory: true)
            .appendingPathComponent(folderName(id), isDirectory: true)
    }

    /// Moves the shown person's data aside under `id`, replacing anything
    /// stashed for them before. The usual places are left empty.
    static func stash(_ id: String, root: URL? = appRoot, defaults: UserDefaults = AppGroup.defaults) {
        if let root {
            let fm = FileManager.default
            let dest = folder(id, root: root)
            try? fm.removeItem(at: dest)
            try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
            for name in files {
                let live = root.appendingPathComponent(name)
                guard fm.fileExists(atPath: live.path) else { continue }
                try? fm.moveItem(at: live, to: dest.appendingPathComponent(name))
            }
        }
        var saved: [String: Any] = [:]
        for key in keys {
            if let value = defaults.object(forKey: key) { saved[key] = value }
            defaults.removeObject(forKey: key)
        }
        defaults.set(saved, forKey: stashPrefix + id)
    }

    /// Brings back what was stashed for `id`, if anything, into the usual
    /// places (which should be empty: stash the last person first).
    static func restore(_ id: String, root: URL? = appRoot, defaults: UserDefaults = AppGroup.defaults) {
        if let root {
            let fm = FileManager.default
            let source = folder(id, root: root)
            for name in files {
                let kept = source.appendingPathComponent(name)
                guard fm.fileExists(atPath: kept.path) else { continue }
                let live = root.appendingPathComponent(name)
                try? fm.removeItem(at: live)
                try? fm.moveItem(at: kept, to: live)
            }
            try? fm.removeItem(at: source)
        }
        if let saved = defaults.dictionary(forKey: stashPrefix + id) {
            for (key, value) in saved where keys.contains(key) { defaults.set(value, forKey: key) }
        }
        defaults.removeObject(forKey: stashPrefix + id)
    }

    /// Whether anything is kept for `id`.
    static func hasStash(_ id: String, root: URL? = appRoot, defaults: UserDefaults = AppGroup.defaults) -> Bool {
        if defaults.object(forKey: stashPrefix + id) != nil { return true }
        guard let root else { return false }
        return files.contains { FileManager.default.fileExists(atPath: folder(id, root: root).appendingPathComponent($0).path) }
    }

    /// Everything kept for people not shown: on sign-out.
    static func removeAll(root: URL? = appRoot, defaults: UserDefaults = AppGroup.defaults) {
        if let root { try? FileManager.default.removeItem(at: root.appendingPathComponent("people", isDirectory: true)) }
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(stashPrefix) {
            defaults.removeObject(forKey: key)
        }
    }
}
