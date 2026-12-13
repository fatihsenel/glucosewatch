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
        let recoveries = week.compactMap { t -> TimeInterval? in
            // Only lows actually seen: treating early on a predicted low says nothing about recovery.
            // Count from the last low reading near treating, so a dip just after it isn't missed.
            guard let lastLow = sorted.last(where: { abs($0.date.timeIntervalSince(t.date)) <= lowNearby && $0.mgdl < low }) else {
                return nil
            }
            let from = max(t.date, lastLow.date)
            return sorted.first { $0.date > from && $0.date <= t.date.addingTimeInterval(recoveryWindow) && $0.mgdl >= low }
                .map { $0.date.timeIntervalSince(t.date) }
        }
        return Summary(count: week.count, perDay: perDay,
                       typicalCarbs: median(week.compactMap(\.amount)),
                       typicalRecovery: median(recoveries))
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        let mid = s.count / 2
        return s.count % 2 == 0 ? (s[mid - 1] + s[mid]) / 2 : s[mid]
    }
}
