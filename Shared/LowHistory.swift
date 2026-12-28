import Foundation

/// The last week of low treatments logged with Treat low: how many, the
/// carbs usually taken, and how long glucose took to get back above the low limit.
enum LowHistory {
    static let days = 7
    /// A reading this long after treating still counts as its recovery.
    static let recoveryWindow: TimeInterval = 2 * 3600
    /// A reading below the limit this close to treating makes it a timed recovery.
    static let lowNearby: TimeInterval = 15 * 60

    struct Summary: Equatable {
        let count: Int
        /// Treatments per day, oldest first; the last is today.
        let perDay: [Int]
        /// Median grams of fast carbs.
        let typicalCarbs: Double?
        /// Median time from treating to the first reading at or above the low
        /// limit, for treatments with a reading below it close by.
        let typicalRecovery: TimeInterval?
    }

    static func treatments(_ events: [LoggedEvent]) -> [LoggedEvent] {
        events.filter { $0.kind == .meal && $0.text == LowTreatment.eventText }
    }

    /// Nil when no treatment was logged at all in what the watch keeps, so the
    /// card stays away for people who never use Treat low.
    static func summary(events: [LoggedEvent], readings: [GlucoseReading], low: Double,
                        now: Date = .now, calendar: Calendar = .current) -> Summary? {
        let all = treatments(events).filter { $0.date <= now }
        guard !all.isEmpty else { return nil }
        let today = calendar.startOfDay(for: now)
        guard let from = calendar.date(byAdding: .day, value: -(days - 1), to: today) else { return nil }
        let week = all.filter { $0.date >= from }.sorted { $0.date < $1.date }

        var perDay = Array(repeating: 0, count: days)
        for t in week {
            let day = calendar.dateComponents([.day], from: from, to: calendar.startOfDay(for: t.date)).day ?? 0
            if (0..<days).contains(day) { perDay[day] += 1 }
        }

        let sorted = readings.sorted { $0.date < $1.date }
        let recoveries = week.compactMap { recovery(after: $0.date, sorted: sorted, low: low) }
        return Summary(count: week.count, perDay: perDay,
                       typicalCarbs: median(week.compactMap(\.amount)),
                       typicalRecovery: median(recoveries))
    }

    /// Time from treating to the first reading at or above `low`. Only for lows
    /// actually seen: treating early on a predicted low says nothing about
    /// recovery. Counted from the last low reading near treating, so a dip just
    /// after it isn't missed. `sorted`: readings, oldest first.
    static func recovery(after date: Date, sorted: [GlucoseReading], low: Double) -> TimeInterval? {
        guard let lastLow = sorted.last(where: { abs($0.date.timeIntervalSince(date)) <= lowNearby && $0.mgdl < low }) else {
            return nil
        }
        let from = max(date, lastLow.date)
        return sorted.first { $0.date > from && $0.date <= date.addingTimeInterval(recoveryWindow) && $0.mgdl >= low }
            .map { $0.date.timeIntervalSince(date) }
    }

    /// One treatment for the detail list.
    struct Treatment: Equatable, Identifiable {
        let id: UUID
        let date: Date
        let grams: Double?
        let recovery: TimeInterval?
        /// The lowest reading from shortly before treating until back above the limit (or the curve's end).
        let lowest: Double?
        /// Readings from `curveBefore` before treating to `curveAfter` after.
        let curve: [GlucoseReading]
        /// The highest reading in the `reboundWindow` after treating, once back up.
        var peak: Double? = nil
    }

    /// Looks this far after treating for an overshoot.
    static let reboundWindow: TimeInterval = 3 * 3600

    static let curveBefore: TimeInterval = 15 * 60
    static let curveAfter: TimeInterval = 90 * 60

    /// The last `days` days of treatments, newest first.
    static func treatments(events: [LoggedEvent], readings: [GlucoseReading], low: Double,
                           now: Date = .now, calendar: Calendar = .current) -> [Treatment] {
        let today = calendar.startOfDay(for: now)
        guard let from = calendar.date(byAdding: .day, value: -(days - 1), to: today) else { return [] }
        let sorted = readings.sorted { $0.date < $1.date }
        return treatments(events).filter { $0.date >= from && $0.date <= now }
            .sorted { $0.date > $1.date }
            .map { t in
                let recovery = recovery(after: t.date, sorted: sorted, low: low)
                let curve = sorted.filter {
                    $0.date >= t.date.addingTimeInterval(-curveBefore) && $0.date <= t.date.addingTimeInterval(curveAfter)
                }
                let lowEnd = t.date.addingTimeInterval(recovery ?? curveAfter)
                let lowest = curve.filter { $0.date <= lowEnd }.map(\.mgdl).min()
                let peak = sorted.filter { $0.date > t.date && $0.date <= t.date.addingTimeInterval(reboundWindow) }
                    .map(\.mgdl).max()
                return Treatment(id: t.id, date: t.date, grams: t.amount, recovery: recovery, lowest: lowest, curve: curve,
                                 peak: peak)
            }
    }

    /// How treating usually goes: the usual amount, the time back in range
    /// and how often it overshoots above the high limit afterwards.
    struct FollowThrough: Equatable {
        let count: Int
        let typicalGrams: Double?
        let typicalRecovery: TimeInterval?
        /// Treatments with readings for the next `reboundWindow`.
        let withPeak: Int
        /// Of those, how many went above the high limit.
        let rebounds: Int
        /// Median peak of the ones that went above.
        let typicalReboundPeak: Double?

        /// Two short sentences, or nil with too little to say.
        func text(high: Double, unit: GlucoseUnit) -> String? {
            var parts: [String] = []
            if let recovery = typicalRecovery {
                let minutes = max(1, Int((recovery / 60).rounded()))
                if let grams = typicalGrams {
                    parts.append(L("\(Int(grams.rounded())) g usually brings you back in about \(minutes) min."))
                } else {
                    parts.append(L("Back in range in about \(minutes) min, typically."))
                }
            }
            if rebounds > 0, let peak = typicalReboundPeak {
                parts.append(L("\(rebounds) of \(withPeak) went above \(unit.format(high)) within 3 h after, typically to \(unit.format(peak))."))
            } else if withPeak >= 2 {
                parts.append(L("None went above \(unit.format(high)) afterwards."))
            }
            return parts.isEmpty ? nil : parts.joined(separator: " ")
        }
    }

    static let minimumForFollowThrough = 2

    /// Nil with fewer than `minimumForFollowThrough` treatments.
    static func followThrough(_ list: [Treatment], high: Double) -> FollowThrough? {
        guard list.count >= minimumForFollowThrough else { return nil }
        let peaks = list.compactMap(\.peak)
        let over = peaks.filter { $0 > high }
        return FollowThrough(count: list.count,
                             typicalGrams: median(list.compactMap(\.grams)),
                             typicalRecovery: median(list.compactMap(\.recovery)),
                             withPeak: peaks.count, rebounds: over.count,
                             typicalReboundPeak: median(over))
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        let mid = s.count / 2
        return s.count % 2 == 0 ? (s[mid - 1] + s[mid]) / 2 : s[mid]
    }
}
