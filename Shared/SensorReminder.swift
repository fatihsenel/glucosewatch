import Foundation
import UserNotifications

/// Reminders before a sensor ends, and a note when a new one starts. The end
/// reminders are booked as dated notifications as soon as the sensor is seen,
/// so they fire on time even when background refresh is sparse.
enum SensorReminder {
    struct Reminder: Equatable {
        let id: String
        let date: Date
        let title: String
        let body: String
    }

    static let ids = ["sensor-1d", "sensor-2h", "sensor-ended"]
    private static let bookedKey = "sensor.bookedFor"
    private static let activatedKey = "sensor.lastActivated"

    /// The reminders still ahead of `now` for this sensor.
    static func reminders(for sensor: SensorInfo, now: Date, site: SensorSite? = nil) -> [Reminder] {
        let end = sensor.expires
        let time = end.formatted(date: .omitted, time: .shortened)
        let all = [
            Reminder(id: "sensor-1d", date: end.addingTimeInterval(-86_400),
                     title: L("Sensor ends tomorrow at \(time)"),
                     body: L("Have a new sensor ready. Readings stop when it ends.")),
            Reminder(id: "sensor-2h", date: end.addingTimeInterval(-2 * 3600),
                     title: L("Sensor ends in 2 hours"),
                     body: L("Plan the change: a new sensor needs about an hour to warm up.")),
            Reminder(id: "sensor-ended", date: end,
                     title: L("Sensor ended"),
                     body: L("Apply a new sensor.") + (site.map { $0 == .left ? L(" This one was on your left arm.") : L(" This one was on your right arm.") } ?? "")
                        + L(" No-data alerts stay quiet until readings return.")),
        ]
        return all.filter { $0.date > now }
    }

    /// What changed since the last check.
    enum Change: Equatable {
        case none
        /// First time a sensor is seen (or after sign-in): book silently.
        case firstSeen
        /// Same sensor, but its end moved (lifetime setting changed): rebook silently.
        case rebook
        /// A newer sensor replaced the old one.
        case newSensor
    }

    static func change(sensor: SensorInfo, lastActivated: Date?, bookedFor: String?) -> Change {
        guard let lastActivated else { return .firstSeen }
        if sensor.activated > lastActivated.addingTimeInterval(60) { return .newSensor }
        return bookedFor == bookingKey(sensor) ? .none : .rebook
    }

    static func bookingKey(_ sensor: SensorInfo) -> String {
        "\(Int(sensor.activated.timeIntervalSince1970))-\(sensor.lifetimeDays)"
    }

    /// Run on every refresh. Cheap when nothing changed.
    static func sync(_ snapshot: GlucoseSnapshot?, now: Date = .now) async {
        guard let sensor = snapshot?.sensor else { return }
        SensorLog.record(sensor, now: now)
        let defaults = AppGroup.defaults
        let lastActivated = defaults.object(forKey: activatedKey) as? Date
        let change = change(sensor: sensor, lastActivated: lastActivated, bookedFor: defaults.string(forKey: bookedKey))
        guard change != .none else { return }
        defaults.set(sensor.activated, forKey: activatedKey)
        defaults.set(bookingKey(sensor), forKey: bookedKey)

        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        guard UserSettings.sensorReminders else { return }

        let site = SensorLog.load().last { abs($0.activated.timeIntervalSince(sensor.activated)) < 60 }?.site
        for r in reminders(for: sensor, now: now, site: site) {
            let content = UNMutableNotificationContent()
            content.title = r.title
            content.body = r.body
            content.sound = r.id == "sensor-1d" ? nil : .default
            content.threadIdentifier = "sensor"
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: r.date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: r.id, content: content, trigger: trigger))
        }

        if change == .newSensor {
            let content = UNMutableNotificationContent()
            content.title = L("New sensor started")
            switch sensor.status(at: now) {
            case .warmingUp:
                content.body = L("Warming up until \(sensor.warmupEnds.formatted(date: .omitted, time: .shortened)). Ends \(sensor.expires.formatted(.dateTime.weekday(.wide).hour().minute())).")
            default:
                content.body = L("Ends \(sensor.expires.formatted(.dateTime.weekday(.wide).hour().minute())).")
            }
            content.threadIdentifier = "sensor"
            // Buttons to note which arm it's on.
            content.categoryIdentifier = SensorSite.categoryId
            content.userInfo = [SensorSite.userInfoKey: sensor.activated.timeIntervalSince1970]
            try? await center.add(UNNotificationRequest(identifier: "sensor-new", content: content, trigger: nil))
            Diagnostics.log(.info, L("New sensor detected · reminders booked"))
        }
    }

    /// The arm changed: book the reminders again with it.
    static func siteChanged(_ snapshot: GlucoseSnapshot?) async {
        AppGroup.defaults.removeObject(forKey: bookedKey)
        await sync(snapshot)
    }

    /// Reminders off, or signed out: drop what's booked.
    static func cancelAll() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
        AppGroup.defaults.removeObject(forKey: bookedKey)
    }

    static func clear() {
        cancelAll()
        AppGroup.defaults.removeObject(forKey: activatedKey)
    }
}
