import Foundation
import UserNotifications

/// A nudge to enter the result after the next lab date, and one more a week
/// later if it still isn't in. Booked only while a next lab date is set, and
/// dropped as soon as a lab from around that date is added.
enum A1cReminder {
    struct Reminder: Equatable {
        let id: String
        let date: Date
        let title: String
        let body: String
    }

    static let ids = ["a1c-lab-1", "a1c-lab-2"]
    /// Set on the notification, so a tap opens the lab entry.
    static let userInfoKey = "a1cLab"
    /// A tap waits here until the app's screens are up.
    static let pendingKey = "a1c.openLab"
    /// Days after the lab: results usually take a day or two.
    static let afterDays = [2, 9]
    /// A lab entered up to this many days before the planned date still counts as that lab.
    static let earlyDays = 7

    /// True until a lab from around `nextLab` (or later) has been added.
    static func resultMissing(nextLab: Date, labs: [A1cLab], calendar: Calendar = .current) -> Bool {
        guard let earliest = calendar.date(byAdding: .day, value: -earlyDays, to: calendar.startOfDay(for: nextLab))
        else { return false }
        return !labs.contains { $0.date >= earliest }
    }

    static func reminders(nextLab: Date?, labs: [A1cLab], now: Date, calendar: Calendar = .current) -> [Reminder] {
        guard let nextLab, resultMissing(nextLab: nextLab, labs: labs, calendar: calendar) else { return [] }
        let day = calendar.startOfDay(for: nextLab)
        let dateText = nextLab.formatted(.dateTime.month(.abbreviated).day())
        return zip(ids, afterDays).compactMap { id, after -> Reminder? in
            guard let base = calendar.date(byAdding: .day, value: after, to: day),
                  let date = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: base) else { return nil }
            return Reminder(id: id, date: date,
                            title: after == afterDays[0] ? L("Got your A1c result?") : L("A1c result still missing"),
                            body: L("Add your \(dateText) lab so the estimate matches it."))
        }
        .filter { $0.date > now }
    }

    /// Run when the lab list or the next lab date changes, and on refresh.
    static func sync(now: Date = .now) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        for r in reminders(nextLab: A1cPlan.nextLab, labs: A1cPlan.labs, now: now) {
            let content = UNMutableNotificationContent()
            content.title = r.title
            content.body = r.body
            content.threadIdentifier = "a1c"
            content.userInfo = [userInfoKey: true]
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: r.date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: r.id, content: content, trigger: trigger))
        }
    }
}
