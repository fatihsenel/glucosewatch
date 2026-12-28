import Foundation
import UserNotifications

/// Low alerts for the other people the account follows. Each fetch brings
/// their latest reading with the list of people, so this needs no extra calls.
/// Only lows: the person on the watch face gets the full set of alerts, and
/// highs for someone else are rarely something to act on from a watch.
enum FollowAlert {
    enum Kind: String, Equatable {
        case urgentLow, low

        var cooldown: TimeInterval { self == .urgentLow ? GlucoseAlert.urgentLow.cooldown : GlucoseAlert.low.cooldown }
        var alert: GlucoseAlert { self == .urgentLow ? .urgentLow : .low }
    }

    static let categoryId = "glucose-follow"
    static let showAction = "show-person"
    static let userInfoKey = "follow"
    private static let sentKey = "followAlert.sent"
    private static let snoozeKey = "followAlert.snooze"

    /// The alert a person's reading calls for: urgent below 55, low below their
    /// own target. Nothing for an old reading: a sensor gap isn't a low.
    static func kind(_ person: FollowedPerson, now: Date) -> Kind? {
        guard let reading = person.reading, now.timeIntervalSince(reading.date) <= GlucoseSnapshot.staleAfter else {
            return nil
        }
        if reading.mgdl < AlertManager.urgentLowMgdl { return .urgentLow }
        if reading.mgdl < (person.low ?? 70) { return .low }
        return nil
    }

    /// Who to alert about now. `sent`: when each "id.kind" last went out;
    /// `snoozed`: per person, until when.
    static func due(_ people: [FollowedPerson], shownId: String?, now: Date,
                    sent: [String: Date], snoozed: [String: Date],
                    muted: Set<String> = []) -> [(person: FollowedPerson, kind: Kind)] {
        people.compactMap { person in
            guard person.id != shownId, !muted.contains(person.id), let kind = kind(person, now: now) else { return nil }
            if let until = snoozed[person.id], until > now { return nil }
            if let last = sent[key(person.id, kind)], now.timeIntervalSince(last) < kind.cooldown { return nil }
            return (person, kind)
        }
    }

    static func title(_ person: FollowedPerson, kind: Kind, unit: GlucoseUnit) -> String {
        let first = person.name.split(separator: " ").first.map(String.init) ?? person.name
        let value = person.reading.map { "\(unit.format($0.mgdl)) \(unit.label) \($0.trend.arrow)" } ?? ""
        return "\(first) · \(kind == .urgentLow ? L("Urgent low") : L("Low")) · \(value)"
    }

    static func body(_ person: FollowedPerson, kind: Kind) -> String {
        kind == .urgentLow ? L("\(person.name) is below 55 mg/dL.") : L("\(person.name) is below their target range.")
    }

    /// Posts what's due. Returns whether anything went out, for the haptic.
    @discardableResult
    static func check(now: Date = .now) async -> Bool {
        guard UserSettings.alertsEnabled, UserSettings.othersAlertsEnabled else { return false }
        let people = Following.people
        guard people.count > 1 else { return false }
        let defaults = AppGroup.defaults
        var sent = (defaults.dictionary(forKey: sentKey) as? [String: Date]) ?? [:]
        let snoozed = (defaults.dictionary(forKey: snoozeKey) as? [String: Date]) ?? [:]

        // Back above their low: the next low alerts right away.
        for person in people where kind(person, now: now) == nil {
            sent.removeValue(forKey: key(person.id, .low))
            sent.removeValue(forKey: key(person.id, .urgentLow))
        }
        let due = due(people, shownId: Following.chosenId, now: now, sent: sent, snoozed: snoozed, muted: muted)
        for (person, kind) in due {
            sent[key(person.id, kind)] = now
            let content = UNMutableNotificationContent()
            content.title = title(person, kind: kind, unit: AppGroup.unit)
            content.body = body(person, kind: kind)
            content.sound = .default
            content.interruptionLevel = .timeSensitive
            content.threadIdentifier = "glucose-follow"
            content.categoryIdentifier = categoryId
            content.userInfo = [userInfoKey: person.id]
            Diagnostics.log(.alert, L("\(kind.alert.name) for someone followed sent · \(content.title)"))
            // One notification per person: a new one replaces their last.
            try? await UNUserNotificationCenter.current()
                .add(UNNotificationRequest(identifier: "glucose-follow-\(person.id)", content: content, trigger: nil))
        }
        defaults.set(sent, forKey: sentKey)
        return !due.isEmpty
    }

    private static let mutedKey = "followAlert.muted"

    /// People whose lows don't alert, turned off one by one in the Following list.
    static var muted: Set<String> {
        get { Set(AppGroup.defaults.stringArray(forKey: mutedKey) ?? []) }
        set { AppGroup.defaults.set(Array(newValue).sorted(), forKey: mutedKey) }
    }

    static func snooze(_ id: String, minutes: Int, now: Date = .now) {
        var snoozed = (AppGroup.defaults.dictionary(forKey: snoozeKey) as? [String: Date]) ?? [:]
        snoozed = snoozed.filter { $0.value > now }
        snoozed[id] = now.addingTimeInterval(Double(minutes) * 60)
        AppGroup.defaults.set(snoozed, forKey: snoozeKey)
    }

    static func category() -> UNNotificationCategory {
        UNNotificationCategory(identifier: categoryId, actions: [
            UNNotificationAction(identifier: showAction, title: L("Show on watch"), options: .foreground),
            UNNotificationAction(identifier: "snooze-30", title: L("Snooze 30 min")),
            UNNotificationAction(identifier: "snooze-60", title: L("Snooze 1 h")),
        ], intentIdentifiers: [])
    }

    /// A tap on the notification (or "Show on watch") switches to the person;
    /// a snooze quiets only them. Returns the person to switch to.
    static func handle(action: String, userInfo: [AnyHashable: Any]) -> String? {
        guard let id = userInfo[userInfoKey] as? String else { return nil }
        if action.hasPrefix("snooze-"), let minutes = Int(action.dropFirst("snooze-".count)) {
            snooze(id, minutes: minutes)
            return nil
        }
        guard action == showAction || action == UNNotificationDefaultActionIdentifier else { return nil }
        return id
    }

    private static func key(_ id: String, _ kind: Kind) -> String { "\(id).\(kind.rawValue)" }
}
