import Foundation
import UserNotifications

/// The 15/15 rule: after treating a low with fast carbs, recheck in 15 minutes.
/// "Treated" logs the carbs, quiets the Low and Predicted low alerts until the
/// recheck (never Urgent low), and schedules a recheck notification. A later
/// refresh replaces that notification with the actual result when it can.
enum LowTreatment {
    /// Marks carbs logged through this helper, so meal analysis can skip them.
    static let eventText = "Low treatment"
    static let notificationId = "low-recheck"
    /// A reading only counts as the recheck if it was taken at least this long
    /// after treating (allowing for a reading just before the recheck time).
    static let readingSlack: TimeInterval = 3 * 60
    /// Give up waiting for a recheck reading after this long past the recheck.
    static let giveUpAfter: TimeInterval = 15 * 60

    private static let startedKey = "treatment.startedAt"
    private static let eventKey = "treatment.eventId"

    #if DEBUG
    private static let demoStart = Date.now.addingTimeInterval(-5 * 60)
    #endif

    struct Active: Equatable {
        let startedAt: Date
        let recheckAt: Date
        let eventId: UUID?
    }

    static var active: Active? {
        #if DEBUG
        // TREATMENT_DEMO=1: a treatment started 5 min before launch; =0: none.
        switch ProcessInfo.processInfo.environment["TREATMENT_DEMO"] {
        case "1":
            return Active(startedAt: demoStart,
                          recheckAt: demoStart.addingTimeInterval(Double(UserSettings.recheckMinutes) * 60), eventId: nil)
        case "0": return nil
        default: break
        }
        #endif
        let d = AppGroup.defaults
        guard let started = d.object(forKey: startedKey) as? Date else { return nil }
        return Active(startedAt: started,
                      recheckAt: started.addingTimeInterval(Double(UserSettings.recheckMinutes) * 60),
                      eventId: d.string(forKey: eventKey).flatMap(UUID.init(uuidString:)))
    }

    enum Outcome: Equatable {
        case wait
        case stillLow(Double)
        case recovered(Double)
        /// No reading came in after treating; the scheduled reminder already went out.
        case noData
    }

    static func outcome(startedAt: Date, recheckAt: Date, now: Date, current: GlucoseReading, low: Double) -> Outcome {
        guard now >= recheckAt else { return .wait }
        guard current.date >= recheckAt.addingTimeInterval(-readingSlack) else {
            return now >= recheckAt.addingTimeInterval(giveUpAfter) ? .noData : .wait
        }
        return current.mgdl < low ? .stillLow(current.mgdl) : .recovered(current.mgdl)
    }

