import Foundation
import UserNotifications

enum GlucoseAlert: String, CaseIterable {
    case urgentLow, low, predictedLow, high, predictedHigh, fallingFast, risingFast

    var isUrgent: Bool { self == .urgentLow }

    /// Lows (and a fast fall, which often comes before one) still alert during
    /// quiet hours; everything else waits.
    var allowedInQuietHours: Bool { self == .urgentLow || self == .low || self == .predictedLow || self == .fallingFast }

    var isRate: Bool { self == .fallingFast || self == .risingFast }

    /// The ones that still come through quiet hours also break through a Focus
    /// and the Mute button; everything else waits like any other app's notice.
    var interruptionLevel: UNNotificationInterruptionLevel { allowedInQuietHours ? .timeSensitive : .active }

    /// Rate alerts and the predicted high fire while in range, so their cooldown
    /// isn't reset on returning to range (a slope hovering at the threshold
    /// would otherwise alert every few minutes).
    var resetsInRange: Bool { !isRate && self != .predictedHigh }

    /// How long before the same alert can fire again.
    var cooldown: TimeInterval { self == .urgentLow ? 10 * 60 : 30 * 60 }

    /// Snooze choices offered on the notification, in minutes.
    var snoozeOptions: [Int] { isUrgent ? [15] : [30, 60] }

    /// Lows get their own categories so only they offer the "Treated" button.
    var categoryId: String {
        switch self {
        case .urgentLow: return "glucose-urgent"
        case .low: return "glucose-low"
        default: return "glucose-alert"
        }
    }

    /// `minutes`: how far ahead a predicted low or high is.
    func title(_ snapshot: GlucoseSnapshot, unit: GlucoseUnit, minutes: Int? = nil) -> String {
        let value = "\(unit.format(snapshot.current.mgdl)) \(unit.label) \(snapshot.current.trend.arrow)"
        switch self {
        case .urgentLow: return L("Urgent low · \(value)")
        case .low: return L("Low · \(value)")
        case .predictedLow: return L("Low in ~\(minutes ?? 20) min · \(value)")
        case .high: return L("High · \(value)")
        case .predictedHigh: return L("High in ~\(minutes ?? 20) min · \(value)")
        case .fallingFast: return L("Falling fast · \(value)")
        case .risingFast: return L("Rising fast · \(value)")
        }
    }

    /// `rate` in mg/dL per minute, for the fast-change alerts.
    /// `missedMeal`: a recent meal with no insulin logged after it (rises and highs only).
    func body(rate: Double? = nil, unit: GlucoseUnit = .mgdl, afterExercise: Bool = false,
              missedMeal: LoggedEvent? = nil, nightLimit: Double? = nil, insulinOnBoard: Double? = nil) -> String {
        if self == .predictedLow, let insulinOnBoard {
            return LF("Glucose is heading below your target with about %.1f U of insulin still active", insulinOnBoard)
                + (afterExercise ? L(", and after exercise.") : ".")
        }
        if let nightLimit, self == .low || self == .high {
            let base = self == .low ? L("Glucose is below your night limit (\(unit.format(nightLimit)) \(unit.label)).")
                : L("Glucose is above your night limit (\(unit.format(nightLimit)) \(unit.label)).")
            return base + (self == .high ? (missedMeal.map { MissedInsulin.hint(for: $0) } ?? "") : "")
        }
        if self == .predictedLow, afterExercise {
            return L("Glucose is heading below your target, and exercise makes lows likelier for a few hours.")
        }
        let hint = missedMeal.map { MissedInsulin.hint(for: $0) } ?? ""
        if isRate, let rate {
            let perMinute = unit == .mgdl
                ? LF("%.1f mg/dL", abs(rate))
                : LF("%.2f mmol/L", unit.convert(abs(rate)))
            return (self == .fallingFast ? L("Glucose is dropping about \(perMinute) per minute.")
                : L("Glucose is rising about \(perMinute) per minute.")) + hint
        }
        if !hint.isEmpty, self == .risingFast || self == .high || self == .predictedHigh {
            return (self == .high ? L("Glucose is above your target range.")
                    : self == .predictedHigh ? L("Glucose will go above your target soon.") : L("Glucose is rising fast.")) + hint
        }
        switch self {
        case .urgentLow: return L("Glucose is below 55 mg/dL. Treat now and confirm with a meter.")
        case .low: return L("Glucose is below your target range.")
        case .predictedLow: return L("At the current rate glucose will drop below your target soon.")
        case .high: return L("Glucose is above your target range.")
        case .predictedHigh: return L("At the current rate glucose will go above your target soon.")
        case .fallingFast: return L("Glucose is dropping fast.")
        case .risingFast: return L("Glucose is rising fast.")
        }
    }

