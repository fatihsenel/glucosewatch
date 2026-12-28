import Foundation

/// When the glucose widget is worth showing in the Smart Stack on its own
/// (watchOS 26 relevant widgets), even if it was never added to the stack.
/// Workouts and waking up are detected by the system; the moments here come
/// from the latest reading and what's been logged.
enum RelevantMoment: String, CaseIterable, Sendable {
    case workout, wakeup, low, predictedLow, high, fastChange, treatment, meal, backInRange, closeWatch, sensor, bedtime

    var title: String {
        switch self {
        case .workout: return L("Workout")
        case .wakeup: return L("Morning check")
        case .low: return L("Low")
        case .predictedLow: return L("Heading low")
        case .high: return L("High")
        case .fastChange: return L("Changing fast")
        case .treatment: return L("Recheck")
        case .meal: return L("After meal")
        case .backInRange: return L("Back in range")
        case .closeWatch: return L("Watching closely")
        case .sensor: return L("Sensor")
        case .bedtime: return L("Bedtime check")
        }
    }

    var symbol: String {
        switch self {
        case .workout: return "figure.run"
        case .wakeup: return "sun.horizon.fill"
        case .low: return "exclamationmark.triangle.fill"
        case .predictedLow: return "arrow.down.right.circle.fill"
        case .high: return "arrow.up.circle.fill"
        case .fastChange: return "bolt.fill"
        case .treatment: return "timer"
        case .meal: return "fork.knife"
        case .backInRange: return "checkmark.circle.fill"
        case .closeWatch: return "eye.fill"
        case .sensor: return "sensor.fill"
        case .bedtime: return "moon.zzz.fill"
        }
    }
}

struct RelevanceWindow: Equatable, Sendable {
    let moment: RelevantMoment
    let start: Date
    let end: Date
}

enum RelevantMoments {
    /// A glucose state stays relevant this long; the app refreshes the windows
    /// well before then while it keeps getting readings.
    static let stateWindow: TimeInterval = 20 * 60
    static let mealWindow: TimeInterval = 2 * 3600
    /// The countdown stays up a little past the recheck time.
    static let treatmentGrace: TimeInterval = 10 * 60
    /// A sensor's end shows from this long before it…
    static let sensorEndLead: TimeInterval = 3 * 3600
    /// …until a little after, and a new one's warm-up end for this long.
    static let sensorAfter: TimeInterval = 30 * 60
    static let sensorReadyFor: TimeInterval = 20 * 60

    /// Date-based windows at `now`. No glucose state for a stale reading: an old
    /// number shouldn't jump to the top of the stack. Close watch still counts
    /// then, since a lost signal is worth seeing while watching closely.
    /// Each window is its own card, so close watch only stands in when nothing
    /// more specific is going on (and takes the meal's place).
    static func windows(snapshot: GlucoseSnapshot?, recent: [GlucoseReading], events: [LoggedEvent],
                        treatment: LowTreatment.Active?, exercise: Bool = false,
                        closeWatchUntil: Date? = nil, sensor: SensorInfo? = nil,
                        now: Date = .now) -> [RelevanceWindow] {
        var result: [RelevanceWindow] = []
        if let treatment, treatment.recheckAt.addingTimeInterval(treatmentGrace) > now {
            result.append(RelevanceWindow(moment: .treatment, start: treatment.startedAt,
                                          end: treatment.recheckAt.addingTimeInterval(treatmentGrace)))
        }
        if let snapshot, !snapshot.isStale(at: now) {
            if let state = state(snapshot, recent: recent, exercise: exercise) {
                // Only from the reading's time, so it isn't relevant before it happened.
                result.append(RelevanceWindow(moment: state, start: min(snapshot.current.date, now),
                                              end: now.addingTimeInterval(stateWindow)))
            } else if let back = returned(snapshot, recent: recent),
                      now.timeIntervalSince(back.date) < stateWindow {
                // The good news gets its own 20 minutes from the first reading back.
                result.append(RelevanceWindow(moment: .backInRange, start: back.date,
                                              end: back.date.addingTimeInterval(stateWindow)))
            }
        }
        // Sensor windows can lie ahead: the system holds them until then.
        if let sensor {
            if sensor.warmupEnds.addingTimeInterval(sensorReadyFor) > now {
                result.append(RelevanceWindow(moment: .sensor, start: sensor.warmupEnds,
                                              end: sensor.warmupEnds.addingTimeInterval(sensorReadyFor)))
            } else if sensor.expires.addingTimeInterval(sensorAfter) > now {
                result.append(RelevanceWindow(moment: .sensor, start: sensor.expires.addingTimeInterval(-sensorEndLead),
                                              end: sensor.expires.addingTimeInterval(sensorAfter)))
            }
        }
        let closeWatch = closeWatchUntil.flatMap { $0 > now ? $0 : nil }
        if let closeWatch, !result.contains(where: { $0.start <= now && $0.end > now }) {
            result.append(RelevanceWindow(moment: .closeWatch, start: now, end: closeWatch))
        }
        if !result.contains(where: { $0.moment == .closeWatch }), let meal = events.last(where: {
            $0.kind == .meal && $0.text != LowTreatment.eventText && $0.date <= now
                && now.timeIntervalSince($0.date) < mealWindow
        }) {
            result.append(RelevanceWindow(moment: .meal, start: meal.date, end: meal.date.addingTimeInterval(mealWindow)))
        }
        return result
    }

