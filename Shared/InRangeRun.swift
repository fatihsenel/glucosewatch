import Foundation

/// Stretches of readings in range with no missing data inside them, for the
/// "in range for 5h 40m" streak on Stats.
enum InRangeRun {
    struct Run: Equatable {
        let start: Date
        let end: Date
        var length: TimeInterval { end.timeIntervalSince(start) }
    }

    /// Every in-range stretch, oldest first. A reading out of range or a gap
    /// longer than `ReadingGaps.breakAfter` ends a stretch.
    static func runs(_ readings: [GlucoseReading], low: Double, high: Double) -> [Run] {
        var result: [Run] = []
        var start: Date?
        var last: Date?
        for r in readings.sorted(by: { $0.date < $1.date }) {
            let inRange = GlucoseRange(r.mgdl, low: low, high: high) == .inRange
            if let s = start, let l = last, inRange, r.date.timeIntervalSince(l) <= ReadingGaps.breakAfter {
                start = s
            } else {
                if let s = start, let l = last { result.append(Run(start: s, end: l)) }
                start = inRange ? r.date : nil
            }
            last = inRange ? r.date : nil
        }
        if let s = start, let l = last { result.append(Run(start: s, end: l)) }
        return result
    }

    /// The stretch still going now: the latest reading is in range and not stale.
    static func current(_ readings: [GlucoseReading], low: Double, high: Double, now: Date) -> Run? {
        guard let latest = readings.max(by: { $0.date < $1.date }),
              now.timeIntervalSince(latest.date) <= GlucoseSnapshot.staleAfter,
              let run = runs(readings, low: low, high: high).last,
              run.end == latest.date else { return nil }
        return run
    }

    /// Today's longest stretch, counting only the part since midnight.
    static func bestToday(_ readings: [GlucoseReading], low: Double, high: Double, now: Date,
                          calendar: Calendar = .current) -> TimeInterval {
        let midnight = calendar.startOfDay(for: now)
        return runs(readings, low: low, high: high)
            .filter { $0.end > midnight }
            .map { $0.end.timeIntervalSince(max($0.start, midnight)) }
            .max() ?? 0
    }

    /// "5h 40m", "45m".
    static func format(_ length: TimeInterval) -> String {
        let minutes = Int(length / 60)
        return minutes < 60 ? L("\(minutes)m") : L("\(minutes / 60)h \(minutes % 60)m")
    }
}

// MARK: - Week best and record

extension InRangeRun {
    /// The week's longest stretch, counting only the part inside the last 7 days.
    static func bestThisWeek(_ readings: [GlucoseReading], low: Double, high: Double, now: Date) -> Run? {
        let since = now.addingTimeInterval(-7 * 86_400)
        return runs(readings, low: low, high: high)
            .filter { $0.end > since }
            .map { Run(start: max($0.start, since), end: $0.end) }
            .max { $0.length < $1.length }
    }

    /// The best day of the last 7 (today included once it has enough data).
    static func bestDay(_ days: [String: DayResult], now: Date,
                        calendar: Calendar = .current) -> (date: Date, percent: Int)? {
        (0..<7).compactMap { offset -> (Date, Int)? in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: now),
                  let r = days[RangeGoal.key(day, calendar: calendar)], r.slots >= RangeGoal.minimumSlots else { return nil }
            return (day, r.percent)
        }
        // Ties go to the most recent day.
        .max { $0.1 < $1.1 || ($0.1 == $1.1 && $0.0 < $1.0) }
    }
}

/// The longest in-range stretch ever seen, kept beyond the 14 days of history.
/// The first one is recorded silently, so nobody gets a "new record" for
/// simply installing the app.
struct InRangeRecord: Codable, Equatable {
    let start: Date
    let length: TimeInterval
    /// When a stretch first beat the previous record; nil for the seeded one.
    let beatenAt: Date?

    /// A new record has to be at least this long.
    static let minimum: TimeInterval = 3600
    private static let key = "inRange.record"

    static func load(_ defaults: UserDefaults = AppGroup.defaults) -> InRangeRecord? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(InRangeRecord.self, from: $0) }
    }

    func save(_ defaults: UserDefaults = AppGroup.defaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    /// The record after seeing `longest` (the longest stretch in history).
    static func next(_ previous: InRangeRecord?, longest: InRangeRun.Run?, now: Date) -> InRangeRecord? {
        guard let longest else { return previous }
        guard let previous else { return InRangeRecord(start: longest.start, length: longest.length, beatenAt: nil) }
        if longest.start == previous.start {
            // The same stretch still growing keeps its status.
            return longest.length > previous.length
                ? InRangeRecord(start: previous.start, length: longest.length, beatenAt: previous.beatenAt) : previous
        }
        guard longest.length > previous.length + 60, longest.length >= minimum else { return previous }
        return InRangeRecord(start: longest.start, length: longest.length, beatenAt: now)
    }

    /// Updates the stored record from the history; returns it.
    @discardableResult
    static func update(_ readings: [GlucoseReading], low: Double, high: Double, now: Date = .now,
                       defaults: UserDefaults = AppGroup.defaults) -> InRangeRecord? {
        let longest = InRangeRun.runs(readings, low: low, high: high).max { $0.length < $1.length }
        let previous = load(defaults)
        let record = next(previous, longest: longest, now: now)
        if let record, record != previous { record.save(defaults) }
        return record
    }

    /// Beaten today: the card says so for the rest of the day.
    func isNew(now: Date = .now, calendar: Calendar = .current) -> Bool {
        beatenAt.map { calendar.isDate($0, inSameDayAs: now) } ?? false
    }
}