    /// Haptic pattern played while the app is open, so each
    /// alert can be told apart without looking. Notifications that arrive while
    /// the app is in the background use the system haptic.
    var haptic: [HapticStep] {
        switch self {
        case .urgentLow: return [.failure, .failure, .failure]
        case .low: return [.directionDown, .directionDown]
        case .predictedLow: return [.directionDown, .click]
        case .fallingFast: return [.directionDown, .directionDown, .directionDown]
        case .high: return [.directionUp, .directionUp]
        case .predictedHigh: return [.directionUp, .click]
        case .risingFast: return [.directionUp, .directionUp, .directionUp]
        }
    }

    /// Seconds between the steps of `haptic`: quick taps for the fast-change alerts.
    var hapticGap: Double { isRate ? 0.35 : 0.7 }

    var name: String {
        switch self {
        case .urgentLow: return L("Urgent low")
        case .low: return L("Low")
        case .predictedLow: return L("Predicted low")
        case .high: return L("High")
        case .predictedHigh: return L("Predicted high")
        case .fallingFast: return L("Falling fast")
        case .risingFast: return L("Rising fast")
        }
    }
}

/// Mirrors WKHapticType so Shared stays Foundation-only.
enum HapticStep: String, CaseIterable {
    case notification, directionUp, directionDown, failure, success, retry, click
}

/// How fast glucose is changing, for the fast-change alert.
enum RateCheck {
    /// Measured slope over the last 15 minutes (needs 3+ points spanning 10+
    /// minutes), mg/dL per minute. nil when there isn't enough data to fit.
    static func rate(current: GlucoseReading, recent: [GlucoseReading]) -> Double? {
        LowPrediction.fittedSlope(current: current, recent: recent, window: 15 * 60, minimumSpan: 10 * 60)
    }

    /// With a measured rate, compares it to `threshold`. Without one (sparse
    /// background data), only the sensor's own fast arrows count, since the
    /// arrow isn't a number to compare against the threshold.
    static func alert(current: GlucoseReading, recent: [GlucoseReading], threshold: Double)
        -> (alert: GlucoseAlert, rate: Double?)? {
        if let rate = rate(current: current, recent: recent) {
            guard abs(rate) >= threshold else { return nil }
            return (rate < 0 ? .fallingFast : .risingFast, rate)
        }
        switch current.trend {
        case .fallingFast: return (.fallingFast, nil)
        case .risingFast: return (.risingFast, nil)
        default: return nil
        }
    }
}

/// The low/high used for alerts. Normally the target range; with night limits
/// on, separate values during the night hours (quiet hours, or 23–7). Stats and
/// colours keep using the target range.
enum AlertLimits {
    struct Limits: Equatable { let low: Double; let high: Double; let night: Bool }

    static func isNight(_ date: Date, calendar: Calendar = .current) -> Bool {
        let (start, end) = NightSummary.hours
        guard start != end else { return false }
        let hour = calendar.component(.hour, from: date)
        return start < end ? (start..<end).contains(hour) : hour >= start || hour < end
    }

    static func limits(_ snapshot: GlucoseSnapshot, at date: Date,
                       enabled: Bool = UserSettings.nightLimitsEnabled) -> Limits {
        if enabled, isNight(date) {
            return Limits(low: UserSettings.nightLow, high: UserSettings.nightHigh, night: true)
        }
        return Limits(low: snapshot.targetLow, high: snapshot.targetHigh, night: false)
    }
}

