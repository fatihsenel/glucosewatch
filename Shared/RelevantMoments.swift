import Foundation

/// When the glucose widget is worth showing in the Smart Stack on its own
/// (watchOS 26 relevant widgets), even if it was never added to the stack.
/// Workouts and waking up are detected by the system; the moments here come
/// from the latest reading and what's been logged.
enum RelevantMoment: String, CaseIterable, Sendable {
    case workout, wakeup, low, predictedLow, high, fastChange, treatment, meal

    var title: String {
        switch self {
        case .workout: return "Workout"
        case .wakeup: return "Morning check"
        case .low: return "Low"
        case .predictedLow: return "Heading low"
        case .high: return "High"
        case .fastChange: return "Changing fast"
        case .treatment: return "Recheck"
        case .meal: return "After meal"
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

    /// Date-based windows at `now`. Nothing for a stale reading: an old number
    /// shouldn't jump to the top of the stack.
    static func windows(snapshot: GlucoseSnapshot?, recent: [GlucoseReading], events: [LoggedEvent],
                        treatment: LowTreatment.Active?, exercise: Bool = false, now: Date = .now) -> [RelevanceWindow] {
        var result: [RelevanceWindow] = []
        if let treatment, treatment.recheckAt.addingTimeInterval(treatmentGrace) > now {
            result.append(RelevanceWindow(moment: .treatment, start: treatment.startedAt,
                                          end: treatment.recheckAt.addingTimeInterval(treatmentGrace)))
        }
        if let snapshot, !snapshot.isStale(at: now), let state = state(snapshot, recent: recent, exercise: exercise) {
            // Only from the reading's time, so it isn't relevant before it happened.
            result.append(RelevanceWindow(moment: state, start: min(snapshot.current.date, now),
                                          end: now.addingTimeInterval(stateWindow)))
        }
        if let meal = events.last(where: {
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

    /// The most pressing moment, when several are relevant at once.
    static func primary(_ moments: [RelevantMoment]) -> RelevantMoment? {
        let order: [RelevantMoment] = [.low, .predictedLow, .treatment, .fastChange, .high, .workout, .meal, .wakeup]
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
        let signature = windows.map { w in
            w.moment == .meal || w.moment == .treatment
                ? "\(w.moment.rawValue)@\(Int(w.start.timeIntervalSince1970))" : w.moment.rawValue
        }.sorted().joined(separator: ",")
        let hasState = windows.contains { $0.moment != .meal && $0.moment != .treatment }
        let sentAt = defaults.object(forKey: sentKey) as? Date ?? .distantPast
        guard defaults.string(forKey: signatureKey) != signature
                || (hasState && now.timeIntervalSince(sentAt) >= extendAfter) else { return false }
        defaults.set(signature, forKey: signatureKey)
        defaults.set(now, forKey: sentKey)
        return true
    }
}