    static func state(_ snapshot: GlucoseSnapshot, recent: [GlucoseReading], exercise: Bool) -> RelevantMoment? {
        let value = snapshot.current.mgdl
        let limits = AlertLimits.limits(snapshot, at: snapshot.current.date)
        if value < limits.low { return .low }
        if LowPrediction.minutesToLow(current: snapshot.current, recent: recent, low: limits.low,
                                      exercise: exercise) != nil { return .predictedLow }
        if value > limits.high { return .high }
        if let rate = RateCheck.rate(current: snapshot.current, recent: recent), abs(rate) >= UserSettings.rateThreshold {
            return .fastChange
        }
        if snapshot.current.trend == .fallingFast || snapshot.current.trend == .risingFast { return .fastChange }
        return nil
    }

    /// The latest readings on one side of the range, oldest first, back to the
    /// first gap longer than `BackInRange.maxGap`.
    private static func run(_ snapshot: GlucoseSnapshot, recent: [GlucoseReading],
                            low: Double, high: Double) -> [GlucoseReading] {
        let current = snapshot.current
        let side = GlucoseRange(current.mgdl, low: low, high: high)
        let before = (recent + snapshot.history).filter { $0.date < current.date }.sorted { $0.date > $1.date }
        var run = [current]
        for r in before where r.date < run.last!.date {
            guard run.last!.date.timeIntervalSince(r.date) <= BackInRange.maxGap,
                  GlucoseRange(r.mgdl, low: low, high: high) == side else { break }
            run.append(r)
        }
        return run.reversed()
    }

    /// When glucose came back into range and from which side, if the current
    /// reading is in range after at least `BackInRange.minimum` out of it.
    static func returned(_ snapshot: GlucoseSnapshot, recent: [GlucoseReading]) -> (date: Date, from: GlucoseRange)? {
        let limits = AlertLimits.limits(snapshot, at: snapshot.current.date)
        let current = snapshot.current
        guard GlucoseRange(current.mgdl, low: limits.low, high: limits.high) == .inRange else { return nil }
        let first = run(snapshot, recent: recent, low: limits.low, high: limits.high).first ?? current
        guard let from = BackInRange.cameBack(current: first, timeline: recent + snapshot.history,
                                              low: limits.low, high: limits.high) else { return nil }
        return (first.date, from)
    }

    /// Since when glucose has been low or high without a break; nil in range.
    static func outOfRangeSince(_ snapshot: GlucoseSnapshot, recent: [GlucoseReading]) -> Date? {
        let limits = AlertLimits.limits(snapshot, at: snapshot.current.date)
        guard GlucoseRange(snapshot.current.mgdl, low: limits.low, high: limits.high) != .inRange else { return nil }
        return run(snapshot, recent: recent, low: limits.low, high: limits.high).first?.date
    }

    /// The most pressing moment, when several are relevant at once.
    static func primary(_ moments: [RelevantMoment]) -> RelevantMoment? {
        let order: [RelevantMoment] = [.low, .predictedLow, .treatment, .fastChange, .high, .backInRange,
                                       .sensor, .closeWatch, .workout, .bedtime, .meal, .wakeup]
        return order.first { moments.contains($0) }
    }

    // MARK: Change tracking

    private static let signatureKey = "relevance.signature"
    private static let sentKey = "relevance.sentAt"
    /// A glucose state that lasts gets its window extended this often.
    static let extendAfter: TimeInterval = 10 * 60

    /// Records the current windows and says whether the system should re-read
    /// them: when the set of moments changed, or a glucose state is still going
    /// and its 20-minute window needs extending.
    static func changed(_ windows: [RelevanceWindow], now: Date = .now,
                        defaults: UserDefaults = AppGroup.defaults) -> Bool {
        // Fixed windows are re-sent only when they change; glucose states also
        // every `extendAfter` while they last.
        let fixed: Set<RelevantMoment> = [.meal, .treatment, .backInRange, .closeWatch, .sensor]
        let signature = windows.map { w in
            // Close watch starts "now" on every call: only its end says it changed.
            w.moment == .closeWatch ? "\(w.moment.rawValue)@\(Int(w.end.timeIntervalSince1970))"
                : fixed.contains(w.moment)
                ? "\(w.moment.rawValue)@\(Int(w.start.timeIntervalSince1970))-\(Int(w.end.timeIntervalSince1970))"
                : w.moment.rawValue
        }.sorted().joined(separator: ",")
        let hasState = windows.contains { !fixed.contains($0.moment) }
        let sentAt = defaults.object(forKey: sentKey) as? Date ?? .distantPast
        guard defaults.string(forKey: signatureKey) != signature
                || (hasState && now.timeIntervalSince(sentAt) >= extendAfter) else { return false }
        defaults.set(signature, forKey: signatureKey)
        defaults.set(now, forKey: sentKey)
        return true
    }
}