/// A meal logged in the last couple of hours with no insulin logged around or
/// after it. Only for people who log insulin at all, so it stays silent for
/// anyone who doesn't use that part of the app.
enum MissedInsulin {
    static let lookback: TimeInterval = 2 * 3600
    /// Insulin this long before the meal still counts as covering it (pre-bolus).
    static let preBolus: TimeInterval = 30 * 60
    static let minimumCarbs = 15.0
    /// "Logs insulin" means at least one insulin entry in this period.
    static let usageWindow: TimeInterval = 14 * 86_400

    static func meal(_ events: [LoggedEvent], at date: Date) -> LoggedEvent? {
        let insulin = events.filter { $0.kind == .insulin && $0.date <= date }
        guard insulin.contains(where: { date.timeIntervalSince($0.date) <= usageWindow }) else { return nil }
        let meals = events.filter {
            $0.kind == .meal && $0.text != LowTreatment.eventText && ($0.amount ?? 0) >= minimumCarbs
                && $0.date <= date && date.timeIntervalSince($0.date) <= lookback
        }
        return meals.last { meal in
            !insulin.contains { $0.date >= meal.date.addingTimeInterval(-preBolus) }
        }
    }

    static func hint(for meal: LoggedEvent) -> String {
        let time = meal.date.formatted(date: .omitted, time: .shortened)
        guard let grams = meal.amount else { return L(" No insulin logged for the meal at \(time).") }
        return L(" No insulin logged for the \(Int(grams.rounded())) g meal at \(time).")
    }
}

/// Projects the recent trend forward to warn before a low.
enum LowPrediction {
    /// Warn when the projection crosses the target low within this many minutes.
    static let horizon = 20.0
    /// During and after exercise: look further ahead and react to a gentler fall.
    /// Exercise only ever makes the prediction more sensitive, never less.
    static let exerciseHorizon = 30.0
    static let minimumFall = -1.0
    static let exerciseMinimumFall = -0.6

    /// Rate of change in mg/dL per minute: a least-squares fit over the last
    /// 30 minutes when there's enough data, otherwise the sensor's trend arrow.
    static func slope(current: GlucoseReading, recent: [GlucoseReading]) -> Double? {
        if let fitted = fittedSlope(current: current, recent: recent) { return fitted }
        switch current.trend {
        case .fallingFast: return -2.5
        case .falling: return -1.5
        case .rising: return 1.5
        case .risingFast: return 2.5
        case .stable: return 0
        case .unknown: return nil
        }
    }

    /// Least-squares slope over `seconds` before the current reading, or nil
    /// without 3+ points spanning at least `minimumSpan`.
    static func fittedSlope(current: GlucoseReading, recent: [GlucoseReading],
                            window seconds: TimeInterval = 30 * 60, minimumSpan: TimeInterval = 10 * 60) -> Double? {
        let window = recent.filter {
            $0.date <= current.date && current.date.timeIntervalSince($0.date) <= seconds
        } + [current]
        var byMinute: [Int: GlucoseReading] = [:]
        for r in window { byMinute[Int(r.date.timeIntervalSince1970 / 60)] = r }
        let points = byMinute.values.map { (x: $0.date.timeIntervalSince(current.date) / 60, y: $0.mgdl) }
        if points.count >= 3, let minX = points.map(\.x).min(), minX <= -minimumSpan / 60 {
            let n = Double(points.count)
            let mx = points.map(\.x).reduce(0, +) / n
            let my = points.map(\.y).reduce(0, +) / n
            let sxx = points.reduce(0) { $0 + ($1.x - mx) * ($1.x - mx) }
            let sxy = points.reduce(0) { $0 + ($1.x - mx) * ($1.y - my) }
            if sxx > 0 { return sxy / sxx }
        }
        return nil
    }

    /// Minutes until the projected value crosses `low`, if that's within the
    /// horizon. `exercise` widens the horizon and lowers the fall needed.
    static func minutesToLow(current: GlucoseReading, recent: [GlucoseReading], low: Double,
                             exercise: Bool = false) -> Int? {
        guard current.mgdl >= low,
              let slope = slope(current: current, recent: recent),
              slope <= (exercise ? exerciseMinimumFall : minimumFall) else { return nil }
        let minutes = (current.mgdl - low) / -slope
        return minutes <= (exercise ? exerciseHorizon : horizon) ? max(1, Int(minutes.rounded())) : nil
    }

