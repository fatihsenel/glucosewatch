import Foundation
import UserNotifications

/// Lows that keep coming at about the same time: on 3 or more of the last 5
/// days. Books one heads-up shortly before that time, and stops by itself
/// once the lows do. Likely pressure lows don't count.
enum RepeatLow {
    static let days = 5
    static let minimumDays = 3
    /// Lows within this many minutes of each other are "the same time".
    static let window = 45
    static let lead: TimeInterval = 30 * 60
    /// Two lows closer than this are the same day's (or night's), even across midnight.
    static let sameDay: TimeInterval = 12 * 3600
    static let notificationId = "repeat-low"

    struct Finding: Equatable {
        /// Usual time, minutes after midnight.
        let minute: Int
        /// On how many of the last `days` days.
        let count: Int
    }

    struct Reminder: Equatable {
        let fire: Date
        /// The time the lows usually come.
        let usual: Date
        /// Moved ahead of the night, so it doesn't wake anyone.
        let beforeNight: Bool
    }

    static func find(readings: [GlucoseReading], low: Double, events: [LoggedEvent], now: Date = .now,
                     calendar: Calendar = .current,
                     isNight: (Date) -> Bool = PressureLow.isNight) -> Finding? {
        let since = now.addingTimeInterval(-Double(days) * 86_400)
        let recent = readings.filter { $0.date > since && $0.date <= now }
        let real = PressureLow.removing(PressureLow.episodes(recent, low: low, events: events, isNight: isNight), from: recent)
        let lows = GlucoseStats.lowEpisodes(real, low: low).map { date -> (date: Date, minute: Int) in
            let clock = calendar.localClock(date)
            return (date, clock.hour * 60 + clock.minute)
        }
        var best: [(date: Date, minute: Int)] = []
        for l in lows {
            var near: [(date: Date, minute: Int)] = []
            for other in lows where MealReminder.circularDistance(other.minute, l.minute) <= window {
                if let last = near.last, other.date.timeIntervalSince(last.date) < sameDay { continue }
                near.append(other)
            }
            if near.count > best.count { best = near }
        }
        guard best.count >= minimumDays else { return nil }
        return Finding(minute: MealReminder.circularMedian(best.map(\.minute)), count: min(best.count, days))
    }

    /// The next heads-up after `now`: `lead` before the usual time, or that
    /// long before the night starts when it would fall in the night.
    static func reminder(_ finding: Finding, now: Date = .now, night: (start: Int, end: Int) = NightSummary.hours,
                         calendar: Calendar = .current) -> Reminder? {
        func isNight(_ date: Date) -> Bool {
            guard night.start != night.end else { return false }
            let h = calendar.component(.hour, from: date)
            return night.start < night.end ? (night.start..<night.end).contains(h) : h >= night.start || h < night.end
        }
        let today = calendar.startOfDay(for: now)
        for offset in 0...2 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let usual = calendar.date(bySettingHour: finding.minute / 60, minute: finding.minute % 60, second: 0, of: day)
            else { continue }
            var fire = usual.addingTimeInterval(-lead)
            var moved = false
            if isNight(fire) {
                guard let start = calendar.nextDate(after: fire.addingTimeInterval(1), matching: DateComponents(hour: night.start, minute: 0, second: 0),
                                                    matchingPolicy: .nextTime, direction: .backward) else { continue }
                fire = start.addingTimeInterval(-lead)
                moved = true
            }
            if fire > now { return Reminder(fire: fire, usual: usual, beforeNight: moved) }
        }
        return nil
    }

    static func time(_ minute: Int, calendar: Calendar = .current) -> String {
        let date = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: .now) ?? .now
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// For the Patterns card.
    static func text(_ finding: Finding, calendar: Calendar = .current) -> String {
        L("Low around \(time(finding.minute, calendar: calendar)) on \(finding.count) of the last \(days) days.")
    }

    /// Replaces the booked heads-up. Run on every refresh.
    static func sync(_ snapshot: GlucoseSnapshot?, now: Date = .now) async {
        guard UserSettings.alertsEnabled, UserSettings.repeatLowEnabled, CredentialStore.credentials != nil,
              let snapshot,
              let finding = find(readings: HistoryStore.load(), low: snapshot.targetLow, events: EventStore.load(), now: now),
              let reminder = reminder(finding, now: now) else { cancel(); return }
        let content = UNMutableNotificationContent()
        content.title = L("Lows around \(time(finding.minute))")
        content.body = L("On \(finding.count) of the last \(days) days. ")
            + (reminder.beforeNight ? L("Worth a look at your glucose before bed.") : L("Worth a look at your glucose now."))
        content.sound = .default
        content.threadIdentifier = "glucose"
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fire)
        // Same identifier: replaces the one already booked.
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: notificationId, content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
    }

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [notificationId])
    }
}
