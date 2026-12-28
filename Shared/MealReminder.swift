import Foundation
import UserNotifications

/// Learns when meals are usually logged and nudges 15 minutes before, so
/// glucose gets checked (and insulin timed) before eating. Only habits that
/// repeat on several days count, and a meal already logged around that time
/// today cancels the nudge.
enum MealReminder {
    static let lookbackDays = 28
    /// A habit: meals within this many minutes of each other…
    static let clusterMinutes = 45
    /// …on at least this many different days.
    static let minimumDays = 5
    static let leadMinutes = 15
    static let maximumTimes = 4
    /// A meal logged this long before or after the usual time counts as "eaten".
    static let eatenBefore: TimeInterval = 90 * 60
    static let eatenAfter: TimeInterval = 60 * 60
    private static let idPrefix = "meal-"

    /// Usual meal times as minutes after midnight, earliest first.
    static func usualTimes(_ events: [LoggedEvent], now: Date = .now, calendar: Calendar = .current) -> [Int] {
        let since = now.addingTimeInterval(-Double(lookbackDays) * 86_400)
        var meals = events
            .filter { $0.kind == .meal && $0.text != LowTreatment.eventText && $0.date > since && $0.date <= now }
            .map { (minute: minuteOfDay($0.date, calendar), day: calendar.startOfDay(for: $0.date)) }
        var result: [Int] = []
        while result.count < maximumTimes, !meals.isEmpty {
            // The densest window (by distinct days) around any logged meal.
            var best: [(minute: Int, day: Date)] = []
            for m in meals {
                let near = meals.filter { circularDistance($0.minute, m.minute) <= clusterMinutes }
                if Set(near.map(\.day)).count > Set(best.map(\.day)).count { best = near }
            }
            guard Set(best.map(\.day)).count >= minimumDays else { break }
            result.append(circularMedian(best.map(\.minute)))
            let taken = Set(best.map { "\($0.minute)|\($0.day.timeIntervalSince1970)" })
            meals.removeAll { taken.contains("\($0.minute)|\($0.day.timeIntervalSince1970)") }
        }
        return result.sorted()
    }

    /// Reminder times in the next 24 hours: before each usual time, unless
    /// that time's meal is already logged, it's in quiet hours, or it's passed.
    static func upcoming(times: [Int], events: [LoggedEvent], now: Date = .now,
                         calendar: Calendar = .current) -> [(fire: Date, meal: Date)] {
        let today = calendar.startOfDay(for: now)
        var result: [(fire: Date, meal: Date)] = []
        for dayOffset in 0...1 {
            guard let day = calendar.date(byAdding: .day, value: dayOffset, to: today) else { continue }
            for t in times {
                guard let meal = calendar.date(byAdding: .minute, value: t, to: day) else { continue }
                let fire = meal.addingTimeInterval(-Double(leadMinutes) * 60)
                guard fire > now, fire <= now.addingTimeInterval(86_400), !UserSettings.isQuietTime(fire) else { continue }
                let eaten = events.contains {
                    $0.kind == .meal && $0.text != LowTreatment.eventText
                        && $0.date >= meal.addingTimeInterval(-eatenBefore) && $0.date <= meal.addingTimeInterval(eatenAfter)
                }
                if !eaten { result.append((fire, meal)) }
            }
        }
        return result
    }

    /// Replaces the pending reminders. Call after refreshes and after logging.
    static func sync(now: Date = .now) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(idPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        guard UserSettings.mealReminders, CredentialStore.credentials != nil else { return }
        let events = EventStore.load()
        let calendar = Calendar.current
        for (fire, meal) in upcoming(times: usualTimes(events, now: now), events: events, now: now) {
            let content = UNMutableNotificationContent()
            content.title = L("Meal time soon")
            var body = L("You usually eat around \(meal.formatted(date: .omitted, time: .shortened)). Check your glucose before eating")
            if let snapshot = ReadingCache.load(), !snapshot.isStale(at: now) {
                body += L(" (last \(AppGroup.unit.format(snapshot.current.mgdl)) \(snapshot.current.trend.arrow))")
            }
            content.body = body + L(" and log the meal.")
            content.sound = .default
            content.threadIdentifier = "glucose"
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            let id = idPrefix + String(Int(meal.timeIntervalSince1970))
            try? await center.add(UNNotificationRequest(
                identifier: id, content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)))
        }
    }

    // MARK: Helpers

    static func minuteOfDay(_ date: Date, _ calendar: Calendar) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// Minutes apart on a 24-hour clock (23:50 and 00:10 are 20 apart).
    static func circularDistance(_ a: Int, _ b: Int) -> Int {
        let d = abs(a - b) % 1440
        return min(d, 1440 - d)
    }

    /// Median that handles a cluster spanning midnight.
    static func circularMedian(_ minutes: [Int]) -> Int {
        let anchor = minutes[0]
        let unwrapped = minutes.map { m -> Int in
            var x = m
            if x - anchor > 720 { x -= 1440 } else if anchor - x > 720 { x += 1440 }
            return x
        }.sorted()
        let median = unwrapped[unwrapped.count / 2]
        // Round to 5 minutes so "around 12:32" reads as "around 12:30".
        return ((Int((Double(median) / 5).rounded()) * 5) % 1440 + 1440) % 1440
    }
}