    /// Logs the carbs, starts the recheck and returns the logged event.
    @discardableResult
    static func start(carbs: Double, at date: Date = .now) async -> LoggedEvent {
        let event = LoggedEvent(date: date, kind: .meal, amount: carbs, text: eventText)
        var events = EventStore.load()
        events.append(event)
        EventStore.save(events)

        let minutes = UserSettings.recheckMinutes
        let defaults = AppGroup.defaults
        defaults.set(date, forKey: startedKey)
        defaults.set(event.id.uuidString, forKey: eventKey)
        AlertManager.snooze(.low, minutes: minutes)
        AlertManager.snooze(.predictedLow, minutes: minutes)
        AlertLog.respond(.treated, to: nil, now: date)

        let content = UNMutableNotificationContent()
        content.title = L("Time to recheck")
        content.body = L("\(minutes) min since you treated a low. Check your glucose; if it's still low, treat again.")
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        content.threadIdentifier = "glucose"
        content.categoryIdentifier = GlucoseAlert.low.categoryId
        content.userInfo = ["alert": GlucoseAlert.low.rawValue]
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: Double(minutes) * 60, repeats: false)
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: notificationId, content: content, trigger: trigger))
        Diagnostics.log(.info, L("Low treated with \(Int(carbs)) g · recheck at \(date.addingTimeInterval(Double(minutes) * 60).formatted(date: .omitted, time: .shortened))"))
        return event
    }

    /// Undo a mis-tap: removes the logged carbs and the recheck, and lifts the
    /// alert snooze. Returns the id of the removed event.
    @discardableResult
    static func cancel() -> UUID? {
        let id = active?.eventId
        if let id {
            EventStore.save(EventStore.load().filter { $0.id != id })
        }
        finish(liftSnooze: true)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [notificationId])
        Diagnostics.log(.info, L("Low treatment cancelled"))
        return id
    }

    /// Run on every refresh: once the recheck is due, post the result.
    static func check(_ snapshot: GlucoseSnapshot, now: Date = .now) async {
        guard let active else { return }
        let result = outcome(startedAt: active.startedAt, recheckAt: active.recheckAt, now: now,
                             current: snapshot.current, low: snapshot.targetLow)
        let unit = AppGroup.unit
        let value = { (mgdl: Double) in "\(unit.format(mgdl)) \(unit.label) \(snapshot.current.trend.arrow)" }
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.threadIdentifier = "glucose"
        switch result {
        case .wait:
            return
        case .noData:
            finish(liftSnooze: false)
            Diagnostics.log(.info, L("Low recheck: no new reading after treating"))
            return
        case .stillLow(let mgdl):
            content.title = L("Still low · \(value(mgdl))")
            content.body = L("Sensor readings lag behind. Confirm with a meter and treat again if needed.")
            content.sound = .default
            content.interruptionLevel = .timeSensitive
            content.categoryIdentifier = GlucoseAlert.low.categoryId
            content.userInfo = ["alert": GlucoseAlert.low.rawValue]
            // Normal low alerts take over again.
            finish(liftSnooze: true)
            Diagnostics.log(.alert, L("Low recheck: still low · \(unit.format(mgdl))"))
        case .recovered(let mgdl):
            content.title = L("Back above \(unit.format(snapshot.targetLow)) · \(value(mgdl))")
            content.body = L("Treatment worked. Keep an eye on it if insulin is still active.")
            finish(liftSnooze: false)
            Diagnostics.log(.info, L("Low recheck: recovered · \(unit.format(mgdl))"))
        }
        center.removePendingNotificationRequests(withIdentifiers: [notificationId])
        try? await center.add(UNNotificationRequest(identifier: notificationId, content: content, trigger: nil))
    }

    private static func finish(liftSnooze: Bool) {
        let defaults = AppGroup.defaults
        defaults.removeObject(forKey: startedKey)
        defaults.removeObject(forKey: eventKey)
        if liftSnooze {
            AlertManager.clearSnooze(.low)
            AlertManager.clearSnooze(.predictedLow)
        }
    }

    static func clear() { finish(liftSnooze: true) }

    // MARK: Expected recovery

    /// Rough rule of thumb: each gram of fast carbs lifts glucose about
    /// 3 mg/dL. Only for the picture; real responses vary a lot.
    static let mgdlPerGram = 3.0

    struct PathPoint: Equatable { let date: Date; let mgdl: Double }

    /// The climb you might expect from `startMgdl` after `carbs` grams, as an
    /// S-curve that reaches the full rise at the recheck time. One point a minute.
    static func expectedPath(from start: Date, startMgdl: Double, carbs: Double, recheckAt: Date) -> [PathPoint] {
        let total = recheckAt.timeIntervalSince(start)
        guard total > 0 else { return [] }
        let rise = max(carbs, 0) * mgdlPerGram
        let steps = max(Int(total / 60), 1)
        return (0...steps).map { i in
            let x = Double(i) / Double(steps)
            let eased = x * x * (3 - 2 * x)
            return PathPoint(date: start.addingTimeInterval(total * x), mgdl: startMgdl + rise * eased)
        }
    }

    /// Where the expected path is at `date` (clamped to its ends).
    /// How far the reading has climbed back from where it was when treated,
    /// 0 at the starting value and 1 at the low limit: the tide in the dial.
    /// nil without a reading near the start.
    static func recovery(startedAt: Date, readings: [GlucoseReading], current: Double, low: Double) -> Double? {
        // The reading closest to the treatment, within 10 minutes of it.
        guard let first = readings
            .filter({ abs($0.date.timeIntervalSince(startedAt)) <= 10 * 60 })
            .min(by: { abs($0.date.timeIntervalSince(startedAt)) < abs($1.date.timeIntervalSince(startedAt)) })
        else { return nil }
        guard first.mgdl < low else { return current >= low ? 1 : 0 }
        return min(max((current - first.mgdl) / (low - first.mgdl), 0), 1)
    }

    static func expected(at date: Date, on path: [PathPoint]) -> PathPoint? {
        guard let first = path.first, let last = path.last else { return nil }
        if date <= first.date { return first }
        if date >= last.date { return last }
        return path.last { $0.date <= date }
    }
}