    /// A rise at least this fast (mg/dL per minute) counts toward a high.
    static let minimumRise = 1.0

    /// Minutes until the projected value crosses `high`, if that's within the
    /// horizon: the same slope as the low warning, the other way.
    static func minutesToHigh(current: GlucoseReading, recent: [GlucoseReading], high: Double) -> Int? {
        guard current.mgdl <= high,
              let slope = slope(current: current, recent: recent),
              slope >= minimumRise else { return nil }
        let minutes = (high - current.mgdl) / slope
        return minutes <= horizon ? max(1, Int(minutes.rounded())) : nil
    }
}

/// Where glucose is heading over the next half hour, drawn on the chart as a
/// dashed line with a band that widens with time and with how fast it's moving.
/// Uses the same slope as the low warning so the two always agree.
enum Forecast {
    struct Point: Equatable {
        let date: Date
        let mgdl: Double
        let low: Double
        let high: Double
    }

    static let minutes = 30.0
    /// No projection from a reading this old: the trend no longer means much.
    static let maximumAge: TimeInterval = 15 * 60

    /// Points every 5 minutes from the current reading, or nil without a trend.
    static func path(current: GlucoseReading, recent: [GlucoseReading], now: Date = .now,
                     minutes: Double = minutes) -> [Point]? {
        guard now.timeIntervalSince(current.date) <= maximumAge,
              let slope = LowPrediction.slope(current: current, recent: recent) else { return nil }
        return stride(from: 0.0, through: minutes, by: 5).map { t in
            let mid = clamp(current.mgdl + slope * t)
            let spread = 3 + 0.35 * t + 0.35 * abs(slope) * t
            return Point(date: current.date.addingTimeInterval(t * 60), mgdl: mid,
                         low: clamp(mid - spread), high: clamp(mid + spread))
        }
    }

    private static func clamp(_ v: Double) -> Double { min(max(v, 40), 400) }
}

/// Exercise makes lows likelier during it and for hours afterwards.
enum ExerciseEffect {
    /// How long after the end of exercise the prediction stays more sensitive.
    static let afterHours = 2.0

    /// The exercise affecting `date`: it started at or before `date` and ended
    /// (start + duration) less than `afterHours` before it. Logged exercise
    /// without a duration counts as 30 minutes.
    static func active(_ events: [LoggedEvent], at date: Date) -> LoggedEvent? {
        events.last { e in
            guard e.kind == .exercise, e.date <= date else { return false }
            let end = e.date.addingTimeInterval((e.amount ?? 30) * 60)
            return date.timeIntervalSince(end) < afterHours * 3600
        }
    }

    /// Whether the setting is on and logged or imported exercise affects `date`.
    static func isActive(at date: Date, events: [LoggedEvent]? = nil) -> Bool {
        UserSettings.exerciseAware && active(events ?? EventStore.load(), at: date) != nil
    }
}

/// Logged insulin still working: like exercise, it makes a low likelier, so
/// the prediction gets the same wider horizon and gentler-fall trigger.
enum InsulinEffect {
    /// Below this much active insulin, don't change anything.
    static let minimumOnBoard = 1.0

    /// Active insulin in units when the setting is on and it's at least
    /// `minimumOnBoard`, otherwise nil.
    static func onBoard(at date: Date, events: [LoggedEvent]? = nil,
                        enabled: Bool = UserSettings.insulinAware) -> Double? {
        guard enabled else { return nil }
        let units = OnBoard.insulin(events ?? EventStore.load(), at: date, durationHours: UserSettings.insulinHours)
        return units >= minimumOnBoard ? units : nil
    }
}

/// What makes a low likelier right now, for the low prediction.
struct LowRisk: Equatable {
    let exercise: Bool
    /// Active insulin (units), when it's enough to matter.
    let insulin: Double?
    var sensitive: Bool { exercise || insulin != nil }

    static let none = LowRisk(exercise: false, insulin: nil)

    static func at(_ date: Date, events: [LoggedEvent]? = nil) -> LowRisk {
        let events = events ?? EventStore.load()
        return LowRisk(exercise: ExerciseEffect.isActive(at: date, events: events),
                       insulin: InsulinEffect.onBoard(at: date, events: events))
    }
}

