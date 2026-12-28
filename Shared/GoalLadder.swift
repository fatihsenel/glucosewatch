import Foundation

/// Suggests moving the daily time-in-range goal: up after two strong weeks,
/// down after a rough stretch, so the streak stays within reach either way.
/// Never changes the goal itself; the card asks first.
enum GoalLadder {
    /// Days looked at, ending yesterday.
    static let window = 14
    /// Needs this many of them with enough data.
    static let minimumDays = 10
    static let step = 5
    static let top = 90
    static let bottom = 50
    /// Raise when this share of days met the goal and the typical day beat it by `step`.
    static let raiseShare = 0.85
    /// Ease when at most this share met it.
    static let easeShare = 0.3
    /// Quiet for this long after the goal changes or a suggestion is waved off.
    static let quiet: TimeInterval = 14 * 86_400

    static let changedKey = "goal.changedAt"
    static let dismissedKey = "goal.ladderDismissedAt"

    enum Direction: Equatable { case raise, ease }

    struct Suggestion: Equatable {
        let direction: Direction
        let from: Int
        let to: Int
        /// Days that met the current goal, of `days` counted.
        let met: Int
        let days: Int
        /// Median time in range of the counted days.
        let typical: Int
        /// The streak, counted at the suggested goal.
        let streakAtNew: Int

        var title: String {
            direction == .raise ? L("Step up?") : L("Ease off?")
        }

        var text: String {
            switch direction {
            case .raise:
                return L("You met \(from)% on \(met) of the last \(days) days, typically \(typical)%. ")
                    + plural(streakAtNew, "At \(to)% your streak would be 1 day.", "At \(to)% your streak would be \(streakAtNew) days.")
            case .ease:
                return L("\(from)% was met on \(met) of the last \(days) days (typically \(typical)%). ")
                    + L("A goal you can reach keeps the streak going; raise it again later.")
            }
        }
    }

    static func suggestion(days results: [String: DayResult], goal: Int, today: Date = .now,
                           changedAt: Date? = nil, dismissedAt: Date? = nil,
                           calendar: Calendar = .current) -> Suggestion? {
        for quietSince in [changedAt, dismissedAt].compactMap({ $0 }) where today.timeIntervalSince(quietSince) < quiet {
            return nil
        }
        let counted = (1...window).compactMap { k -> DayResult? in
            guard let day = calendar.date(byAdding: .day, value: -k, to: today),
                  let r = results[RangeGoal.key(day, calendar: calendar)], r.slots >= RangeGoal.minimumSlots else { return nil }
            return r
        }
        guard counted.count >= minimumDays,
              let typical = LowHistory.median(counted.map { Double($0.percent) }).map({ Int($0.rounded()) }) else { return nil }
        let met = counted.filter { $0.percent >= goal }.count
        let share = Double(met) / Double(counted.count)
        if share >= raiseShare, typical >= goal + step, goal < top {
            let to = min(top, goal + step)
            return Suggestion(direction: .raise, from: goal, to: to, met: met, days: counted.count, typical: typical,
                              streakAtNew: RangeGoal.streak(results, goal: to, today: today, calendar: calendar))
        }
        if share <= easeShare, goal > bottom {
            let to = max(bottom, goal - step)
            return Suggestion(direction: .ease, from: goal, to: to, met: met, days: counted.count, typical: typical,
                              streakAtNew: RangeGoal.streak(results, goal: to, today: today, calendar: calendar))
        }
        return nil
    }

    /// With the stored change and dismissal dates.
    static func current(days: [String: DayResult], goal: Int, today: Date = .now,
                        defaults: UserDefaults = AppGroup.defaults) -> Suggestion? {
        suggestion(days: days, goal: goal, today: today,
                   changedAt: defaults.object(forKey: changedKey) as? Date,
                   dismissedAt: defaults.object(forKey: dismissedKey) as? Date)
    }

    static func noteChange(now: Date = .now, defaults: UserDefaults = AppGroup.defaults) {
        defaults.set(now, forKey: changedKey)
    }

    static func dismiss(now: Date = .now, defaults: UserDefaults = AppGroup.defaults) {
        defaults.set(now, forKey: dismissedKey)
    }
}
