import Foundation

/// Someone the LibreLinkUp account follows.
struct FollowedPerson: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    /// Their latest reading, from the same LibreLinkUp call that lists them.
    var reading: GlucoseReading? = nil
    /// Their account's target range.
    var low: Double? = nil
    var high: Double? = nil
}

/// Who the account follows, and which of them the app shows. LibreLinkUp
/// lists everyone; the app shows the one picked in Settings, else the first.
enum Following {
    private static let key = "followed"

    /// Everyone from the last successful fetch.
    static var people: [FollowedPerson] {
        get {
            guard let data = AppGroup.defaults.data(forKey: key) else { return [] }
            return (try? JSONDecoder().decode([FollowedPerson].self, from: data)) ?? []
        }
        set {
            if newValue.isEmpty {
                AppGroup.defaults.removeObject(forKey: key)
            } else if let data = try? JSONEncoder().encode(newValue) {
                AppGroup.defaults.set(data, forKey: key)
            }
        }
    }

    /// The person shown, as an id.
    static var chosenId: String? {
        get { AppGroup.defaults.string(forKey: AppGroup.Keys.patientId) }
        set { AppGroup.defaults.set(newValue, forKey: AppGroup.Keys.patientId) }
    }

    /// The saved choice if it's still followed, else the first.
    static func pick(_ ids: [String], saved: String?) -> String? {
        ids.first { $0 == saved } ?? ids.first
    }

    /// Initials for the watch face, only when following more than one person
    /// (with one, whose reading it is goes without saying). "Sam Taylor" → "ST".
    static func badge(name: String, followed: Int) -> String? {
        guard followed > 1 else { return nil }
        let letters = name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
        return letters.isEmpty ? nil : letters
    }

    /// A name for the list: the account can return people without one.
    static func displayName(_ name: String, index: Int) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? L("Person \(index + 1)") : trimmed
    }
}

/// The two-person complication: who goes on it, in order.
enum FollowingDuo {
    /// The person shown first, then the others in the account's order. The
    /// shown person's reading is the snapshot's when that's newer than the list's.
    static func people(_ people: [FollowedPerson], shownId: String?, current: GlucoseReading?) -> [FollowedPerson] {
        let ordered = people.filter { $0.id == shownId } + people.filter { $0.id != shownId }
        return ordered.map { person in
            guard person.id == shownId, let current,
                  person.reading.map({ current.date >= $0.date }) ?? true else { return person }
            var person = person
            person.reading = current
            return person
        }
    }

    /// "Sam Taylor" → "Sam"; the full name when it's a single word.
    static func firstName(_ name: String) -> String {
        name.split(separator: " ").first.map(String.init) ?? name
    }
}