/// Posts local notifications when a reading crosses the targets. Runs whenever
/// the app refreshes (foreground polling, close watch, or background refresh).
enum AlertManager {
    static let urgentLowMgdl = 55.0
    private static let notificationId = "glucose-alert"

    static func requestAuthorization() async {
        #if DEBUG
        // NO_PROMPT=1: layout screenshots on fresh simulators, without the permission sheet.
        if ProcessInfo.processInfo.environment["NO_PROMPT"] == "1" { return }
        #endif
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    static let treatedAction = "treated"

    /// Snooze buttons on the notifications, plus "Treated" on lows. Call again
    /// when the treatment carbs setting changes, since the button shows them.
    static func registerCategories() {
        func category(_ id: String, minutes: [Int], treated: Bool = false) -> UNNotificationCategory {
            var actions = minutes.map {
                UNNotificationAction(identifier: "snooze-\($0)", title: $0 < 60 ? L("Snooze \($0) min") : L("Snooze \($0 / 60) h"))
            }
            if treated {
                actions.insert(UNNotificationAction(identifier: treatedAction,
                                                    title: L("Treated · \(Int(UserSettings.treatmentCarbs)) g")), at: 0)
            }
            return UNNotificationCategory(identifier: id, actions: actions, intentIdentifiers: [])
        }
        UNUserNotificationCenter.current().setNotificationCategories([
            category("glucose-alert", minutes: [30, 60]),
            category("glucose-low", minutes: [30, 60], treated: true),
            category("glucose-urgent", minutes: [15], treated: true),
            FollowAlert.category(),
            SensorSite.category(),
        ])
    }

    /// Handles a notification button. Returns the treatment event if "Treated"
    /// was tapped. Snoozing a low also covers the predicted low.
    @discardableResult
    static func handle(action: String, userInfo: [AnyHashable: Any]) async -> LoggedEvent? {
        if action == treatedAction {
            return await LowTreatment.start(carbs: UserSettings.treatmentCarbs)
        }
        guard action.hasPrefix("snooze-"),
              let minutes = Int(action.dropFirst("snooze-".count)),
              let raw = userInfo["alert"] as? String,
              let alert = GlucoseAlert(rawValue: raw) else { return nil }
        snooze(alert, minutes: minutes)
        AlertLog.respond(.snoozed, to: alert)
        if alert == .low { snooze(.predictedLow, minutes: minutes) }
        if alert == .high { snooze(.predictedHigh, minutes: minutes) }
        return nil
    }

    static func clearSnooze(_ alert: GlucoseAlert) {
        AppGroup.defaults.removeObject(forKey: "snooze.\(alert.rawValue)")
    }

    static func snooze(_ alert: GlucoseAlert, minutes: Int) {
        AppGroup.defaults.set(Date.now.addingTimeInterval(Double(minutes) * 60), forKey: "snooze.\(alert.rawValue)")
    }

    static func snoozedUntil(_ alert: GlucoseAlert) -> Date? {
        (AppGroup.defaults.object(forKey: "snooze.\(alert.rawValue)") as? Date).flatMap { $0 > .now ? $0 : nil }
    }

    static func alert(for snapshot: GlucoseSnapshot, recent: [GlucoseReading], exercise: Bool = false,
                      rising: Bool = UserSettings.risingAlertsEnabled,
                      predictHigh: Bool = UserSettings.highAlertsEnabled && UserSettings.predictedHighAlertsEnabled)
        -> (alert: GlucoseAlert, minutes: Int?, rate: Double?)? {
        let value = snapshot.current.mgdl
        let limits = AlertLimits.limits(snapshot, at: snapshot.current.date)
        if value < urgentLowMgdl { return (.urgentLow, nil, nil) }
        if value < limits.low { return (.low, nil, nil) }
        if UserSettings.predictiveAlertsEnabled,
           let minutes = LowPrediction.minutesToLow(current: snapshot.current, recent: recent,
                                                    low: limits.low, exercise: exercise) {
            return (.predictedLow, minutes, nil)
        }
        let fast = (UserSettings.rateAlertsEnabled
            ? RateCheck.alert(current: snapshot.current, recent: recent, threshold: UserSettings.rateThreshold) : nil)
            .flatMap { rising || $0.alert != .risingFast ? $0 : nil }
        // A fast fall from high matters more than "still high".
        if let fast, fast.alert == .fallingFast { return (.fallingFast, nil, fast.rate) }
        if UserSettings.highAlertsEnabled, value > limits.high { return (.high, nil, nil) }
        // "High in ~12 min" says more than "Rising fast".
        if predictHigh, let minutes = LowPrediction.minutesToHigh(current: snapshot.current, recent: recent, high: limits.high) {
            return (.predictedHigh, minutes, nil)
        }
        if let fast { return (fast.alert, nil, fast.rate) }
        return nil
    }

    /// Posts a notification if needed and returns the alert that was posted.
    @discardableResult
    static func evaluate(_ snapshot: GlucoseSnapshot) async -> GlucoseAlert? {
        guard UserSettings.alertsEnabled, !snapshot.isStale() else { return nil }
        let defaults = AppGroup.defaults

        // No longer high: the next one is a new high, never held.
        if snapshot.current.mgdl <= AlertLimits.limits(snapshot, at: snapshot.current.date).high { HighHold.clear() }

        let risk = LowRisk.at(snapshot.current.date)
        let exercise = risk.exercise
        guard let (alert, minutes, rate) = alert(for: snapshot, recent: HistoryStore.load(), exercise: risk.sensitive) else {
            // Back in range: reset cooldowns so the next excursion alerts right away.
            // Not for rate alerts: they fire in range, so a rate hovering around the
            // threshold would otherwise alert every minute or two.
            let limits = AlertLimits.limits(snapshot, at: snapshot.current.date)
            if GlucoseRange(snapshot.current.mgdl, low: limits.low, high: limits.high) == .inRange {
                GlucoseAlert.allCases.filter(\.resetsInRange).forEach { defaults.removeObject(forKey: key($0)) }
            }
            return nil
        }

        let reading = "\(AppGroup.unit.format(snapshot.current.mgdl)) \(snapshot.current.trend.arrow)"
        let missedMeal = alert == .risingFast || alert == .high || alert == .predictedHigh
            ? MissedInsulin.meal(EventStore.load(), at: snapshot.current.date) : nil
        if let until = snoozedUntil(alert) {
            Diagnostics.log(.alertSkipped, L("\(alert.name) not sent: snoozed until \(until.formatted(date: .omitted, time: .shortened))"))
            return nil
        }
        if UserSettings.isQuietTime(), !alert.allowedInQuietHours {
            Diagnostics.log(.alertSkipped, L("\(alert.name) not sent: quiet hours"))
            return nil
        }
        if let until = AlertMute.until(), !alert.allowedInQuietHours {
            Diagnostics.log(.alertSkipped, L("\(alert.name) not sent: muted until \(until.formatted(date: .omitted, time: .shortened))"))
            return nil
        }
        if FocusHold.isOn(), !alert.allowedInQuietHours {
            Diagnostics.log(.alertSkipped, L("\(alert.name) not sent: held by Focus"))
            return nil
        }
        if let last = defaults.object(forKey: key(alert)) as? Date,
           Date.now.timeIntervalSince(last) < alert.cooldown {
            Diagnostics.log(.alertSkipped, L("\(alert.name) not sent: sent at \(last.formatted(date: .omitted, time: .shortened)), waiting \(Int(alert.cooldown / 60)) min"))
            return nil
        }
        var resumed: String?
        if alert == .high {
            let measured = RateCheck.rate(current: snapshot.current, recent: HistoryStore.load())
            if UserSettings.holdFallingHighs,
               HighHold.isHeld(value: snapshot.current.mgdl, rate: measured,
                               lastSent: defaults.object(forKey: key(.high)) as? Date,
                               lastValue: HighHold.lastValue, now: .now) {
                HighHold.startHolding()
                Diagnostics.log(.alertSkipped, L("\(alert.name) not sent: coming down"))
                return nil
            }
            if HighHold.isHolding { resumed = HighHold.resumed(rate: measured) }
            HighHold.sent(snapshot.current.mgdl)
        }
        defaults.set(Date.now, forKey: key(alert))
        Diagnostics.log(.alert, L("\(alert.name) sent · \(reading)") + (exercise && alert == .predictedLow ? L(" · after exercise") : "")
                        + (risk.insulin != nil && alert == .predictedLow ? LF(" · %.1f U active", risk.insulin!) : "")
                        + (missedMeal != nil ? L(" · no insulin for meal") : ""))

        let content = UNMutableNotificationContent()
        content.title = alert.title(snapshot, unit: AppGroup.unit, minutes: minutes)
        let limits = AlertLimits.limits(snapshot, at: snapshot.current.date)
        content.body = alert.body(rate: rate, unit: AppGroup.unit, afterExercise: exercise, missedMeal: missedMeal,
                                  nightLimit: limits.night ? (alert == .low ? limits.low : alert == .high ? limits.high : nil) : nil,
                                  insulinOnBoard: risk.insulin)
        if let resumed { content.body = resumed + (missedMeal.map { MissedInsulin.hint(for: $0) } ?? "") }
        content.sound = .default
        content.interruptionLevel = alert.interruptionLevel
        content.threadIdentifier = "glucose"
        content.categoryIdentifier = alert.categoryId
        content.userInfo = ["alert": alert.rawValue]
        // Same identifier: a new alert replaces the previous one instead of stacking.
        let request = UNNotificationRequest(identifier: notificationId, content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
        AlertLog.record(alert, mgdl: snapshot.current.mgdl,
                        limit: alert.allowedInQuietHours ? limits.low : limits.high)
        return alert
    }

    private static func key(_ alert: GlucoseAlert) -> String { "lastAlert.\(alert.rawValue)" }
}

/// "No new readings": fires once per outage when the latest reading is older
/// than `after`. Checked on every refresh, including failed ones, so it also
/// covers the watch being unable to reach LibreLinkUp. Sounds during quiet
/// hours too, since a gap overnight is when it matters most.
enum StaleAlert {
    static let after: TimeInterval = 20 * 60
    /// One more alert when the last reading was low and nothing has come since.
    static let repeatAfter: TimeInterval = 40 * 60
    private static let sentKey = "staleAlert.sentFor"
    private static let repeatedKey = "staleAlert.repeatedFor"
    private static let notificationId = "glucose-stale"

    /// Whether an alert should go out for this reading at `now`.
    static func isDue(_ snapshot: GlucoseSnapshot, now: Date, alreadySentFor: Double?) -> Bool {
        guard now.timeIntervalSince(snapshot.current.date) > after else { return false }
        // No point alerting while the sensor is warming up or has ended; the
        // main page already says so.
        if let sensor = snapshot.sensor {
            switch sensor.status(at: now) {
            case .warmingUp: return false
            // Readings after the assumed end mean the sensor outlived it (a
            // 15-day sensor set to 14), so a gap now is a real gap.
            case .expired where snapshot.current.date <= sensor.expires: return false
            case .expired, .active: break
            }
        }
        return alreadySentFor != snapshot.current.date.timeIntervalSince1970
    }

    /// The second alert: only after the first went out for this same reading,
    /// only if that reading was low, and only once.
    static func isRepeatDue(_ snapshot: GlucoseSnapshot, now: Date, alreadySentFor: Double?, repeatedFor: Double?) -> Bool {
        let stamp = snapshot.current.date.timeIntervalSince1970
        guard alreadySentFor == stamp, repeatedFor != stamp,
              snapshot.current.mgdl < snapshot.targetLow,
              now.timeIntervalSince(snapshot.current.date) > repeatAfter else { return false }
        return isDue(snapshot, now: now, alreadySentFor: nil)
    }

    /// What to do with the no-data alert once readings arrive again.
    enum Recovery: Equatable {
        /// Back in range: swap the alert for a quiet note.
        case backInRange
        /// Back low or high. If that alert didn't go out this time (cooldown,
        /// snooze, quiet hours), a note with sound says so instead.
        case backLow, backHigh
    }

    /// Nil while there's nothing to recover from or readings are still missing.
    static func recovery(_ snapshot: GlucoseSnapshot, now: Date, alreadySentFor: Double?) -> Recovery? {
        guard let sent = alreadySentFor, snapshot.current.date.timeIntervalSince1970 > sent,
              !snapshot.isStale(at: now) else { return nil }
        let range = GlucoseRange(snapshot.current.mgdl, low: snapshot.targetLow, high: snapshot.targetHigh)
        switch range {
        case .inRange: return .backInRange
        case .low: return .backLow
        case .high: return .backHigh
        }
    }

    /// The alert title. A last reading out of range is named up front: going
    /// quiet while low is the case that matters most.
    static func title(minutes: Int, snapshot: GlucoseSnapshot) -> String {
        let mgdl = snapshot.current.mgdl
        if mgdl < snapshot.targetLow { return L("No data for \(minutes) min · last reading low") }
        if mgdl > snapshot.targetHigh { return L("No data for \(minutes) min · last reading high") }
        return L("No glucose data for \(minutes) min")
    }

    /// `alertSent`: a low or high alert just went out for this reading.
    static func check(_ snapshot: GlucoseSnapshot?, watchOffline: Bool, alertSent: Bool = false, now: Date = .now) async {
        guard let snapshot, UserSettings.alertsEnabled, UserSettings.staleAlertEnabled else { return }
        let defaults = AppGroup.defaults
        let sentFor = defaults.object(forKey: sentKey) as? Double
        let center = UNUserNotificationCenter.current()
        let unit = AppGroup.unit

        if let recovery = recovery(snapshot, now: now, alreadySentFor: sentFor) {
            defaults.removeObject(forKey: sentKey)
            defaults.removeObject(forKey: repeatedKey)
            center.removeDeliveredNotifications(withIdentifiers: [notificationId])
            Diagnostics.log(.alert, L("Readings back after no-data alert"))
            // The low or high alert itself says it better.
            if recovery != .backInRange && alertSent { return }
            let content = UNMutableNotificationContent()
            content.title = switch recovery {
            case .backInRange: L("Readings are back")
            case .backLow: L("Readings are back · still low")
            case .backHigh: L("Readings are back · still high")
            }
            content.body = "\(unit.format(snapshot.current.mgdl)) \(unit.label) \(snapshot.current.trend.arrow)"
            if recovery == .backInRange { content.interruptionLevel = .passive } else {
                content.sound = .default
                content.interruptionLevel = recovery == .backLow ? .timeSensitive : .active
            }
            content.threadIdentifier = "glucose"
            try? await center.add(UNNotificationRequest(identifier: notificationId, content: content, trigger: nil))
            return
        }

        let first = isDue(snapshot, now: now, alreadySentFor: sentFor)
        let again = !first && isRepeatDue(snapshot, now: now, alreadySentFor: sentFor,
                                          repeatedFor: defaults.object(forKey: repeatedKey) as? Double)
        guard first || again else { return }
        defaults.set(snapshot.current.date.timeIntervalSince1970, forKey: again ? repeatedKey : sentKey)
        Diagnostics.log(.alert, (again ? L("No-data alert repeated") : L("No-data alert sent")) + L(" · last reading \(snapshot.current.date.formatted(date: .omitted, time: .shortened))") + (watchOffline ? L(" · watch offline") : ""))

        let minutes = Int(now.timeIntervalSince(snapshot.current.date) / 60)
        let last = L("Last: \(unit.format(snapshot.current.mgdl)) \(unit.label) at \(snapshot.current.date.formatted(date: .omitted, time: .shortened)).")
        let content = UNMutableNotificationContent()
        content.title = title(minutes: minutes, snapshot: snapshot)
        if again {
            content.body = L("Still no readings since a low. Check with a fingerstick if you can. \(last)")
        } else if let problem = ConnectionHealth.problem, problem != .network {
            content.body = "\(problem.title). \(problem.message) \(last)"
        } else {
            content.body = watchOffline
                ? L("The watch can't reach LibreLinkUp. \(last)")
                : L("The sensor or phone stopped sending readings. \(last)")
        }
        content.sound = .default
        // A gap is when a low can go unseen: through a Focus too.
        content.interruptionLevel = .timeSensitive
        content.threadIdentifier = "glucose"
        let request = UNNotificationRequest(identifier: notificationId, content: content, trigger: nil)
        try? await center.add(request)
    }
}
